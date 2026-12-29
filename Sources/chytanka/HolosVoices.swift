import Foundation
import SQLite3

/// A voice kept on this Mac: a HolosTTS preset or a personal Holosy profile, known only by its name.
/// Models, presets and profiles stay where they are, and no name is written in the code.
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

/// An optional HolosTTS package that the user has put on this Mac. Chytanka only reads it.
struct HolosPaths: Sendable, Equatable {
  enum Problem: Equatable {
    case missing(String), incompatible(String), unsafe(String)
  }

  /// Folder with `.venv` and `stanza`.
  let runtime: String
  /// Folder with `config.json`, `model.safetensors` and `voices.npz`.
  let model: String
  let script: String
  /// Preset names for tests. Otherwise they come from `voices.npz`.
  var fixedPresets: [String]?
  /// The Holosy library with the personal profiles. Only read, never copied.
  var library = NSHomeDirectory() + "/Library/Application Support/Holosy/library.sqlite"

  static let folder = NSHomeDirectory() + "/Library/Application Support/Chytanka"
  static let standard = HolosPaths(
    runtime: folder + "/holos-runtime", model: folder + "/holos",
    script: Bundle.main.url(forResource: "holos-worker", withExtension: "py")?.path ?? "holos-worker.py")

  var python: String { runtime + "/.venv/bin/python" }

  /// Whether the user has tried to add the package at all.
  var isInstalled: Bool {
    [runtime, model].contains { FileManager.default.fileExists(atPath: $0) }
  }

  /// What keeps the package from being used, or nil when it is ready. Runs nothing from it.
  var problem: Problem? {
    let config = model + "/config.json", voices = model + "/voices.npz"
    for path in [python, runtime + "/stanza", config, model + "/model.safetensors", voices, script]
    where !FileManager.default.fileExists(atPath: path) { return .missing(path) }
    // Real folders at these very paths, apart from /tmp and /var, which macOS itself links to /private.
    for path in [runtime, model] where ![path, "/private" + path].contains(Self.real(path)) { return .incompatible(path) }
    // The package is code that this app starts, so nobody else may be able to change it.
    for path in [runtime, model] where !Self.isPrivate(path) { return .unsafe(path) }
    // Everything is inside the package, not a link to a Python or a model elsewhere: the process may
    // read nothing outside, so such a package could only fail.
    for (folder, items) in [(runtime, [python, runtime + "/stanza"]), (model, [config, model + "/model.safetensors", voices])] {
      for path in items where !Self.real(path).hasPrefix(Self.real(folder) + "/") { return .incompatible(path) }
    }
    guard let data = FileManager.default.contents(atPath: config),
          let format = try? JSONDecoder().decode(Format.self, from: data),
          format.format == "holos-mlx", format.format_version == 1 else { return .incompatible(config) }
    return presets == nil ? .incompatible(voices) : nil
  }

  private struct Format: Decodable {
    let format: String
    let format_version: Int
  }

  /// Whether other users of this Mac are kept out: one closed folder protects every file inside,
  /// whatever its own mode is. Goes from the root down, so by the time a folder is looked at nobody
  /// else can put another one, or a link, in its place.
  private static func isPrivate(_ path: String) -> Bool {
    var at = "", isClosed = false
    for part in [""] + path.split(separator: "/").map(String.init) {
      at += at == "/" ? part : "/" + part
      var item = stat(), target = stat()
      guard lstat(at, &item) == 0, stat(at, &target) == 0, [getuid(), 0].contains(item.st_uid),
            // Only macOS itself has links on the way: /tmp and /var.
            item.st_mode & S_IFMT != S_IFLNK || item.st_uid == 0,
            [getuid(), 0].contains(target.st_uid), target.st_mode & 0o022 == 0 || target.st_mode & S_ISVTX != 0
      else { return false }
      if target.st_uid == getuid(), target.st_mode & 0o077 == 0 { isClosed = true }
    }
    return isClosed
  }

  static func real(_ path: String) -> String {
    // Unlike resolvingSymlinksInPath, realpath keeps /private, which the sandbox compares with.
    guard let resolved = realpath(path, nil) else { return path }
    defer { free(resolved) }
    return String(cString: resolved)
  }

  private var presets: [String]? {
    fixedPresets ?? FileManager.default.contents(atPath: model + "/voices.npz").flatMap(HolosPresets.names)
  }

  var presetVoices: [HolosVoice] { Self.sorted(presets ?? []) }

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
    let presets = Set(presets ?? [])
    return Self.sorted(names.filter { !presets.contains($0) })
  }

  /// Every voice that can be read now, personal profiles first.
  var voices: [HolosVoice] { problem == nil ? personalVoices + presetVoices : [] }

  private static func sorted(_ names: [String]) -> [HolosVoice] {
    names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map(HolosVoice.init(name:))
  }

  func problem(for voice: HolosVoice) -> Problem? {
    if let problem { return problem }
    if presetVoices.contains(voice) || personalVoices.contains(voice) { return nil }
    return .missing(FileManager.default.fileExists(atPath: library) ? voice.name : library)
  }
}

/// The preset names in `voices.npz`, an uncompressed ZIP of NumPy arrays, read without starting Python.
enum HolosPresets {
  static func names(in archive: Data) -> [String]? {
    let bytes = [UInt8](archive)
    func number(_ at: Int, _ size: Int) -> Int? {
      guard at >= 0, at + size <= bytes.count else { return nil }
      let value = bytes[at..<at + size].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
      return Int(exactly: value)
    }
    var at = 0
    while number(at, 4) == 0x0403_4b50 {
      guard let method = number(at + 8, 2), var size = number(at + 18, 4),
            let name = number(at + 26, 2), let extra = number(at + 28, 2) else { return nil }
      let start = at + 30 + name + extra
      guard start <= bytes.count else { return nil }
      // NumPy always writes the 64-bit form: the real sizes are in the extra field.
      if size == 0xffff_ffff {
        guard extra >= 20, number(at + 30 + name, 2) == 1, let long = number(at + 30 + name + 12, 8) else { return nil }
        size = long
      }
      guard method == 0, size <= bytes.count - start else { return nil }
      if bytes[(at + 30)..<(at + 30 + name)].elementsEqual("names.npy".utf8) { return array(bytes[start..<start + size]) }
      at = start + size
    }
    return nil
  }

  /// A one-dimensional array of fixed-width UTF-32 strings.
  private static func array(_ slice: ArraySlice<UInt8>) -> [String]? {
    let bytes = Array(slice)
    guard bytes.count > 10, bytes.starts(with: [0x93] + Array("NUMPY".utf8)), bytes[6] == 1 else { return nil }
    let body = 10 + Int(bytes[8]) + Int(bytes[9]) << 8
    guard body <= bytes.count,
          let match = String(decoding: bytes[10..<body], as: UTF8.self)
            .firstMatch(of: #/'descr': '<U(\d{1,4})'.*'shape': \((\d{1,5}),\)/#),
          let width = Int(match.1), let count = Int(match.2), width > 0, count > 0,
          bytes.count - body == width * count * 4 else { return nil }
    return (0..<count).map { index in
      var text = String.UnicodeScalarView()
      for character in 0..<width {
        let at = body + (index * width + character) * 4
        let value = UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
        if value != 0, let scalar = Unicode.Scalar(value) { text.append(scalar) }
      }
      return String(text)
    }
  }
}

/// One local Python process. It is started for a chosen voice only and ends after a quiet while,
/// because the model holds more than 1 GB.
final class HolosWorker: @unchecked Sendable {
  enum Failure: LocalizedError {
    case unavailable(HolosPaths.Problem), stopped

    var errorDescription: String? {
      switch self {
      case .unavailable(.missing(let path)):
        return String(format: String(localized: "HolosTTS on this Mac lacks: %@. No other voice was used."), path)
      case .unavailable(.incompatible(let path)):
        return String(format: String(localized: "This version of HolosTTS does not fit Chytanka: %@. No other voice was used."), path)
      case .unavailable(.unsafe(let path)):
        return String(format: String(localized: "Other users of this Mac can open the HolosTTS folder, so Chytanka does not start it. Make the folder private: %@."), path)
      case .stopped:
        return String(localized: "The local HolosTTS process stopped. No other voice was used.")
      }
    }
  }

  typealias Command = (executable: String, arguments: [String])

  let paths: HolosPaths
  // All process state is used only on this queue.
  private let queue = DispatchQueue(label: "chytanka.holos", qos: .userInitiated)
  private var process: Process?
  private var input: FileHandle?
  private var output: FileHandle?
  private var idleEnd: DispatchWorkItem?

  private let timeout: TimeInterval
  private let idle: TimeInterval
  private let command: @Sendable (HolosPaths) -> Command

  init(paths: HolosPaths = .standard, timeout: TimeInterval = 120, idle: TimeInterval = 300,
       command: @escaping @Sendable (HolosPaths) -> Command = HolosWorker.sandboxed) {
    self.paths = paths
    self.timeout = timeout
    self.idle = idle
    self.command = command
  }

  /// Whether the process runs now.
  var isRunning: Bool { queue.sync { process?.isRunning == true } }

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
    idleEnd?.cancel()
    idleEnd = nil
    try? input?.close()
    if process?.isRunning == true { process?.terminate() }
    process = nil
    input = nil
    output = nil
  }

  private func generate(_ text: String, voice: HolosVoice) throws -> Data {
    idleEnd?.cancel()
    do {
      if let problem = paths.problem(for: voice) { throw Failure.unavailable(problem) }
      let output = try start()
      // A hung process would block this queue for every later reading.
      let deadline = DispatchWorkItem { [process] in process?.terminate() }
      DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
      defer { deadline.cancel() }
      let request = try JSONEncoder().encode(["voice": voice.name, "text": text])
      try input?.write(contentsOf: request + Data("\n".utf8))
      let size = try read(4, from: output).reduce(0) { $0 * 256 + Int($1) }
      guard (45...64_000_000).contains(size) else { throw Failure.stopped }
      let data = try read(size, from: output)
      let end = DispatchWorkItem { [weak self] in self?.close() }
      idleEnd = end
      queue.asyncAfter(deadline: .now() + idle, execute: end)
      return data
    } catch {
      close()
      throw error is Failure ? error : Failure.stopped
    }
  }

  private func read(_ count: Int, from handle: FileHandle) throws -> Data {
    guard let data = try handle.read(upToCount: count), data.count == count else { throw Failure.stopped }
    return data
  }

  /// The only folder besides the shader cache where the process may write.
  private static let scratch = HolosPaths.real(NSTemporaryDirectory()) + "/chytanka-holos"

  private static let shaderCache: String = {
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
    confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count)
    return HolosPaths.real(String(cString: buffer)) + "/com.apple.metal"
  }()

  /// macOS lets a child process use the permissions of its parent. Without the system services of the
  /// session it has no Accessibility: it cannot read other apps or press keys. It also has no network,
  /// starts no other program and reads only macOS and the package: a link that leads out of it does not open.
  @Sendable static func sandboxed(_ paths: HolosPaths) -> Command {
    let real = HolosPaths.real
    let values = [
      "PYTHON": paths.python, "PYTHON_REAL": real(paths.python), "SCRIPT": real(paths.script),
      "RUNTIME": real(paths.runtime), "MODEL": real(paths.model), "LIBRARY": real(paths.library),
      "LIBRARY_WAL": real(paths.library) + "-wal", "LIBRARY_SHM": real(paths.library) + "-shm",
      "SCRATCH": scratch, "CACHE": shaderCache,
    ]
    let profile = """
      (version 1)(allow default)(deny network*)
      (deny mach-lookup)
      (allow mach-lookup (xpc-service-name "com.apple.MTLCompilerService")
        (global-name "com.apple.bsd.dirhelper") (global-name "com.apple.system.opendirectoryd.membership")
        (global-name "com.apple.system.opendirectoryd.libinfo"))
      (deny process-fork)(deny process-exec*)
      (allow process-exec* (literal (param "PYTHON")) (literal (param "PYTHON_REAL")))
      (deny file-write*)
      (allow file-write* (literal "/dev/null") (subpath (param "SCRATCH")) (subpath (param "CACHE")))
      (deny file-read-data)
      (allow file-read-data (literal "/") (subpath "/System") (subpath "/usr/lib") (subpath "/usr/share")
        (subpath "/Library/Apple") (subpath "/private/var/db") (subpath "/private/etc") (subpath "/dev")
        (literal "/usr/bin/sandbox-exec") (subpath (param "SCRATCH")) (subpath (param "CACHE"))
        (subpath (param "RUNTIME")) (subpath (param "MODEL")) (literal (param "SCRIPT"))
        (literal (param "LIBRARY")) (literal (param "LIBRARY_WAL")) (literal (param "LIBRARY_SHM")))
      """
    return ("/usr/bin/sandbox-exec", values.sorted { $0.key < $1.key }.flatMap { ["-D", $0.key + "=" + $0.value] }
      + ["-p", profile, paths.python, "-IB", "-Wignore", paths.script, paths.runtime, paths.model, paths.library])
  }

  private func start() throws -> FileHandle {
    if let output, process?.isRunning == true { return output }
    close()
    try FileManager.default.createDirectory(atPath: Self.scratch, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    let process = Process(), input = Pipe(), output = Pipe(), command = command(paths)
    process.executableURL = URL(fileURLWithPath: command.executable)
    process.arguments = command.arguments
    process.currentDirectoryURL = URL(fileURLWithPath: "/")
    // Only what Python needs: no API keys from the environment.
    process.environment = ["HOME": NSHomeDirectory(), "TMPDIR": Self.scratch, "PATH": "/usr/bin:/bin"]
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
