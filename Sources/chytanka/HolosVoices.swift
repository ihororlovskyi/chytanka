#if CHYTANKA_HOLOS
import Foundation
import SQLite3

/// A voice kept on this Mac: a HolosTTS preset or a personal Holosy profile, known only by its name.
/// A public build does not define CHYTANKA_HOLOS, so it has neither these options nor this code.
/// Models, presets and profiles stay where they are. No name is written in the code, because it is
/// public. The few texts are not in Localizable.strings for the same reason.
struct HolosVoice: Hashable, Sendable {
  private static let prefix = "chytanka.holos."
  let name: String

  var identifier: String { Self.prefix + name }

  init(name: String) { self.name = name }

  init?(identifier: String?) {
    guard let identifier, identifier.hasPrefix(Self.prefix) else { return nil }
    name = String(identifier.dropFirst(Self.prefix.count))
  }
}

struct HolosPaths: Sendable, Equatable {
  /// Folder with `.venv` and `stanza`.
  let runtime: String
  /// Folder with `config.json`, `model.safetensors` and `voices.npz`.
  let model: String
  let script: String
  /// Names in `voices.npz`, stamped into the bundle by the build script.
  var presets: [String] = []
  /// The Holosy library with the personal profiles. Only read, never copied.
  var library = NSHomeDirectory() + "/Library/Application Support/Holosy/library.sqlite"

  static let bundled: HolosPaths? = {
    func path(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
    guard let runtime = path("HolosRuntime"), let model = path("HolosModel"),
          let script = Bundle.main.url(forResource: "holos-worker", withExtension: "py")?.path
    else { return nil }
    let presets = Bundle.main.object(forInfoDictionaryKey: "HolosPresets") as? [String] ?? []
    return HolosPaths(runtime: runtime, model: model, script: script, presets: presets)
  }()

  var python: String { runtime + "/.venv/bin/python" }

  /// The first file that is not there, or nil when everything is in place.
  var missing: String? {
    [python, runtime + "/stanza", model + "/config.json", model + "/model.safetensors",
     model + "/voices.npz", script].first { !FileManager.default.fileExists(atPath: $0) }
  }

  var presetVoices: [HolosVoice] { Self.sorted(presets) }

  /// Read on every call, so a profile added or deleted in Holosy shows up at once.
  var personalVoices: [HolosVoice] {
    var db: OpaquePointer?, query: OpaquePointer?
    defer { sqlite3_finalize(query); sqlite3_close(db) }
    // The worker takes a preset first and refuses a name that two profiles share.
    guard sqlite3_open_v2(library, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
          sqlite3_prepare_v2(db, "SELECT name FROM voices GROUP BY name HAVING count(*) = 1", -1, &query, nil) == SQLITE_OK
    else { return [] }
    var names: [String] = []
    while sqlite3_step(query) == SQLITE_ROW {
      if let name = sqlite3_column_text(query, 0) { names.append(String(cString: name)) }
    }
    return Self.sorted(names.filter { !presets.contains($0) })
  }

  private static func sorted(_ names: [String]) -> [HolosVoice] {
    names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map(HolosVoice.init(name:))
  }

  func missing(for voice: HolosVoice) -> String? {
    if let missing { return missing }
    if presets.contains(voice.name) || personalVoices.contains(voice) { return nil }
    return FileManager.default.fileExists(atPath: library) ? voice.name : library
  }
}

/// One local Python process without network access. It cannot write to the model or the runtime.
final class HolosWorker: @unchecked Sendable {
  enum Failure: LocalizedError {
    case unavailable(String), stopped

    var errorDescription: String? {
      switch self {
      case .unavailable(let path):
        return "На цьому Mac для HolosTTS бракує: \(path). Інший голос не використано."
      case .stopped:
        return "Локальний процес HolosTTS зупинився. Інший голос не використано."
      }
    }
  }

  let paths: HolosPaths?
  // All process state is used only on this queue.
  private let queue = DispatchQueue(label: "chytanka.holos", qos: .userInitiated)
  private var process: Process?
  private var input: FileHandle?
  private var output: FileHandle?

  private let timeout: TimeInterval

  init(paths: HolosPaths? = .bundled, timeout: TimeInterval = 120) {
    self.paths = paths
    self.timeout = timeout
  }

  func missing(for voice: HolosVoice) -> String? { paths.map { $0.missing(for: voice) } ?? "HolosModel" }

  func audio(_ text: String, voice: HolosVoice) async throws -> Data {
    try Task.checkCancellation()
    let data: Data = try await withCheckedThrowingContinuation { continuation in
      queue.async { continuation.resume(with: Result { try self.generate(text, voice: voice) }) }
    }
    try Task.checkCancellation()
    return data
  }

  /// Frees the memory of the model. The next reading starts the process again.
  func shutDown() { queue.async { self.close() } }

  private func close() {
    try? input?.close()
    if process?.isRunning == true { process?.terminate() }
    process = nil
    input = nil
    output = nil
  }

  private func generate(_ text: String, voice: HolosVoice) throws -> Data {
    do {
      if let missing = missing(for: voice) { throw Failure.unavailable(missing) }
      let output = try start()
      // A hung process would block this queue for every later reading.
      let deadline = DispatchWorkItem { [process] in process?.terminate() }
      DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
      defer { deadline.cancel() }
      let request = try JSONEncoder().encode(["voice": voice.name, "text": text])
      try input?.write(contentsOf: request + Data("\n".utf8))
      let size = try read(4, from: output).reduce(0) { $0 * 256 + Int($1) }
      guard (45...64_000_000).contains(size) else { throw Failure.stopped }
      return try read(size, from: output)
    } catch {
      close()
      throw error is Failure ? error : Failure.stopped
    }
  }

  private func read(_ count: Int, from handle: FileHandle) throws -> Data {
    guard let data = try handle.read(upToCount: count), data.count == count else { throw Failure.stopped }
    return data
  }

  private func start() throws -> FileHandle {
    if let output, process?.isRunning == true { return output }
    close()
    guard let paths else { throw Failure.unavailable("HolosModel") }
    let process = Process(), input = Pipe(), output = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
    process.arguments = [
      "-D", "RUNTIME=" + URL(fileURLWithPath: paths.runtime).resolvingSymlinksInPath().path,
      "-D", "MODEL=" + URL(fileURLWithPath: paths.model).resolvingSymlinksInPath().path,
      "-p", """
      (version 1)(allow default)(deny network*)
      (deny file-write* (subpath (param "RUNTIME")) (subpath (param "MODEL")))
      """,
      paths.python, "-IB", "-Wignore", paths.script, paths.runtime, paths.model, paths.library,
    ]
    // Only what Python needs: no API keys from the environment.
    process.environment = ["HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(), "PATH": "/usr/bin:/bin"]
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    // A closed pipe must be an error, not a signal that ends the app.
    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    try process.run()
    self.process = process
    self.input = input.fileHandleForWriting
    self.output = output.fileHandleForReading
    return output.fileHandleForReading
  }
}
#endif
