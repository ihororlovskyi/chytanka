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

    func send(_ message: String, event: String = "Stop", turn: String? = nil, mode: String = "claude", session: String = "synthetic") throws -> Process {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
      process.arguments = ["python3", "-I", script.path, turn == nil ? mode : "codex"]
      process.standardOutput = FileHandle.nullDevice
      process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
      let pipe = Pipe()
      process.standardInput = pipe
      let data = try JSONSerialization.data(withJSONObject: [
        "hook_event_name": event, "session_id": session, "last_assistant_message": message,
        "transcript_path": "/never/read", "turn_id": turn ?? "", "cwd": "/tmp/It's here"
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

    func prompt(_ mode: String, event: String = "") async throws -> String {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
      process.arguments = ["-I", script.path, mode + "-prompt"]
      process.environment = ["HOME": home.path]
      let input = Pipe(), output = Pipe()
      process.standardInput = input
      process.standardOutput = output
      try process.run()
      input.fileHandleForWriting.write(Data(#"{\#(event)"hook_event_name":"UserPromptSubmit","prompt":"private"}"#.utf8))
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
    var unread: [SummaryAgent] = []
    var sessions: [String] = [], ended: [String] = []
    var identified: [AgentSession?] = []
    try summaries.listen(home: home, unread: { unread.append($0) }, ended: { ended.append($0) }, play: { _, text, session, real in
      sessions.append(session)
      identified.append(real)
      spoken.append((voice.cloudVoice?.name.lowercased() ?? "local") + "/" + text)
    })
    let other = AgentSummaries(defaults: defaults)
    XCTAssertThrowsError(try other.listen(home: home) { _, _, _, _ in XCTFail() })
    XCTAssertFalse(summaries[.claude])
    XCTAssertFalse(summaries.isEnabled)
    summaries.isEnabled = true
    try await finish([send(label + "Off")])
    summaries[.claude] = true
    XCTAssertTrue(other[.claude])
    let reply = "Private text\n\n" + label + "Готово [тут](https://example.org) `code`"
    try await finish([send(reply), send(reply), send("No label"), send(label + "Ignored", event: "SubagentStop")])
    XCTAssertEqual(spoken, ["local/Готово тут"])
    let parallel = "claude-parallel"
    let own = "Підсумок для Читанки: "
    let claudeOn = try await prompt(parallel)
    XCTAssertTrue(claudeOn.hasSuffix("Увімкнені мітки:\n♆"))
    XCTAssertTrue(claudeOn.contains("назва репозиторію"))
    XCTAssertTrue(claudeOn.contains("рядок ---"))
    let codexOff = try await prompt("codex")
    XCTAssertFalse(codexOff.contains("Підсумок для"))
    let legacy = home.appendingPathComponent(".claude/hooks/lesya_summary.py")
    try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("LESYA_SUMMARY_ENABLED = True".utf8).write(to: legacy)
    let both = try await prompt(parallel)
    XCTAssertTrue(both.hasSuffix("Увімкнені мітки:\n♆\nПідсумок для Лесі:"))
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
    // The label may stand in a paragraph of its own, but only right before the last one.
    let ownLine = own.trimmingCharacters(in: .whitespaces), lesyaLine = label.trimmingCharacters(in: .whitespaces)
    try await finish([send("Private\n\n" + ownLine + "\n\nНижче", mode: parallel)])
    try await finish([send(ownLine + "\n\nПерша\n\n" + lesyaLine + "\n\nДруга", mode: parallel)])
    XCTAssertEqual(spoken.suffix(2), ["local/Нижче", "local/Перша"])
    spoken.removeLast(2)
    // The requested form: a divider, the label on its own line, then the text.
    try await finish([send("Private\n\n---\n\n" + ownLine + "\nЗ роздільником", mode: parallel)])
    try await finish([send("Private\n---\n" + ownLine + "\nТретя\n\n---\n\n" + lesyaLine + "\nЧетверта", mode: parallel)])
    XCTAssertEqual(spoken.suffix(2), ["local/З роздільником", "local/Третя"])
    spoken.removeLast(2)
    // The mark, also beside the old label. Inside a line both are ordinary text of the answer.
    let read = [
      "Про ♆ і мітку \(ownLine)\n\n---\n\n♆ Читанка. Знак ♆ є": "Читанка. Знак є",
      "Private\n\n♆ \(own)Обидві": "Обидві",
      "Private\n\n♆\n\nНижче знака": "Нижче знака",
      "♆ Перша зі знаком\n\n\(lesyaLine)\nДруга": "Перша зі знаком",
    ]
    for (message, text) in read {
      try await finish([send(message, mode: parallel)])
      XCTAssertEqual(spoken.last, "local/" + text)
      spoken.removeLast()
    }
    unread = []
    for message in ["♆ One\n\n♆ Two", "```\n♆ Quoted\n\n♆", "♆ One\n\nOther"] {
      try await finish([send(message, mode: parallel)])
    }
    try await finish([send("Only a mention of ♆ here", mode: parallel)])
    XCTAssertEqual(spoken, ["local/Готово тут"])
    XCTAssertEqual(unread, [.claude, .claude, .claude])
    unread = []
    try await finish([send(ownLine + "\n\nOne\n\nTwo", mode: parallel)])
    try await finish([send(ownLine, mode: parallel)])
    try await finish([send("```\n" + ownLine + "\n\nCode\n```", mode: parallel), send("No label", mode: parallel)])
    XCTAssertEqual(spoken, ["local/Готово тут"])
    XCTAssertEqual(unread, [.claude, .claude, .claude])
    voice.select(OpenAIVoice.marin.identifier, for: nil) { _ in true }
    try await finish([send(reply), send(label + "Далі")])
    summaries[.claude] = false
    try await finish([send(label + "Disabled")])
    XCTAssertFalse(summaries[.codex])
    try await finish([send("Codex off", turn: "off")])
    summaries[.codex] = true
    let legacyOnly = try await prompt(parallel)
    XCTAssertTrue(legacyOnly.hasSuffix("Підсумок для Лесі:"))
    XCTAssertFalse(legacyOnly.contains("♆") || legacyOnly.contains("Читанки:") || legacyOnly.contains("назва репозиторію"))
    let codexOn = try await prompt("codex")
    XCTAssertTrue(codexOn.hasSuffix("Увімкнені мітки:\n♆"))
    // A Pi extension connected before the mark looks for the old label, a new one asks for the mark.
    summaries[.pi] = true
    let piOld = try await prompt("pi"), piNew = try await prompt("pi", event: #""mark":true,"#)
    XCTAssertTrue(piOld.hasSuffix("Підсумок для Читанки:") && !piOld.contains("♆"))
    XCTAssertTrue(piNew.hasSuffix("Увімкнені мітки:\n♆"))
    summaries[.pi] = false
    try await finish([send("Unmarked", turn: "ignore"), send(label + "Legacy", turn: "ignore2")])
    try await finish([send(own + "Final", turn: "1"), send(own + "Final", turn: "1"), send("Intermediate", event: "PostToolUse", turn: "2")])
    try await finish([send(own + "Final", turn: "2"), send(label + "Still off")])
    XCTAssertEqual(spoken, ["local/Готово тут", "marin/Далі", "marin/Final", "marin/Final"])

    // The switch above all agents blocks prompts and speech and keeps their own settings.
    let count = spoken.count
    summaries.isEnabled = false
    XCTAssertTrue(summaries[.codex] && !summaries.isReading(.codex))
    let blocked = try await prompt("codex")
    XCTAssertFalse(blocked.contains("♆") || blocked.contains("Підсумок для Читанки:"))
    try await finish([send(own + "Blocked", turn: "3")])
    summaries.isEnabled = true
    // Waiting in the socket when the switch goes off: must not play after it is on again.
    let late = try send(own + "Late", turn: "4")
    late.waitUntilExit()
    summaries.isEnabled = false
    summaries.isEnabled = true
    try await finish([late])
    XCTAssertEqual(spoken.count, count)
    try await finish([send(own + "Again", turn: "5")])
    XCTAssertEqual(spoken.last, "marin/Again")
    // Every reply of one session carries the same hash, another session has another one.
    XCTAssertEqual(Set(sessions).count, 1)
    try await finish([send(own + "Again", turn: "5", session: "another")])
    XCTAssertEqual(spoken.count, count + 2)
    XCTAssertEqual(Set(sessions).count, 2)
    XCTAssertTrue(sessions.allSatisfy { $0.count == 16 })
    // The real session comes with the summary, with the command that opens it again.
    let another = try XCTUnwrap(XCTUnwrap(identified.last))
    XCTAssertEqual(another, AgentSession(id: "another", folder: "/tmp/It's here"))
    XCTAssertEqual(another.resumeCommand(for: .codex), #"cd '/tmp/It'\''s here' && codex resume another"#)
    // The end of a session carries the same hash, also while reading is off, and plays nothing.
    summaries.isEnabled = false
    for mode in ["codex-end", "claude-parallel-end", "claude-summary-end", "pi-end"] {
      try await finish([send("", event: "SessionEnd", mode: mode, session: "another")])
    }
    try await finish([send("", event: "Stop", mode: "codex-end", session: "another")])
    summaries.isEnabled = true
    XCTAssertEqual(ended, Array(repeating: try XCTUnwrap(sessions.last), count: 4))
    XCTAssertEqual(spoken.count, count + 2)
    XCTAssertTrue(summaries[.codex] && !summaries[.claude])
  }

  /// A reviewer or another helper that an agent starts reads nothing aloud. The user's own session does.
  @MainActor
  func testOnlySessionsOfTheUserAreRead() async throws {
    let id = UUID().uuidString
    let home = URL(fileURLWithPath: "/tmp").appendingPathComponent(id)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: home) }
    let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
    defer { defaults.removePersistentDomain(forName: id) }
    let summaries = AgentSummaries(defaults: defaults)
    summaries.isEnabled = true
    for agent in SummaryAgent.allCases { summaries[agent] = true }
    var read: [String] = []
    var sources: [SummaryAgent] = [], known: [AgentSession?] = []
    try summaries.listen(home: home) { agent, text, _, session in
      read.append(text)
      sources.append(agent)
      known.append(session)
    }
    let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/agent-stop.py")
    /// The hook as an agent starts it. Returns its output.
    func hook(_ mode: String, _ event: [String: String], _ environment: [String: String], parent: [String] = []) async throws -> String {
      let process = Process(), input = Pipe(), output = Pipe()
      let command = ["/usr/bin/python3", "-I", script.path, mode]
      if parent.isEmpty {
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst())
      } else {
        // A stand-in for Codex that starts the hook: only the arguments count. It runs the file in BASH_ENV.
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", "BASH_ENV=run exec -a codex /bin/bash -s -- \"$@\"", "-"] + parent
        try "\(command.map { "'\($0)'" }.joined(separator: " ")); exit 0\n"
          .write(to: home.appendingPathComponent("run"), atomically: true, encoding: .utf8)
      }
      process.currentDirectoryURL = home
      process.environment = environment.merging(["HOME": home.path]) { $1 }
      process.standardInput = input
      process.standardOutput = output
      try process.run()
      input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: event))
      try input.fileHandleForWriting.close()
      while process.isRunning { try await Task.sleep(for: .milliseconds(10)) }
      XCTAssertEqual(process.terminationStatus, 0)
      try await Task.sleep(for: .milliseconds(50))
      return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    let cases: [(String, [String: String], [String], Bool)] = [
      ("claude-parallel", ["CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "cli"], [], true),
      ("claude-parallel", ["CLAUDE_CODE_ENTRYPOINT": "claude-vscode"], [], true),
      ("claude-parallel", ["CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "sdk-cli"], [], false),
      ("claude-summary", ["CLAUDE_CODE_ENTRYPOINT": "sdk-py"], [], false),
      ("codex", [:], [], true),
      ("codex", [:], ["resume"], true),
      ("codex", [:], ["-m", "exec", "resume"], true),
      ("codex", [:], ["exec"], false),
      ("codex", [:], ["--profile", "default", "--search", "-c", "a=b", "exec"], false),
      ("codex", [:], ["-c", "note = \"two words\"", "exec"], false),
      ("codex", [:], ["-c", "note = \"to exec\"", "please exec this"], true),
      ("codex", ["CLAUDECODE": "1"], [], false),
      ("codex", ["CODEX_THREAD_ID": "outer"], [], false),
    ]
    for (number, (mode, environment, parent, isRead)) in cases.enumerated() {
      let asked = try await hook(mode + "-prompt", ["hook_event_name": "UserPromptSubmit"], environment, parent: parent)
      let answer = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(asked.utf8)) as? [String: [String: String]])
      XCTAssertEqual(answer["hookSpecificOutput"]?["additionalContext"]?.hasSuffix("♆"), isRead, "prompt \(number)")
      _ = try await hook(mode, ["hook_event_name": "Stop", "session_id": "s", "turn_id": "\(number)", "prompt_id": "\(number)",
                                "cwd": home.path, "last_assistant_message": "♆ \(number)"], environment, parent: parent)
      XCTAssertEqual(read, isRead ? ["\(number)"] : [], "reply \(number)")
      read = []
    }
    // The statuses of a review script, as voice_status.py of the skill cross-review sends them: no folder, both ids of the turn.
    // Their switch and the switches of the agents do not touch each other.
    for (number, mode) in ["codex", "claude-summary", "pi"].enumerated() {
      for reviews in [false, true] {
        summaries[.review] = reviews
        for agent in SummaryAgent.connected { summaries[agent] = !reviews }
        (read, sources, known) = ([], [], [])
        let turn = "review \(number) \(reviews)"
        _ = try await hook(mode, ["hook_event_name": "Stop", "session_id": "cross-review:codex:/tmp/repo", "turn_id": turn, "prompt_id": turn,
                                  "last_assistant_message": "♆ Статус"], [:])
        XCTAssertEqual(read, reviews ? ["Статус"] : [], turn)
        XCTAssertEqual(sources, reviews ? [.review] : [], turn)
        XCTAssertEqual(known, reviews ? [nil] : [], turn)
        (read, sources) = ([], [])
        var session = ["hook_event_name": "Stop", "session_id": "user", "turn_id": turn, "last_assistant_message": "♆ Сесія"]
        if mode != "pi" {
          session["cwd"] = home.path
          session["prompt_id"] = turn
        }
        _ = try await hook(mode, session, [:])
        XCTAssertEqual(read, reviews ? [] : ["Сесія"], turn)
      }
    }
  }

  /// Two summaries of one session from different folders can mix their datagrams on the way.
  @MainActor
  func testMixedSummariesOfOneSessionKeepTheirFolders() async throws {
    let id = UUID().uuidString
    let home = URL(fileURLWithPath: "/tmp").appendingPathComponent(id)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: home) }
    let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
    defer { defaults.removePersistentDomain(forName: id) }
    let summaries = AgentSummaries(defaults: defaults)
    summaries.isEnabled = true
    summaries[.codex] = true
    var read: [String: String?] = [:]
    try summaries.listen(home: home) { _, text, _, session in read[text] = .some(session?.folder) }
    let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/agent-stop.py")
    let mix = """
    import importlib.util, socket, sys
    spec = importlib.util.spec_from_file_location("hook", sys.argv[1])
    hook = importlib.util.module_from_spec(spec); spec.loader.exec_module(hook)
    sent, send = [], hook.send
    hook.send = lambda client, data, target: sent.append(data)
    for name in ("a", "b"):
      hook.deliver({"hook_event_name": "Stop", "session_id": "s", "turn_id": name, "cwd": "/tmp/" + name,
                    "last_assistant_message": "\u{2646} " + name}, "codex")
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as client:
      for index in (0, 2, 1, 3): send(client, sent[index], str(hook.endpoint()))
    """
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = ["-I", "-B", "-c", mix, script.path]
    process.environment = ["HOME": home.path]
    try process.run()
    while process.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertEqual(process.terminationStatus, 0)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(read, ["a": "/tmp/a", "b": "/tmp/b"])
  }

  @MainActor
  func testSharedSwitchKeepsBehaviorAfterUpdate() throws {
    for wasReading in [false, true] {
      let id = UUID().uuidString
      let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
      defer { defaults.removePersistentDomain(forName: id) }
      defaults.set(wasReading, forKey: "chytanka.codex.enabled")
      let summaries = AgentSummaries(defaults: defaults)
      XCTAssertEqual(summaries.isEnabled, wasReading)
      // Later changes of one agent do not move the shared switch.
      summaries[.codex].toggle()
      XCTAssertEqual(summaries.isEnabled, wasReading)
    }
  }
}
