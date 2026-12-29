import XCTest
@testable import ChytankaCore

final class AgentHookTests: XCTestCase {
  private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  private var adapter: URL { home.appendingPathComponent("It's Dev.app/Contents/Resources/agent-stop.py") }

  override func setUpWithError() throws {
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws { try FileManager.default.removeItem(at: home) }

  private func preview(_ agent: SummaryAgent) throws -> AgentHook {
    try AgentHook(agent: agent, home: home, adapter: adapter)
  }

  func testExistingConfigAndRollback() throws {
    for agent in [SummaryAgent.claude, .codex] {
      let file = try preview(agent).file
      try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: false)
      let legacy = agent == .claude ? #",{"type":"command","command":"python3 ~/.claude/hooks/lesya_summary.py"}"# : ""
      let initial = Data("""
        {"statusLine":{"command":"keep"},"hooks":{"Start":[],"Stop":[{"hooks":[{"type":"command","command":"keep"}\(legacy)]}]}}
        """.utf8)
      try initial.write(to: file)
      let add = try preview(agent)
      XCTAssertFalse(add.connected)
      XCTAssertEqual(add.parallel, agent == .claude)
      XCTAssertFalse(add.restoresLesya)
      XCTAssertNil(add.before)
      XCTAssertEqual(try Data(contentsOf: file), initial)
      try add.apply()
      try add.apply()
      XCTAssertEqual(try Data(contentsOf: XCTUnwrap(add.backup)), initial)
      let remove = try preview(agent)
      XCTAssertTrue(remove.connected)
      XCTAssertEqual(remove.before, add.after)
      XCTAssertEqual(remove.promptCommand, add.promptCommand)
      XCTAssertEqual(add.promptCommand, try XCTUnwrap(add.after) + "-prompt")
      XCTAssertEqual(add.endCommand, try XCTUnwrap(add.after) + "-end")
      XCTAssertEqual(remove.endCommand, add.endCommand)
      XCTAssertEqual(remove.after, add.before)
      let connected = try Data(contentsOf: file)
      if agent == .claude {
        XCTAssertTrue(try XCTUnwrap(add.after).hasSuffix(" claude-parallel"))
        let root = try JSONSerialization.jsonObject(with: connected) as? NSDictionary
        let groups = try XCTUnwrap(root?["hooks"] as? NSDictionary)["Stop"] as? [NSDictionary]
        XCTAssertEqual(groups?.count, 2)
        let old = try JSONSerialization.jsonObject(with: initial) as? NSDictionary
        XCTAssertEqual(groups?.first, ((old?["hooks"] as? NSDictionary)?["Stop"] as? [NSDictionary])?.first)
      }
      try remove.apply()
      try remove.apply()
      XCTAssertEqual(try Data(contentsOf: XCTUnwrap(remove.backup)), connected)
      XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary,
                     try JSONSerialization.jsonObject(with: initial) as? NSDictionary)
    }
  }

  func testMissingAppDoesNotBlockAgentAndOldCommandsRemainRemovable() throws {
    for agent in [SummaryAgent.claude, .codex] {
      let add = try preview(agent)
      for command in [try XCTUnwrap(add.after), try XCTUnwrap(add.promptCommand), try XCTUnwrap(add.endCommand)] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
      }
      try add.apply()
      let original = try XCTUnwrap(add.after).components(separatedBy: " || ").last!
      func group(_ command: String) -> [[String: [[String: String]]]] {
        [["hooks": [["type": "command", "command": command]]]]
      }
      let hooks = ["Stop": group(original), "UserPromptSubmit": group(original + "-prompt")]
      try JSONSerialization.data(withJSONObject: ["hooks": hooks]).write(to: add.file)
      let old = try preview(agent)
      XCTAssertEqual(old.before, original)
      XCTAssertEqual(old.promptCommand, original + "-prompt")
      XCTAssertNil(old.endCommand, "connected before the session end was reported")
      try old.apply()
      XCTAssertFalse(try preview(agent).connected)
    }
  }

  func testMigrationAndDuplicateProtection() throws {
    let plain = try preview(.claude)
    let command = String(try XCTUnwrap(plain.after).components(separatedBy: " || ").last!.dropLast("-summary".count))
    let legacy = "python3 ~/.claude/hooks/lesya_summary.py"
    try plain.apply()
    func write(_ commands: [String]) throws {
      let entries = commands.map { ["type": "command", "command": $0] }
      try JSONSerialization.data(withJSONObject: ["hooks": ["Stop": [["hooks": entries]]]]).write(to: plain.file)
    }
    try write([command + "-lesya"])
    let restore = try preview(.claude)
    XCTAssertTrue(restore.restoresLesya)
    XCTAssertEqual(restore.after, legacy)
    try restore.apply()
    XCTAssertTrue(try preview(.claude).parallel)
    for mode in ["", "-lesya", "-parallel"] {
      try write([legacy, command + mode])
      let disconnect = try preview(.claude)
      XCTAssertTrue(disconnect.connected)
      XCTAssertNil(disconnect.after)
      try disconnect.apply()
      XCTAssertTrue(try preview(.claude).parallel)
    }
    for entries in [[legacy, legacy], [command, command + "-parallel"], [command + "-parallel", command + "-parallel"]] {
      try write(entries)
      XCTAssertThrowsError(try preview(.claude))
    }
  }

  func testPromptHookPreservesExistingAndRejectsDuplicates() throws {
    let add = try preview(.codex)
    try add.apply()
    let command = try XCTUnwrap(add.promptCommand)
    func write(_ prompts: [String]) throws {
      let entries = prompts.map { ["type": "command", "command": $0] }
      let data = try JSONSerialization.data(withJSONObject: ["hooks": ["UserPromptSubmit": [["hooks": entries]]]])
      try data.write(to: add.file)
    }
    try write([command, command])
    XCTAssertThrowsError(try preview(.codex))
    try write(["keep"])
    let original = try JSONSerialization.jsonObject(with: Data(contentsOf: add.file)) as? NSDictionary
    try preview(.codex).apply()
    try preview(.codex).apply()
    XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(contentsOf: add.file)) as? NSDictionary, original)
  }

  func testDisconnectPreservesLaterChanges() throws {
    let add = try preview(.codex)
    try add.apply()
    let other = ["type": "command", "command": "reader-added-later"]
    let original = ["type": "command", "command": try XCTUnwrap(add.after)]
    let data = try JSONSerialization.data(withJSONObject: ["hooks": ["Stop": [["hooks": [original, other]]]]])
    try data.write(to: add.file)
    try preview(.codex).apply()
    let result = try JSONSerialization.jsonObject(with: Data(contentsOf: add.file)) as? NSDictionary
    XCTAssertEqual(result, ["hooks": ["Stop": [["hooks": [other]]]]] as NSDictionary)
  }

  func testMissingFileAndConcurrentEdit() throws {
    let add = try preview(.codex)
    XCTAssertNil(add.backup)
    try add.apply()
    let remove = try preview(.codex)
    let changed = Data("{}".utf8)
    try changed.write(to: add.file)
    XCTAssertThrowsError(try remove.apply())
    XCTAssertEqual(try Data(contentsOf: add.file), changed)
  }

  func testRefuseInvalidAndCustomCommands() throws {
    let file = try preview(.claude).file
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: false)
    for value in ["{", #"{"hooks":false}"#, #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"custom lesya_summary.py"}]}]}}"#] {
      try Data(value.utf8).write(to: file)
      XCTAssertThrowsError(try preview(.claude))
      XCTAssertEqual(try Data(contentsOf: file), Data(value.utf8))
    }
  }
}

extension AgentHookTests {
  private func preparePi() throws {
    let resources = adapter.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
    let template = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/chytanka-pi.ts")
    try FileManager.default.copyItem(at: template, to: resources.appendingPathComponent("chytanka-pi.ts"))
  }

  func testPiConnectAndDisconnectOnlyManageOurExtension() throws {
    try preparePi()
    let add = try preview(.pi)
    XCTAssertEqual(add.file.path, home.appendingPathComponent(".pi/agent/extensions/chytanka.ts").path)
    XCTAssertFalse(FileManager.default.fileExists(atPath: add.file.path))
    try add.apply()
    try add.apply()
    let contents = try Data(contentsOf: add.file)
    let code = String(decoding: contents, as: UTF8.self)
    XCTAssertTrue(code.contains("agent_settled"))
    XCTAssertFalse(code.contains("__CHYTANKA_ADAPTER__"))
    XCTAssertTrue(code.contains(adapter.path))
    let other = add.file.deletingLastPathComponent().appendingPathComponent("other.ts")
    try Data("keep".utf8).write(to: other)
    let remove = try preview(.pi)
    XCTAssertTrue(remove.connected)
    try remove.apply()
    try remove.apply()
    XCTAssertFalse(FileManager.default.fileExists(atPath: add.file.path))
    XCTAssertEqual(try Data(contentsOf: XCTUnwrap(remove.backup)), contents)
    XCTAssertEqual(try String(contentsOf: other), "keep")
  }

  func testPiPreservesForeignAndConcurrentChanges() throws {
    try preparePi()
    let add = try preview(.pi)
    try add.apply()
    let remove = try preview(.pi)
    let edited = try Data(contentsOf: add.file) + Data("// custom".utf8)
    try edited.write(to: add.file)
    XCTAssertThrowsError(try remove.apply())
    XCTAssertThrowsError(try preview(.pi))
    XCTAssertEqual(try Data(contentsOf: add.file), edited)
  }

  func testPiDisconnectAfterTemplateChangeAndSharedDirectoryRefusal() throws {
    try preparePi()
    let add = try preview(.pi)
    try add.apply()
    let template = adapter.deletingLastPathComponent().appendingPathComponent("chytanka-pi.ts")
    let changed = try Data(contentsOf: template) + Data("// next release".utf8)
    try changed.write(to: template)
    let remove = try preview(.pi)
    XCTAssertTrue(remove.connected)
    try remove.apply()
    let parent = add.file.deletingLastPathComponent()
    for permissions in [0o720, 0o777] {
      try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: parent.path)
      XCTAssertThrowsError(try preview(.pi))
      XCTAssertThrowsError(try add.apply())
    }
  }

  func testRemovalPutsBackAFileEditedAtTheLastMoment() throws {
    let directory = home.appendingPathComponent("removal")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let file = directory.appendingPathComponent("chytanka.ts")
    let backup = directory.appendingPathComponent("backup")
    try Data("edited".utf8).write(to: file)
    XCTAssertThrowsError(try AgentHook.move(file, to: backup, containing: Data("original".utf8)))
    XCTAssertEqual(try String(contentsOf: file), "edited")
    try AgentHook.move(file, to: backup, containing: Data("edited".utf8))
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["backup"])
    XCTAssertEqual(try String(contentsOf: backup), "edited")
  }

  func testPiRefusesRedirectedParent() throws {
    try preparePi()
    let add = try preview(.pi)
    try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".pi"), withDestinationURL: home)
    XCTAssertThrowsError(try add.apply())
    XCTAssertThrowsError(try preview(.pi))
  }
}
