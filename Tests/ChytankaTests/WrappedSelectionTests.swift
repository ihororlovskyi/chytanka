import AppKit
import ChytankaCore
import XCTest
@testable import chytanka

final class WrappedSelectionTests: XCTestCase {
  @MainActor
  func testSelectionIsReadWithoutTheWrapsOfTheTerminal() async throws {
    _ = NSApplication.shared
    try XCTSkipIf(Speaker.ukrainianVoices().isEmpty, "Requires a Ukrainian system voice")
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var spoken: [String] = []
    let speaker = Speaker(enqueue: { spoken.append($1.speechString) })
    let delegate = AppDelegate(speaker: speaker, settingsDefaults: defaults, canReadSelection: { true },
                               selectedText: { "Кожна сесія отримує свій випадковий локальний голос, без\n  платних." })
    delegate.bindReadingButton(nil)
    let menu = delegate.statusMenu
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "Read Selection"))
    let limit = ContinuousClock.now + .seconds(3)
    while spoken.isEmpty && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
    speaker.stop()
    XCTAssertEqual(spoken, ["Кожна сесія отримує свій випадковий локальний голос, без платних."])
  }
}
