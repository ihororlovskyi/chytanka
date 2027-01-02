import AppKit
import ChytankaCore
import SQLite3
import XCTest
@testable import chytanka

/// The tests that speak need a real package, everything else runs without one:
/// CHYTANKA_HOLOS_RUNTIME=… CHYTANKA_HOLOS_MODEL=… swift test
final class HolosVoicesTests: XCTestCase {
  private func paths() throws -> HolosPaths {
    let environment = ProcessInfo.processInfo.environment
    guard let runtime = environment["CHYTANKA_HOLOS_RUNTIME"], let model = environment["CHYTANKA_HOLOS_MODEL"]
      else { throw XCTSkip("Requires the local HolosTTS folders") }
    let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("scripts/holos-worker.py").path
    let paths = HolosPaths(runtime: runtime, model: model, script: script)
    XCTAssertNil(paths.problem)
    // The names read without Python are the ones that NumPy reads.
    let process = Process(), output = Pipe()
    process.executableURL = URL(fileURLWithPath: paths.python)
    process.arguments = ["-IBc", "import json, numpy, sys; print(json.dumps([str(n) for n in numpy.load(sys.argv[1])['names']]))",
                         model + "/voices.npz"]
    process.standardOutput = output
    try process.run()
    let names = try JSONDecoder().decode([String].self, from: output.fileHandleForReading.readDataToEndOfFile())
    XCTAssertFalse(names.isEmpty)
    XCTAssertEqual(Set(paths.presetVoices.map(\.name)), Set(names))
    return paths
  }

  /// A package of the right shape without a model. `python` is a shell script that stands for Python.
  private func package(python: String = "exec /bin/sleep 30", presets: [String]? = ["Speaker_10", "Speaker_2"],
                       in parent: URL = FileManager.default.temporaryDirectory) throws -> HolosPaths {
    let folder = parent.appendingPathComponent(UUID().uuidString)
    addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
    let bin = folder.appendingPathComponent(".venv/bin")
    for path in [bin, folder.appendingPathComponent("stanza"), folder.appendingPathComponent(".venv/lib")] {
      try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
    }
    let executable = bin.appendingPathComponent("python")
    try Data("#!/bin/sh\n\(python)\n".utf8).write(to: executable)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    for name in ["model.safetensors", "voices.npz"] { try Data().write(to: folder.appendingPathComponent(name)) }
    try Data(#"{"format":"holos-mlx","format_version":1}"#.utf8).write(to: folder.appendingPathComponent("config.json"))
    return HolosPaths(runtime: folder.path, model: folder.path, script: executable.path, fixedPresets: presets,
                      library: "/none/library.sqlite")
  }

  private static let direct: @Sendable (HolosPaths) -> HolosWorker.Command = { ($0.python, []) }

  /// A Holosy library with the given profile names.
  private func library(_ names: [String]) throws -> String {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite").path
    addTeardownBlock { try? FileManager.default.removeItem(atPath: path) }
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
    let rows = names.enumerated().map { "INSERT INTO voices VALUES ('\($0.offset)', '\($0.element)', x'00');" }
    XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE voices (id TEXT PRIMARY KEY, name TEXT, vector BLOB);" + rows.joined(), nil, nil, nil), SQLITE_OK)
    return path
  }

  @MainActor
  private func wait(_ seconds: Int = 5, _ condition: () -> Bool) async throws {
    let limit = ContinuousClock.now + .seconds(seconds)
    while !condition() && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertTrue(condition())
  }

  @MainActor
  func testPresetsByExplicitChoiceAndNoSubstitute() async throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let delegate = AppDelegate(settingsDefaults: defaults)
    var paths = try package()
    // A name that two profiles share cannot be read, and a preset wins over a profile of its name.
    paths.library = try library(["Мій v2", "Мій v1", "Twice", "Twice", "Speaker_2"])
    delegate.holos = HolosWorker(paths: paths)
    let window = delegate.settingsWindow
    func checkVoices(_ menu: NSMenu?) throws {
      func voices(_ group: String) -> [String]? {
        menu?.items.first { $0.title.hasPrefix(group) }?.submenu?.items.map(\.title)
      }
      XCTAssertEqual(voices("Holosy"), ["Мій v1", "Мій v2"])
      XCTAssertEqual(voices("HolosTTS"), ["Speaker_2", "Speaker_10"])
      XCTAssertEqual(menu?.leaves.contains { $0.title == "Twice" }, false)
    }
    try checkVoices(delegate.openVoices)
    XCTAssertNil(HolosVoice(identifier: delegate.defaultVoice))
    XCTAssertTrue(window.voiceUnavailable.isHidden)
    XCTAssertNil(VoicePreference(in: defaults).identifier)
    for agent in SummaryAgent.connected {
      let popup = try XCTUnwrap(window.agents[agent]?.voice)
      try checkVoices(popup.menu)
      XCTAssertEqual(popup.titleOfSelectedItem, "Use Default Voice")
    }
    // The package is gone, and the chosen voice is not replaced by another one.
    VoicePreference(in: defaults).select(HolosVoice(name: "Speaker_2").identifier, for: nil) { _ in false }
    paths = HolosPaths(runtime: "/none", model: "/none", script: "/none")
    delegate.holos = HolosWorker(paths: paths)
    delegate.refreshSettings(window)
    XCTAssertFalse(window.voiceUnavailable.isHidden)
    XCTAssertTrue(window.voicesPane.controls.values.allSatisfy { $0.star.state == .off }, "no other voice gets the star")
    XCTAssertEqual(delegate.openVoices.items.first?.title, "Selected voice unavailable")
    XCTAssertFalse(delegate.openVoices.items.contains { $0.title.hasPrefix("Holos") })
    do { _ = try await delegate.holos.audio("Тест.", voice: HolosVoice(name: "Speaker_2")); XCTFail() }
    catch { XCTAssertTrue(error.localizedDescription.contains("/none")) }
  }

  @MainActor
  func testReadPauseResumeStopWithoutNetwork() async throws {
    _ = NSApplication.shared
    let paths = try paths()
    XCTAssertNil(paths.problem)
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    TranslationPreference(in: defaults).isEnabled = true
    var sounds = 0
    let speaker = Speaker(audio: { _, _, _ in XCTFail("Cloud request"); throw CancellationError() },
                          startPlayer: { sounds += 1; $0.volume = 0; return $0.play() },
                          enqueue: { _, _ in XCTFail("Another voice") })
    let feedback = Speaker(audio: { _, _, _ in XCTFail("Cloud request"); throw CancellationError() },
                           enqueue: { _, _ in XCTFail("Another voice") })
    var text = "Сьогодні в Києві тепло, а у Львові йде дощ. Завтра погода зміниться."
    let delegate = AppDelegate(speaker: speaker, feedback: feedback, settingsDefaults: defaults,
                               canReadSelection: { true }, selectedText: { text })
    delegate.holos = HolosWorker(paths: paths)
    delegate.bindReadingButton(nil)
    let menu = delegate.statusMenu
    func press(_ title: String) { menu.performActionForItem(at: menu.indexOfItem(withTitle: title)) }
    let stars = delegate.settingsWindow.voicesPane
    let voices = [paths.presetVoices[0], paths.presetVoices[1]] + paths.personalVoices.prefix(1)
    for voice in voices {
      try XCTUnwrap(stars.controls[voice.identifier]).star.performClick(nil)
      XCTAssertEqual(delegate.defaultVoice, voice.identifier)
      XCTAssertEqual(VoicePreference(in: defaults).identifier, voice.identifier)
      let started = sounds
      press("Read Selection")
      try await wait(40) { sounds == started + 1 }
      press("Pause")
      XCTAssertTrue(speaker.isPaused)
      press("Resume")
      XCTAssertTrue(speaker.isSpeaking && !speaker.isPaused)
      press("Stop")
      XCTAssertFalse(speaker.isSpeaking)
      // An English selection stays on this Mac even with translation turned on.
      text = "The weather in Kyiv is warm today and tomorrow it will change."
      let next = sounds
      press("Read Selection")
      try await wait(20) { sounds == next + 1 }
      press("Read Selection")
      XCTAssertFalse(speaker.isSpeaking)
      text = "Доброго дня."
    }
    // A summary that inherits the default voice uses the same preset.
    delegate.summaries.isEnabled = true
    delegate.summaries[.claude] = true
    let next = sounds
    delegate.readSummary(.claude, "Перевірки пройшли.")
    try await wait(20) { sounds == next + 1 }
    speaker.stop()
    // Each agent can have its own preset, whatever the shared voice is.
    try delegate.openVoices.choose(Speaker.title(of: XCTUnwrap(Speaker.ukrainianVoices().first)))
    XCTAssertNil(HolosVoice(identifier: VoicePreference(in: defaults).identifier))
    for (agent, voice) in [(SummaryAgent.claude, voices[1]), (.codex, voices[0])] {
      let own = try XCTUnwrap(delegate.settingsWindow.agents[agent]?.voice)
      try XCTUnwrap(own.menu).choose(voice.name)
      XCTAssertEqual(own.titleOfSelectedItem, voice.name)
      XCTAssertNil(own.item(withTitle: "Selected voice unavailable"))
      XCTAssertEqual(VoicePreference(in: defaults).overrideIdentifier(for: agent), voice.identifier)
      delegate.summaries[agent] = true
      let before = sounds
      delegate.readSummary(agent, "Перевірки пройшли.")
      try await wait(40) { sounds == before + 1 }
      speaker.stop()
    }
    delegate.holos.shutDown()
  }

  @MainActor
  func testSessionsChooseAmongEveryLocalVoice() async throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let delegate = AppDelegate(settingsDefaults: defaults)
    let system = Speaker.ukrainianVoices().map(\.identifier)
    delegate.holos = HolosWorker(paths: HolosPaths(runtime: "/none", model: "/none", script: "/none", fixedPresets: ["Speaker_2"]))
    XCTAssertEqual(delegate.localVoices, system, "nothing that cannot be read")
    let paths = try package()
    delegate.holos = HolosWorker(paths: paths)
    XCTAssertEqual(delegate.localVoices, system + (paths.personalVoices + paths.presetVoices).map(\.identifier))
    // They are listed, and only a checked one is picked at random.
    XCTAssertEqual(delegate.pooledVoices, system)
    delegate.setPooled([HolosVoice(name: "Speaker_2").identifier], included: true)
    XCTAssertEqual(delegate.readyVoices, system + [HolosVoice(name: "Speaker_2").identifier])
  }

  @MainActor
  func testVoicesTabExplainsAPackageThatIsNotReady() async throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let delegate = AppDelegate(settingsDefaults: defaults, keys: CloudKey(read: { _ in .missing }))
    let window = delegate.settingsWindow
    func group(_ paths: HolosPaths) throws -> VoiceGroup {
      delegate.holos = HolosWorker(paths: paths)
      delegate.refreshSettings(window)
      return try XCTUnwrap(window.voicesPane.groups.last)
    }
    var shown = try group(HolosPaths(runtime: "/none", model: "/none", script: "/none"))
    XCTAssertEqual([shown.title, shown.status], ["HolosTTS", "Not configured"])
    XCTAssertTrue(shown.voices.isEmpty)
    XCTAssertNotNil(window.voicesPane.setupButtons["HolosTTS"])
    let old = try package()
    try Data(#"{"format":"holos-mlx","format_version":2}"#.utf8).write(to: URL(fileURLWithPath: old.model + "/config.json"))
    XCTAssertEqual(old.problem, .incompatible(old.model + "/config.json"))
    shown = try group(old)
    XCTAssertEqual(shown.status, "Not ready")
    // A usual venv links to a Python elsewhere, which the process may not read.
    let linked = try package()
    try FileManager.default.removeItem(atPath: linked.python)
    try FileManager.default.createSymbolicLink(atPath: linked.python, withDestinationPath: "/usr/bin/python3")
    XCTAssertEqual(linked.problem, .incompatible(linked.python))
    let weights = try package(), file = weights.model + "/model.safetensors"
    try FileManager.default.removeItem(atPath: file)
    try FileManager.default.createSymbolicLink(atPath: file, withDestinationPath: linked.model + "/model.safetensors")
    XCTAssertEqual(weights.problem, .incompatible(file))
    let moved = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
    defer { try? FileManager.default.removeItem(atPath: moved) }
    try FileManager.default.createSymbolicLink(atPath: moved, withDestinationPath: try package().model)
    XCTAssertEqual(HolosPaths(runtime: moved, model: moved, script: moved, fixedPresets: []).problem, .incompatible(moved))
    // The same with a link in the middle of the path.
    let deep = try package(), parent = moved + "-parent", name = "/" + URL(fileURLWithPath: deep.model).lastPathComponent
    defer { try? FileManager.default.removeItem(atPath: parent) }
    try FileManager.default.createSymbolicLink(atPath: parent, withDestinationPath: URL(fileURLWithPath: deep.model).deletingLastPathComponent().path)
    XCTAssertEqual(HolosPaths(runtime: parent + name, model: parent + name, script: moved, fixedPresets: []).problem,
                   .incompatible(parent + name))
    let broken = try package(presets: nil)
    XCTAssertEqual(broken.problem, .incompatible(broken.model + "/voices.npz"))

    // One checkbox for the group.
    shown = try group(try package(presets: (1...12).map { "Speaker_\($0)" }))
    XCTAssertNil(shown.status)
    let all = try XCTUnwrap(window.voicesPane.allButtons["HolosTTS"])
    XCTAssertEqual(all.state, .off)
    all.performClick(nil)
    XCTAssertEqual(all.state, .on)
    XCTAssertEqual(delegate.pooledVoices.filter { HolosVoice(identifier: $0) != nil }.count, 12)
    try XCTUnwrap(window.voicesPane.controls[HolosVoice(name: "Speaker_3").identifier]).include.performClick(nil)
    XCTAssertEqual(all.state, .mixed)
    all.performClick(nil)
    XCTAssertEqual(all.state, .on)
    all.performClick(nil)
    XCTAssertEqual(all.state, .off)
  }

  func testPackageThatOthersCanOpenIsNeverStarted() async throws {
    // The temporary folder of the user is closed to others, /tmp is not.
    let paths = try package(in: URL(fileURLWithPath: "/tmp"))
    XCTAssertEqual(paths.problem, .unsafe(paths.runtime))
    let worker = HolosWorker(paths: paths, command: Self.direct)
    do { _ = try await worker.audio("Тест.", voice: HolosVoice(name: "Speaker_2")); XCTFail() }
    catch { XCTAssertTrue(error.localizedDescription.contains(paths.runtime)) }
    XCTAssertFalse(worker.isRunning)
    // One closed folder protects what is inside, such as the lock files of uv, which anyone may write.
    let lock = paths.runtime + "/.venv/.lock"
    XCTAssertTrue(FileManager.default.createFile(atPath: lock, contents: nil, attributes: [.posixPermissions: 0o666]))
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: paths.runtime)
    XCTAssertNil(paths.problem)
    // A closed folder in one where anybody may put another in its place.
    let open = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: open) }
    try FileManager.default.createDirectory(at: open, withIntermediateDirectories: false)
    try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: open.path)
    let inside = try package(in: open)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: inside.runtime)
    XCTAssertEqual(inside.problem, .unsafe(inside.runtime))
  }

  @MainActor
  func testSessionOfAGoneVoiceStaysSilent() async throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let speaker = Speaker(audio: { _, _, _ in XCTFail("Cloud request"); throw CancellationError() },
                          enqueue: { _, _ in XCTFail("Another voice") })
    let delegate = AppDelegate(speaker: speaker, settingsDefaults: defaults, keys: CloudKey(read: { _ in .key("synthetic") }))
    delegate.confirmCloudPool = { _ in true }
    _ = try await delegate.keys.value(interactive: false)
    delegate.holos = HolosWorker(paths: try package())
    let holos = HolosVoice(name: "Speaker_2").identifier
    delegate.setPooled(Speaker.ukrainianVoices().map(\.identifier), included: false)
    delegate.setPooled([holos], included: true)
    let sessions = SessionVoices(in: defaults)
    sessions.isEnabled = true
    XCTAssertEqual(sessions.voice(for: "1", among: delegate.readyVoices), holos)
    delegate.setPooled([OpenAIVoice.ash.identifier], included: true)
    delegate.holos = HolosWorker(paths: HolosPaths(runtime: "/none", model: "/none", script: "/none"))
    delegate.summaries.isEnabled = true
    delegate.summaries[.claude] = true
    delegate.readSummary(.claude, "Готово.", session: "1")
    try await wait { !speaker.isSpeaking }
    XCTAssertEqual(sessions.voice(for: "1", among: delegate.readyVoices, keeps: delegate.keepsVoice), holos)
  }

  func testPresetNamesOfADamagedArchiveAreRefused() {
    XCTAssertNil(HolosPresets.names(in: Data()))
    XCTAssertNil(HolosPresets.names(in: Data([0x50, 0x4b, 3, 4] + [UInt8](repeating: 0xff, count: 60))))
    let header = "{'descr': '<U2', 'fortran_order': False, 'shape': (2,), }\n"
    func archive(_ header: String, _ text: [UInt8]) -> Data {
      let array = [0x93] + Array("NUMPY".utf8) + [1, 0, UInt8(header.utf8.count), 0] + Array(header.utf8) + text
      func number(_ value: Int, _ size: Int) -> [UInt8] { (0..<size).map { UInt8(value >> ($0 * 8) & 0xff) } }
      let start: [UInt8] = [0x50, 0x4b, 3, 4] + number(45, 2) + number(0, 2) + number(0, 2) + number(0, 8)
      return Data(start + number(0xffff_ffff, 4) + number(0xffff_ffff, 4) + number(9, 2) + number(20, 2) + Array("names.npy".utf8)
        + number(1, 2) + number(16, 2) + number(array.count, 8) + number(array.count, 8) + array)
    }
    let text: [UInt8] = [0x47, 4, 0, 0, 0x31, 0, 0, 0, 0x42, 0, 0, 0, 0, 0, 0, 0]
    XCTAssertEqual(HolosPresets.names(in: archive(header, text)), ["ч1", "B"])
    XCTAssertNil(HolosPresets.names(in: archive(header, Array(text.dropLast()))))
    XCTAssertNil(HolosPresets.names(in: archive(header, text).dropLast(3)))
  }

  func testQuietProcessEndsAndStartsAgain() async throws {
    // Answers every line with 45 bytes, the smallest accepted sound.
    let answer = #"while read -r line; do printf '\000\000\000\055%045d' 0; done"#
    let worker = HolosWorker(paths: try package(python: answer), idle: 0.3, command: Self.direct)
    for _ in 0..<2 {
      let sound = try await worker.audio("Тест.", voice: HolosVoice(name: "Speaker_2"))
      XCTAssertEqual(sound.count, 45)
      XCTAssertTrue(worker.isRunning)
      try await Task.sleep(for: .milliseconds(800))
      XCTAssertFalse(worker.isRunning)
    }
  }

  /// The sandbox itself, with another script for the Python of the package.
  func testProcessHasNoAccessibilityNetworkOrHomeFolder() async throws {
    var paths = try paths()
    // As a file that another user could change, and a link to it like one inside a package.
    let outside = "/tmp/" + UUID().uuidString, folder = FileManager.default.temporaryDirectory.appendingPathComponent("chytanka-holos")
    let link = folder.appendingPathComponent(UUID().uuidString).path
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("x".utf8).write(to: URL(fileURLWithPath: outside))
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: outside)
    defer { for path in [outside, link] { try? FileManager.default.removeItem(atPath: path) } }
    let script = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".py")
    defer { try? FileManager.default.removeItem(at: script) }
    try Data("""
      import ctypes, os, socket, subprocess
      def denied(action):
        try: action()
        except OSError: return True
        return False
      services = ctypes.CDLL("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices")
      services.AXIsProcessTrusted.restype = ctypes.c_bool
      home = os.environ["HOME"]
      print(services.AXIsProcessTrusted(), denied(lambda: socket.create_connection(("127.0.0.1", 9), 1)),
            denied(lambda: open(home + "/.zshrc").read()) or not os.path.exists(home + "/.zshrc"),
            denied(lambda: open(home + "/chytanka-sandbox-test", "w")), denied(lambda: subprocess.run(["/bin/echo"])),
            denied(lambda: open("\(outside)").read()), denied(lambda: open("\(link)").read()))
      """.utf8).write(to: script)
    paths = HolosPaths(runtime: paths.runtime, model: paths.model, script: script.path)
    let command = HolosWorker.sandboxed(paths), process = Process(), output = Pipe()
    process.executableURL = URL(fileURLWithPath: command.executable)
    process.arguments = command.arguments
    process.standardOutput = output
    try process.run()
    let result = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    XCTAssertEqual(result.trimmingCharacters(in: .whitespacesAndNewlines), "False True True True True True True")
  }

  func testHungProcessIsEndedSoTheNextReadingCanStart() async throws {
    // Stands for Python: it takes the request and never answers.
    let worker = HolosWorker(paths: try package(), timeout: 0.3, command: Self.direct)
    for _ in 0..<2 {
      let started = ContinuousClock.now
      do { _ = try await worker.audio("Тест.", voice: HolosVoice(name: "Speaker_2")); XCTFail() } catch {}
      XCTAssertLessThan(started.duration(to: .now), .seconds(10))
    }
  }

  func testPersonalProfilesNeedTheHolosyLibrary() async throws {
    var paths = try paths()
    paths.library = "/none/library.sqlite"
    XCTAssertNil(paths.problem(for: paths.presetVoices[0]))
    let profile = HolosVoice(name: "Мій v1")
    do { _ = try await HolosWorker(paths: paths).audio("Тест.", voice: profile); XCTFail() }
    catch { XCTAssertTrue(error.localizedDescription.contains("/none/library.sqlite")) }
    // A profile deleted in Holosy is named, and no other voice speaks in its place.
    paths.library = try library(["Мій v2"])
    do { _ = try await HolosWorker(paths: paths).audio("Тест.", voice: profile); XCTFail() }
    catch { XCTAssertTrue(error.localizedDescription.contains("Мій v1")) }
  }

  func testEveryLocalVoiceSoundsDifferent() async throws {
    let paths = try paths()
    XCTAssertLessThan(ContinuousClock().measure { _ = paths.voices }, .milliseconds(100), "read on the main thread")
    let worker = HolosWorker(paths: paths)
    let voices = paths.personalVoices + paths.presetVoices
    var sounds = Set<Data>()
    for voice in voices {
      let sound = try await worker.audio("Доброго дня.", voice: voice)
      XCTAssertGreaterThan(sound.count, 10_000)
      sounds.insert(sound)
    }
    XCTAssertEqual(sounds.count, voices.count)
    worker.shutDown()
  }
}
