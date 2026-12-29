import AppKit
import ChytankaCore
import XCTest
@testable import chytanka

final class UpdaterTests: XCTestCase {
  private static func response(_ url: URL, tag: String, status: Int = 200, draft: Bool = false,
                               prerelease: Bool = false) throws -> (Data, URLResponse) {
    let data = try JSONSerialization.data(withJSONObject: [
      "tag_name": tag, "draft": draft, "prerelease": prerelease, "html_url": "https://example.org/untrusted",
    ])
    return (data, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
  }

  @MainActor
  private func settle(_ updater: Updater) async throws {
    let limit = ContinuousClock.now + .seconds(3)
    while updater.state == .checking && ContinuousClock.now < limit {
      try await Task.sleep(for: .milliseconds(5))
    }
    XCTAssertNotEqual(updater.state, .checking)
  }

  @MainActor
  func testStableReleasesAndFailures() async throws {
    _ = NSApplication.shared
    let cases: [(String, Updater.State)] = [
      ("0.0.9", .current), ("v0.0.8", .ahead), ("v0.0.10", .available("v0.0.10")),
      ("0.1.0", .available("0.1.0")), ("v1.0.0-rc.1", .failed(.response)), ("v0..3", .failed(.response)),
      ("v0.0.12/other", .failed(.response)), ("v1.0.0", .failed(.response)), ("v2.0.0", .failed(.response)),
      ("403", .failed(.limited)), ("offline", .failed(.offline)), ("invalid", .failed(.response)),
    ]
    for (tag, expected) in cases {
      var calls = 0
      var opened: [URL] = []
      let updater = Updater(installed: "0.0.9", fetch: { url in
        calls += 1
        XCTAssertEqual(url.absoluteString, "https://api.github.com/repos/ihororlovskyi/chytanka/releases/latest")
        if tag == "offline" { throw URLError(.notConnectedToInternet) }
        if tag == "invalid" { return (Data(), try Self.response(url, tag: tag).1) }
        return try Self.response(url, tag: tag == "403" ? "v0.0.10" : tag,
                                 status: tag == "403" ? 403 : 200, draft: tag == "v1.0.0", prerelease: tag == "v2.0.0")
      }, open: { opened.append($0) }, present: { _ in })
      let delegate = AppDelegate(updater: updater)
      let menu = delegate.statusMenu
      let index = menu.index(of: updater.item)
      XCTAssertEqual(calls, 0)
      XCTAssertEqual(updater.state, .idle)
      menu.performActionForItem(at: index)
      menu.performActionForItem(at: index)
      XCTAssertEqual(updater.state, .checking)
      try await settle(updater)
      XCTAssertEqual(calls, 1)
      XCTAssertEqual(updater.state, expected, tag)
      XCTAssertTrue(opened.isEmpty)
      XCTAssertEqual(updater.item.title, "Check for Updates…")
      XCTAssertEqual(updater.checkButton.title, "Check Again")
      XCTAssertTrue(updater.checkButton.isEnabled)
      if case .available = expected {
        XCTAssertTrue(updater.releaseButton.isEnabled)
        menu.performActionForItem(at: index)
        XCTAssertEqual(calls, 1)
        updater.releaseButton.performClick(nil)
        XCTAssertEqual(opened.map(\.absoluteString), ["https://github.com/ihororlovskyi/chytanka/releases/tag/\(tag)"])
      } else {
        XCTAssertFalse(updater.releaseButton.isEnabled || updater.runButton.isEnabled)
      }
    }
  }

  @MainActor
  func testReleaseCandidateIsOfferedTheStableRelease() async throws {
    _ = NSApplication.shared
    for (installed, tag, expected) in [("0.0.11-rc1", "v0.0.11", Updater.State.available("v0.0.11")),
                                       ("0.0.11-rc1", "v0.0.10", .ahead), ("0.0.11", "v0.0.11", .current),
                                       ("0.0.11-beta", "v0.0.11", .failed(.version))] {
      let updater = Updater(installed: installed, fetch: { try Self.response($0, tag: tag) },
                            open: { _ in }, present: { _ in })
      var changes = 0
      updater.onChange = { changes += 1 }
      updater.show()
      try await settle(updater)
      XCTAssertEqual(updater.state, expected, installed + " " + tag)
      XCTAssertEqual(changes, 2)
    }
  }

  @MainActor
  func testCheckingAndViewingReleaseKeepCurrentReadingAndPause() async throws {
    _ = NSApplication.shared
    var queued = 0, continued = 0, opened = 0, requests = 0
    let speaker = Speaker(pauseSpeech: { _ in true }, resumeSpeech: { _ in continued += 1; return true },
                          enqueue: { _, _ in queued += 1 })
    let updater = Updater(installed: "0.0.8", fetch: { url in
      requests += 1
      return try Self.response(url, tag: requests == 3 ? "v0.0.8" : "v0.0.9")
    }, open: { _ in opened += 1 }, present: { _ in })
    let delegate = AppDelegate(speaker: speaker, updater: updater)
    delegate.bindReadingButton(nil)
    let menu = delegate.statusMenu
    speaker.speak("Раз. Два.", voiceIdentifier: nil, speed: .normal)
    menu.performActionForItem(at: menu.index(of: updater.item))
    try await settle(updater)
    XCTAssertEqual(updater.status.stringValue, "Available")
    updater.releaseButton.performClick(nil)
    XCTAssertTrue(speaker.isSpeaking && !speaker.isPaused)
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "Pause"))
    updater.checkButton.performClick(nil)
    try await settle(updater)
    updater.releaseButton.performClick(nil)
    XCTAssertEqual(opened, 2)
    XCTAssertTrue(speaker.isSpeaking && speaker.isPaused)
    updater.checkButton.performClick(nil)
    try await settle(updater)
    XCTAssertEqual(updater.status.stringValue, "Up to date")
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "Resume"))
    XCTAssertTrue(speaker.isSpeaking && !speaker.isPaused)
    XCTAssertEqual(queued, 1)
    XCTAssertEqual(continued, 1)
    speaker.stop()
  }

  @MainActor
  func testRunInTerminalOnlyPreparesTheShownCommand() async throws {
    _ = NSApplication.shared
    let resources = "/Applications/Chytanka.app/Contents/Resources"
    for (method, works) in [(UpdateMethod.homebrew, true), (.homebrew, false), (.standalone(resources), true), (.unknown, true)] {
      var prepared: [String] = []
      let updater = Updater(installed: "0.0.10", fetch: { try Self.response($0, tag: "v0.0.11") },
                            open: { _ in XCTFail() }, present: { _ in }, method: method,
                            prepare: { prepared.append($0); return works })
      _ = updater.item.target?.perform(updater.item.action)
      XCTAssertFalse(updater.runButton.isEnabled || updater.releaseButton.isEnabled)
      XCTAssertTrue(updater.command.isHidden && updater.copyRow.isHidden)
      XCTAssertEqual(updater.status.stringValue, "Checking")
      XCTAssertFalse(updater.checkButton.isEnabled)
      try await settle(updater)
      let buttons = try XCTUnwrap(updater.runButton.superview as? NSStackView).arrangedSubviews.compactMap { $0 as? NSButton }
      XCTAssertEqual(buttons.map(\.title), ["View Release on GitHub", "Check Again", "Run in Terminal"])
      XCTAssertTrue(buttons.allSatisfy { !$0.isHidden && $0.keyEquivalent.isEmpty && $0.bezelColor == nil })
      XCTAssertEqual(updater.command.stringValue, method.command ?? "")
      XCTAssertEqual(updater.command.isHidden, method == .unknown)
      XCTAssertEqual(updater.runButton.isEnabled, method != .unknown)
      XCTAssertTrue(prepared.isEmpty)
      guard let command = method.command else {
        XCTAssertFalse(updater.hint.isHidden)
        continue
      }
      updater.runButton.performClick(nil)
      let limit = ContinuousClock.now + .seconds(3)
      while !updater.runButton.isEnabled && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
      XCTAssertEqual(prepared, [command])
      XCTAssertEqual(updater.copyRow.isHidden, works)
      XCTAssertFalse(updater.hint.isHidden || updater.command.isHidden)
    }
  }

  @MainActor
  func testRepeatedRunInTerminalNeverOpensASecondTerminal() async throws {
    _ = NSApplication.shared
    for works in [true, false] {
      var prepared = 0, forward = 0
      let updater = Updater(installed: "0.0.11-rc1", fetch: { try Self.response($0, tag: "v0.0.11") },
                            open: { _ in XCTFail() }, present: { _ in }, method: .homebrew,
                            prepare: { _ in prepared += 1; return works },
                            bringTerminalForward: { forward += 1 })
      updater.show()
      try await settle(updater)
      // A double click, and another click once the terminal is ready.
      updater.runButton.performClick(nil)
      updater.runButton.performClick(nil)
      let limit = ContinuousClock.now + .seconds(3)
      while !updater.runButton.isEnabled && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
      updater.runButton.performClick(nil)
      try await Task.sleep(for: .milliseconds(30))
      XCTAssertEqual(prepared, 1)
      XCTAssertEqual(forward, works ? 1 : 0)
      XCTAssertEqual(updater.copyRow.isHidden, works)
      // The result of a new check may be prepared again.
      updater.checkButton.performClick(nil)
      try await settle(updater)
      updater.runButton.performClick(nil)
      while prepared < 2 && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
      XCTAssertEqual(prepared, 2)
    }
  }

  @MainActor
  func testAnEarlierPreparationFinishingLateChangesNothing() async throws {
    _ = NSApplication.shared
    var waiting: [CheckedContinuation<Bool, Never>] = []
    let updater = Updater(installed: "0.0.11-rc1", fetch: { try Self.response($0, tag: "v0.0.11") },
                          open: { _ in }, present: { _ in }, method: .homebrew,
                          prepare: { _ in await withCheckedContinuation { waiting.append($0) } },
                          bringTerminalForward: {})
    func wait(_ condition: () -> Bool) async throws {
      let limit = ContinuousClock.now + .seconds(3)
      while !condition() && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
      XCTAssertTrue(condition())
    }
    updater.show()
    try await settle(updater)
    updater.runButton.performClick(nil)
    try await wait { waiting.count == 1 }
    updater.checkButton.performClick(nil)
    try await settle(updater)
    updater.runButton.performClick(nil)
    try await wait { waiting.count == 2 }
    waiting[0].resume(returning: false)
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertFalse(updater.runButton.isEnabled)
    XCTAssertTrue(updater.copyRow.isHidden && updater.hint.isHidden)
    waiting[1].resume(returning: true)
    try await wait { updater.runButton.isEnabled }
    XCTAssertFalse(updater.hint.isHidden)
    XCTAssertTrue(updater.copyRow.isHidden)
  }

  /// A copy of the installer for a stand-in app in `root`. Its curl never downloads anything.
  private func installer(in root: URL, curl: String) throws -> ([String]) throws -> String {
    let app = root.appendingPathComponent("Chytanka.app"), bin = root.appendingPathComponent("bin")
    for folder in [app.appendingPathComponent("Contents"), bin] {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    let source = StatusIconTests.resources.deletingLastPathComponent().appendingPathComponent("install.sh")
    let script = try String(contentsOf: source, encoding: .utf8)
      .replacingOccurrences(of: "/Applications/Chytanka.app", with: app.path)
      .replacingOccurrences(of: "/Caskroom/chytanka", with: "/Caskroom/none-" + UUID().uuidString)
    XCTAssertFalse(script.contains("\"/Applications"))
    let copy = root.appendingPathComponent("install.sh")
    try script.write(to: copy, atomically: true, encoding: .utf8)
    // Without ditto an installation ends before it touches the app.
    for (name, body) in [("curl", curl), ("ditto", "exit 1"),
                         ("pkill", "exit 0"), ("tccutil", "exit 0"), ("open", "exit 0")] {
      let stub = bin.appendingPathComponent(name)
      try ("#!/bin/sh\n" + body + "\n").write(to: stub, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stub.path)
    }
    return { arguments in
      let process = Process(), output = Pipe()
      process.executableURL = URL(fileURLWithPath: "/bin/sh")
      process.arguments = [copy.path] + arguments
      process.environment = ["PATH": bin.path + ":/usr/bin:/bin", "TMPDIR": NSTemporaryDirectory()]
      process.standardOutput = output
      process.standardError = output
      try process.run()
      let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      process.waitUntilExit()
      return text
    }
  }

  func testInstallerUpdatesAReleaseCandidateToItsRelease() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let run = try installer(in: root, curl: "case \"$*\" in *api.github.com*) echo '\"tag_name\": \"v0.0.11\"' ;; *) exit 1 ;; esac")
    for (candidate, updates) in [("rc1", true), (nil, false)] {
      var info: [String: Any] = ["CFBundleShortVersionString": "0.0.11"]
      info[AboutInfo.prereleaseKey] = candidate
      try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        .write(to: root.appendingPathComponent("Chytanka.app/Contents/Info.plist"))
      let text = try run(["update"])
      XCTAssertEqual(text.contains("Downloading Chytanka v0.0.11"), updates, text)
      XCTAssertEqual(text.contains("up to date"), !updates, text)
    }
  }

  func testInstallerFindsAReleaseWhicheverFormItsTagHas() throws {
    for (version, tag, requests) in [
      ("0.0.5", "0.0.5", ["0.0.5/Chytanka-0.0.5"]),
      ("v0.0.5", "0.0.5", ["0.0.5/Chytanka-0.0.5"]),
      ("0.0.12", "v0.0.12", ["v0.0.12/Chytanka-v0.0.12"]),
      ("v0.0.12", "v0.0.12", ["v0.0.12/Chytanka-v0.0.12"]),
      ("0.0.13", "0.0.13", ["0.0.13/Chytanka-v0.0.13"]),
      ("0.0.13", "v0.0.13", ["0.0.13/Chytanka-v0.0.13", "v0.0.13/Chytanka-v0.0.13"]),
      ("v0.0.13", "0.0.13", ["v0.0.13/Chytanka-v0.0.13", "0.0.13/Chytanka-v0.0.13"]),
      ("v0.0.13", "v0.0.13", ["v0.0.13/Chytanka-v0.0.13"]),
      ("0.0.13", "none", ["0.0.13/Chytanka-v0.0.13", "v0.0.13/Chytanka-v0.0.13"]),
    ] {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let log = root.appendingPathComponent("requests")
      let run = try installer(in: root, curl: """
        for url; do :; done
        echo "${url#*/releases/download/}" >> '\(log.path)'
        case "$url" in */download/\(tag)/*) exit 0 ;; esac
        echo "curl: (22) 404" >&2
        exit 22
        """)
      let text = try run(["install", version])
      XCTAssertEqual(try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init),
                     requests.map { $0 + ".zip" }, "\(version) \(tag)")
      XCTAssertEqual(text.contains("404"), tag == "none", text)
      XCTAssertEqual(text.contains("Could not download"), tag == "none", text)
    }
  }

  @MainActor
  func testTerminalScriptNeverSendsReturn() async throws {
    let rejected = await TerminalLauncher.prepare("true\n")
    XCTAssertFalse(rejected)
    XCTAssertTrue(TerminalLauncher.script.contains("newline NO"))
    XCTAssertFalse(TerminalLauncher.script.contains("do script"))
  }
}
