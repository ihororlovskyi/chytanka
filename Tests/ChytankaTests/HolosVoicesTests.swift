#if CHYTANKA_HOLOS
import AppKit
import ChytankaCore
import SQLite3
import XCTest
@testable import chytanka

/// Run with the folders of the private listening test:
/// CHYTANKA_HOLOS_RUNTIME=… CHYTANKA_HOLOS_MODEL=… swift test -Xswiftc -DCHYTANKA_HOLOS
final class HolosVoicesTests: XCTestCase {
  private func paths() throws -> HolosPaths {
    let environment = ProcessInfo.processInfo.environment
    guard let runtime = environment["CHYTANKA_HOLOS_RUNTIME"], let model = environment["CHYTANKA_HOLOS_MODEL"]
      else { throw XCTSkip("Requires the local HolosTTS folders") }
    let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("scripts/holos-worker.py").path
    var paths = HolosPaths(runtime: runtime, model: model, script: script)
    // The build script stamps the same list into the bundle.
    let process = Process(), output = Pipe()
    process.executableURL = URL(fileURLWithPath: paths.python)
    process.arguments = ["-IBc", "import json, numpy, sys; print(json.dumps([str(n) for n in numpy.load(sys.argv[1])['names']]))",
                         model + "/voices.npz"]
    process.standardOutput = output
    try process.run()
    paths.presets = try JSONDecoder().decode([String].self, from: output.fileHandleForReading.readDataToEndOfFile())
    XCTAssertFalse(paths.presets.isEmpty)
    return paths
  }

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
    var gonePaths = HolosPaths(runtime: "/none", model: "/none", script: "/none", presets: ["Speaker_10", "Speaker_2"])
    // A name that two profiles share cannot be read, and a preset wins over a profile of its name.
    gonePaths.library = try library(["Мій v2", "Мій v1", "Twice", "Twice", "Speaker_2"])
    let gone = HolosWorker(paths: gonePaths)
    delegate.holos = gone
    let window = delegate.settingsWindow
    func checkVoices(_ popup: NSPopUpButton) throws {
      let start = try XCTUnwrap(popup.itemArray.firstIndex { $0.title.hasPrefix("Holosy") })
      XCTAssertEqual(Array(popup.itemTitles[(start + 1)...(start + 2)]), ["Мій v1", "Мій v2"])
      XCTAssertTrue(popup.itemTitles[start + 4].hasPrefix("HolosTTS"))
      XCTAssertEqual(Array(popup.itemTitles[(start + 5)...(start + 6)]), ["Speaker_2", "Speaker_10"])
      XCTAssertNil(popup.item(withTitle: "Twice"))
    }
    try checkVoices(window.voice)
    XCTAssertNil(HolosVoice(identifier: window.voice.selectedItem?.title))
    XCTAssertNil(VoicePreference(in: defaults).identifier)
    for agent in SummaryAgent.allCases {
      let popup = try XCTUnwrap(window.agents[agent]?.voice)
      try checkVoices(popup)
      XCTAssertEqual(popup.titleOfSelectedItem, "Use Default Voice")
    }
    do { _ = try await gone.audio("Тест.", voice: HolosVoice(name: "Speaker_2")); XCTFail() }
    catch { XCTAssertTrue(error.localizedDescription.contains("/none")) }
  }

  @MainActor
  func testReadPauseResumeStopWithoutNetwork() async throws {
    _ = NSApplication.shared
    let paths = try paths()
    XCTAssertNil(paths.missing)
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
    let popup = delegate.settingsWindow.voice
    let voices = [paths.presetVoices[0], paths.presetVoices[1]] + paths.personalVoices.prefix(1)
    for voice in voices {
      popup.menu?.performActionForItem(at: popup.indexOfItem(withTitle: voice.name))
      XCTAssertEqual(popup.titleOfSelectedItem, voice.name)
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
    popup.menu?.performActionForItem(at: 0)
    XCTAssertNil(HolosVoice(identifier: VoicePreference(in: defaults).identifier))
    for (agent, voice) in [(SummaryAgent.claude, voices[1]), (.codex, voices[0])] {
      let own = try XCTUnwrap(delegate.settingsWindow.agents[agent]?.voice)
      own.menu?.performActionForItem(at: own.indexOfItem(withTitle: voice.name))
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
    delegate.holos = HolosWorker(paths: HolosPaths(runtime: "/none", model: "/none", script: "/none", presets: ["Speaker_2"]))
    XCTAssertEqual(delegate.localVoices, system, "nothing that cannot be read")
    let paths = try paths()
    delegate.holos = HolosWorker(paths: paths)
    XCTAssertEqual(delegate.localVoices, system + (paths.personalVoices + paths.presetVoices).map(\.identifier))
  }

  func testHungProcessIsEndedSoTheNextReadingCanStart() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let bin = folder.appendingPathComponent(".venv/bin")
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("stanza"), withIntermediateDirectories: true)
    // Stands for Python: it takes the request and never answers.
    let python = bin.appendingPathComponent("python")
    try Data("#!/bin/sh\nexec /bin/sleep 30\n".utf8).write(to: python)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: python.path)
    for name in ["config.json", "model.safetensors", "voices.npz"] {
      try Data().write(to: folder.appendingPathComponent(name))
    }
    let worker = HolosWorker(paths: HolosPaths(runtime: folder.path, model: folder.path, script: python.path,
                                               presets: ["Speaker_2"]), timeout: 0.3)
    for _ in 0..<2 {
      let started = ContinuousClock.now
      do { _ = try await worker.audio("Тест.", voice: HolosVoice(name: "Speaker_2")); XCTFail() } catch {}
      XCTAssertLessThan(started.duration(to: .now), .seconds(10))
    }
  }

  func testPersonalProfilesNeedTheHolosyLibrary() async throws {
    var paths = try paths()
    paths.library = "/none/library.sqlite"
    XCTAssertNil(paths.missing(for: paths.presetVoices[0]))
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
#endif
