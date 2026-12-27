import AppKit
import ChytankaCore
import XCTest
@testable import chytanka

final class EnabledIconTests: XCTestCase {
  /// Off ends reading and the movement from both states, On goes back to idle and reads nothing.
  @MainActor
  func testSwitchingOffLeavesAStillGrayIconAndOnStaysIdle() async throws {
    _ = NSApplication.shared
    try XCTSkipIf(Speaker.ukrainianVoices().isEmpty, "Requires a Ukrainian system voice")
    for pauses in [false, true] {
      let suite = UUID().uuidString
      let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      var started = 0
      let speaker = Speaker(pauseSpeech: { _ in true }, resumeSpeech: { _ in true }, enqueue: { _, _ in started += 1 })
      let delegate = AppDelegate(speaker: speaker, feedback: Speaker(enqueue: { _, _ in }), settingsDefaults: defaults,
                                 summaryGap: {})
      let button = NSButton()
      delegate.bindReadingButton(button)
      delegate.summaries.isEnabled = true
      delegate.summaries[.claude] = true
      let menu = delegate.statusMenu, view = delegate.iconView
      func press(_ title: String) { menu.performActionForItem(at: menu.indexOfItem(withTitle: title)) }
      let idle = try XCTUnwrap(view.image)

      delegate.readSummary(.claude, "Перший.")
      delegate.readSummary(.claude, "Другий.")
      if pauses { press("Pause") }
      XCTAssertEqual(button.accessibilityLabel(), pauses ? "Paused" : "Chytanka is reading")
      XCTAssertFalse(view.image === idle)

      press("Enabled")
      XCTAssertFalse(speaker.isSpeaking || view.ring.isMoving)
      XCTAssertTrue(view.image === idle && view.ring.isHidden)
      XCTAssertEqual(view.alphaValue, 0.43, accuracy: 0.001)
      XCTAssertEqual(button.accessibilityLabel(), "Chytanka is off")

      press("Enabled")
      try await Task.sleep(for: .milliseconds(50))
      XCTAssertTrue(view.image === idle && view.ring.isHidden && !speaker.isSpeaking)
      XCTAssertEqual(view.alphaValue, 1)
      XCTAssertEqual(button.accessibilityLabel(), "Chytanka")
      XCTAssertEqual(started, 1, "nothing starts by itself")
    }
  }
}
