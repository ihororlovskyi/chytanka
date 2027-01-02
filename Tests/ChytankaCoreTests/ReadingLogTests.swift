import XCTest
import ChytankaCore

final class ReadingLogTests: XCTestCase {
  func testEntriesAreAppendedToAPrivateFile() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = ReadingLog(file: folder.appendingPathComponent("Chytanka/reading.log"))
    try log.append(source: "Selection", voice: "Lesya", characters: 7)
    try log.append(source: "Pi", voice: "Lesya", characters: 8, resume: "pi --session a")
    let entries = try String(contentsOf: log.file, encoding: .utf8).components(separatedBy: "\n")
    XCTAssertEqual(entries.count, 3)
    XCTAssertNotNil(entries[0].range(of: #"^\[\d{4}-\d\d-\d\d \d\d:\d\d:\d\d (Z|[+-]\d\d:\d\d)\] Selection \| Lesya \| 7 characters$"#, options: .regularExpression))
    XCTAssertTrue(entries[1].hasSuffix("] Pi | Lesya | 8 characters | pi --session a"))
    func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
    XCTAssertEqual(try mode(log.file), 0o600)
    XCTAssertEqual(try mode(log.file.deletingLastPathComponent()), 0o700)
  }

  func testEntriesAreReadBackNewestFirst() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = ReadingLog(file: folder.appendingPathComponent("reading.log"))
    XCTAssertEqual(log.entries(), [])
    let date = Date(timeIntervalSince1970: 1_798_000_000)
    try log.append(source: "Selection", voice: "Lesya", characters: 7, at: date)
    // Lines of an older format and any other text are left out.
    let handle = try FileHandle(forWritingTo: log.file)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("[2026-12-30 22:10:00 +02:00] Selection | Lesya\nSome text | 5 characters\n\n".utf8))
    try handle.close()
    try log.append(source: "Pi", voice: "Lesya", characters: 8, resume: "cd '/a | b' && pi --session a", at: date)
    XCTAssertEqual(log.entries(), [
      ReadingLog.Entry(date: date, source: "Pi", voice: "Lesya", characters: 8, resume: "cd '/a | b' && pi --session a"),
      ReadingLog.Entry(date: date, source: "Selection", voice: "Lesya", characters: 7, resume: nil),
    ])
    // Only the end of a long file is read, and the cut line is left out.
    for _ in 0..<40 { try log.append(source: "Pi", voice: String(repeating: "я", count: 5_000), characters: 1, at: date) }
    let entries = log.entries()
    XCTAssertTrue((20..<40).contains(entries.count) && entries.allSatisfy { $0.voice.count == 5_000 })
    try log.clear()
    XCTAssertEqual(log.entries(), [])
  }

  /// The user names a personal voice in another app, so the name can hold anything.
  func testAnyVoiceNameKeepsItsLineReadable() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = ReadingLog(file: folder.appendingPathComponent("reading.log"))
    let names = ["Мій голос", "a | b", "a | 5 characters | c", "a\nb", "a\r\nb", "a\u{2028}b\u{85}c", "a\\u{7c}b\\", "|", "\u{301}a", ""]
    for name in names { try log.append(source: "Pi", voice: name, characters: 8, resume: "pi --session a") }
    let text = try String(contentsOf: log.file, encoding: .utf8)
    XCTAssertEqual(text.unicodeScalars.filter { CharacterSet.newlines.contains($0) }.count, names.count)
    let entries = Array(log.entries().reversed())
    XCTAssertEqual(entries.map { Array($0.voice.unicodeScalars) }, names.map { Array($0.unicodeScalars) })
    XCTAssertTrue(entries.allSatisfy { $0.source == "Pi" && $0.characters == 8 && $0.resume == "pi --session a" })
  }

  func testResumeCommands() throws {
    let session = try XCTUnwrap(AgentSession(id: "0a-1", folder: "/tmp/a b"))
    XCTAssertEqual(SummaryAgent.connected.map(session.resumeCommand),
                   ["claude --resume 0a-1", "codex resume 0a-1", "pi --session 0a-1"].map { "cd '/tmp/a b' && " + $0 })
    // Only a plain id may become a part of a command. A strange folder is left out.
    for id in ["", "a b", "a;b", "$(a)", "-a", "a\n"] { XCTAssertNil(AgentSession(id: id, folder: nil), id) }
    for folder in ["/tmp/\nx", "/tmp/\u{2028}x"] {
      XCTAssertEqual(AgentSession(id: "a", folder: folder)?.resumeCommand(for: .codex), "codex resume a")
    }
  }
}
