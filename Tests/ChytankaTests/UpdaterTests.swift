import AppKit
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
      ("0.1.0", .available("0.1.0")), ("v1.0.0-rc.1", .failed), ("v0..3", .failed),
      ("v0.0.12/other", .failed), ("v1.0.0", .failed), ("v2.0.0", .failed),
      ("403", .failed), ("offline", .failed), ("invalid", .failed),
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
      if case .available = expected {
        XCTAssertFalse(updater.releaseButton.isHidden)
        menu.performActionForItem(at: index)
        XCTAssertEqual(calls, 1)
        updater.releaseButton.performClick(nil)
        XCTAssertEqual(opened.map(\.absoluteString), ["https://github.com/ihororlovskyi/chytanka/releases/tag/\(tag)"])
      } else {
        XCTAssertTrue(updater.releaseButton.isHidden)
      }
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
    XCTAssertEqual(updater.item.title, "Update to v0.0.9…")
    updater.releaseButton.performClick(nil)
    XCTAssertTrue(speaker.isSpeaking && !speaker.isPaused)
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "Pause"))
    updater.retry.performClick(nil)
    try await settle(updater)
    updater.releaseButton.performClick(nil)
    XCTAssertEqual(opened, 2)
    XCTAssertTrue(speaker.isSpeaking && speaker.isPaused)
    updater.retry.performClick(nil)
    try await settle(updater)
    XCTAssertEqual(updater.item.title, "Check for Updates…")
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "Resume"))
    XCTAssertTrue(speaker.isSpeaking && !speaker.isPaused)
    XCTAssertEqual(queued, 1)
    XCTAssertEqual(continued, 1)
    speaker.stop()
  }
}
