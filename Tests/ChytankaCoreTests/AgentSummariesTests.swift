import XCTest
import ChytankaCore

final class AgentSummariesTests: XCTestCase {
  @MainActor
  func testStopHook() async throws {
    let id = UUID().uuidString
    let home = URL(fileURLWithPath: "/tmp").appendingPathComponent(id)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: home) }
    let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
    defer { defaults.removePersistentDomain(forName: id) }
    let summaries = AgentSummaries(defaults: defaults)
    let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/agent-stop.py")

    let devScript = home.appendingPathComponent("Chytanka Dev.app/Contents/Resources/agent-stop.py")
    try FileManager.default.createDirectory(at: devScript.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: script, to: devScript)

    func send(_ message: String, event: String = "Stop", dev: Bool = false, turn: String? = nil, mode: String = "claude") throws -> Process {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
      process.arguments = ["python3", "-I", dev ? devScript.path : script.path, turn == nil ? mode : "codex"]
      process.standardOutput = FileHandle.nullDevice
      process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
      let pipe = Pipe()
      process.standardInput = pipe
      let data = try JSONSerialization.data(withJSONObject: [
        "hook_event_name": event, "session_id": "synthetic", "last_assistant_message": message,
        "transcript_path": "/never/read", "turn_id": turn ?? ""
      ])
      try process.run()
      pipe.fileHandleForWriting.write(data)
      pipe.fileHandleForWriting.closeFile()
      return process
    }

    func finish(_ processes: [Process]) async throws {
      for process in processes {
        while process.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(process.terminationStatus, 0)
      }
      try await Task.sleep(for: .milliseconds(100))
    }

    func prompt(_ mode: String) async throws -> String {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
      process.arguments = ["-I", script.path, mode + "-prompt"]
      process.environment = ["HOME": home.path]
      let input = Pipe(), output = Pipe()
      process.standardInput = input
      process.standardOutput = output
      try process.run()
      input.fileHandleForWriting.write(Data(#"{"hook_event_name":"UserPromptSubmit","prompt":"private"}"#.utf8))
      input.fileHandleForWriting.closeFile()
      try await finish([process])
      let data = output.fileHandleForReading.readDataToEndOfFile()
      let result = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [String: String]])
      let context = try XCTUnwrap(result["hookSpecificOutput"]?["additionalContext"])
      XCTAssertFalse(context.contains("private"))
      return context
    }

    let label = "Підсумок для Лесі: "
    try await finish([send(label + "Closed")])
    let voice = VoicePreference(in: defaults)
    _ = voice.migrateToSharedVoice()
    var spoken: [String] = []
    try summaries.listen(home: home, development: false) { _, text in
      spoken.append((voice.cloudVoice?.rawValue ?? "local") + "/" + text)
    }
    let other = AgentSummaries(defaults: defaults)
    XCTAssertThrowsError(try other.listen(home: home, development: false) { _, _ in XCTFail() })
    XCTAssertFalse(summaries[.claude])
    try await finish([send(label + "Off")])
    summaries[.claude] = true
    XCTAssertTrue(other[.claude])
    let reply = "Private text\n\n" + label + "Готово [тут](https://example.org) `code`"
    try await finish([send(reply), send(reply), send("No label"), send(label + "Ignored", event: "SubagentStop")])
    XCTAssertEqual(spoken, ["local/Готово тут"])
    let parallel = "claude-parallel"
    let own = "Підсумок для Читанки: "
    let claudeOn = try await prompt(parallel)
    XCTAssertTrue(claudeOn.hasSuffix("Підсумок для Читанки:"))
    let codexOff = try await prompt("codex")
    XCTAssertFalse(codexOff.contains("Підсумок для"))
    let legacy = home.appendingPathComponent(".claude/hooks/lesya_summary.py")
    try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("LESYA_SUMMARY_ENABLED = True".utf8).write(to: legacy)
    let both = try await prompt(parallel)
    XCTAssertTrue(both.hasSuffix("Підсумок для Читанки:\nПідсумок для Лесі:"))
    try await finish([send(own + "Off target"), send(label + "Legacy", mode: parallel),
                      send(label + "Both\n\n" + own + "Both", mode: parallel),
                      send(own + "Earlier\n\nOther", mode: parallel)])
    XCTAssertEqual(spoken, ["local/Готово тут"])
    let final = "Private\n\n" + own + "Окремо"
    try await finish([send(final, mode: parallel), send(final, mode: parallel)])
    try await finish([send(label + "Migration", mode: "claude-lesya")])
    XCTAssertEqual(spoken.suffix(2), ["local/Окремо", "local/Migration"])
    spoken.removeLast(2)
    try await finish([send(own + "First\n\n" + label + "Second", mode: parallel)])
    XCTAssertEqual(spoken.last, "local/First")
    spoken.removeLast()
    voice.select(OpenAIVoice.marin.identifier, for: nil) { _ in true }
    try await finish([send(reply), send(label + "Далі")])
    // A dev bundle and an installed app may run side by side.
    var devSpoken: [String] = []
    try other.listen(home: home, development: true) { _, text in devSpoken.append(text) }
    try await finish([send(label + "Dev", dev: true), send(label + "Installed")])
    XCTAssertEqual(devSpoken, ["Dev"])
    summaries[.claude] = false
    try await finish([send(label + "Disabled")])
    XCTAssertFalse(summaries[.codex])
    try await finish([send("Codex off", turn: "off")])
    summaries[.codex] = true
    let legacyOnly = try await prompt(parallel)
    XCTAssertTrue(legacyOnly.hasSuffix("Підсумок для Лесі:"))
    XCTAssertFalse(legacyOnly.contains("Читанки:"))
    let codexOn = try await prompt("codex")
    XCTAssertTrue(codexOn.hasSuffix("Підсумок для Читанки:"))
    try await finish([send("Unmarked", turn: "ignore"), send(label + "Legacy", turn: "ignore2")])
    try await finish([send(own + "Final", turn: "1"), send(own + "Final", turn: "1"), send("Intermediate", event: "PostToolUse", turn: "2")])
    try await finish([send(own + "Final", turn: "2"), send(label + "Still off")])
    XCTAssertEqual(spoken, ["local/Готово тут", "marin/Далі", "marin/Installed", "marin/Final", "marin/Final"])
  }
}
