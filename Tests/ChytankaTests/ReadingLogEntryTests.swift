import AppKit
import ChytankaCore
import XCTest
@testable import chytanka

final class ReadingLogEntryTests: XCTestCase {
  @MainActor
  func testSelectionAndSummaryAreLogged() async throws {
    _ = NSApplication.shared
    let local = try XCTUnwrap(Speaker.ukrainianVoices().first, "Requires a Ukrainian system voice")
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(suite + "/reading.log")
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }
    var spoken: [String] = [], selected: String? = "Виділене."
    let speaker = Speaker(enqueue: { spoken.append($1.speechString) })
    let app = AppDelegate(speaker: speaker, settingsDefaults: defaults, canReadSelection: { true },
                          selectedText: { selected })
    app.bindReadingButton(nil)
    app.readingLog = ReadingLog(file: file)
    func press(_ title: String) { app.statusMenu.performActionForItem(at: app.statusMenu.indexOfItem(withTitle: title)) }
    func wait(_ count: Int) async throws {
      let limit = ContinuousClock.now + .seconds(3)
      while spoken.count < count && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
      try await Task.sleep(for: .milliseconds(20))
    }
    press("Read Selection")
    try await wait(1)
    press("Read Selection")
    selected = nil
    // Nothing is selected: nothing is read or logged.
    press("Read Selection")
    try await wait(1)
    app.summaries.isEnabled = true
    app.summaries[.claude] = true
    app.readSummary(.claude, "Висновок.", session: "hash", resume: "cd '/tmp' && claude --resume a-1")
    try await wait(2)
    speaker.stop()
    XCTAssertEqual(spoken, ["Виділене.", "Висновок."])
    let entries = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").dropLast()
    let voice = Speaker.title(of: local)
    XCTAssertEqual(entries.map { $0.drop { $0 != "]" }.dropFirst(2) }, [
      "Selection | \(voice) | 9 characters",
      "Claude Code | \(voice) | 9 characters | cd '/tmp' && claude --resume a-1",
    ])
  }

  @MainActor
  func testLogTab() throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let log = ReadingLog(file: FileManager.default.temporaryDirectory.appendingPathComponent(suite + "/reading.log"))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: log.file.deletingLastPathComponent())
    }
    let app = AppDelegate(settingsDefaults: defaults)
    app.readingLog = log
    let window = app.settingsWindow, pane = window.logPane
    let tab = try XCTUnwrap(window.toolbar?.items.last)
    XCTAssertEqual(tab.label, "Log")
    _ = NSApp.sendAction(try XCTUnwrap(tab.action), to: tab.target, from: tab)
    XCTAssertTrue(window.page == .log && pane.window === window)
    XCTAssertFalse(pane.empty.isHidden || pane.clear.isEnabled || pane.showFile.isEnabled)

    let command = "cd '/tmp' && claude --resume a-1"
    try log.append(source: "Claude Code", voice: "Lesya", characters: 1_234, resume: command)
    try log.append(source: "Selection", voice: "Lesya", characters: 7)
    app.refreshSettings(window)
    XCTAssertEqual(["Pi (cloud failed)", "Pi (other)", "Pi"].map(LogPane.title(ofSource:)), ["Pi (cloud failed)", "Pi (other)", "Pi"])
    XCTAssertTrue(pane.empty.isHidden && pane.clear.isEnabled && pane.showFile.isEnabled)
    XCTAssertEqual(pane.table.numberOfRows, 2)
    func view(_ column: Int, _ row: Int) -> NSView? { pane.table.view(atColumn: column, row: row, makeIfNecessary: true) }
    XCTAssertEqual((1...2).map { (view($0, 1) as? NSTableCellView)?.textField?.stringValue }, ["Claude Code", "Lesya"])
    XCTAssertNil(view(4, 0) as? NSButton, "a selection has no session")
    var copied: [String] = []
    pane.onCopy = { copied.append($0) }
    try XCTUnwrap(view(4, 1) as? NSButton).performClick(nil)
    XCTAssertEqual(copied, [command])

    app.confirmClearLog = { false }
    pane.clear.performClick(nil)
    XCTAssertEqual(pane.entries.count, 2)
    app.confirmClearLog = { true }
    pane.clear.performClick(nil)
    XCTAssertTrue(pane.entries.isEmpty && !pane.empty.isHidden && !pane.clear.isEnabled)
    XCTAssertFalse(FileManager.default.fileExists(atPath: log.file.path))
  }
}
