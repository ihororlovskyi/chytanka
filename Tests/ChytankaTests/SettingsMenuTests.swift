import AppKit
import ChytankaCore
import XCTest
@testable import chytanka

final class SettingsMenuTests: XCTestCase {
  @MainActor
  func testSettingsCloseShortcutInBothLayouts() throws {
    _ = NSApplication.shared
    let window = SettingsWindow(includeLogin: false)
    let panel = Updater().panel
    for key in ["w", "ц", "W", "Ц"] {
      let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: key == key.uppercased() ? [.command, .capsLock] : .command,
        timestamp: 0, windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key,
        isARepeat: false, keyCode: 13))
      XCTAssertTrue(window.performKeyEquivalent(with: event))
      XCTAssertTrue(panel.performKeyEquivalent(with: event))
    }
  }

  @MainActor
  func testSettingsInStatusMenu() async throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    ReadingSpeed.fast.save(in: defaults)
    let translation = TranslationPreference(in: defaults)
    translation.isEnabled = true
    let delegate = AppDelegate(settingsDefaults: defaults)
    let main = delegate.statusMenu
    let item = try XCTUnwrap(main.item(withTitle: "Settings…"))
    XCTAssertNil(item.submenu)
    XCTAssertTrue(item.target === delegate)
    XCTAssertNotNil(item.action)
    XCTAssertEqual(main.items.filter { !$0.isHidden && !$0.isSeparatorItem }.map(\.title), [
      "Read Selection", "Stop", "Voice", "Agent Summaries", "About Chytanka", "Settings…", "Check for Updates…", "Quit Chytanka",
    ])
    let about = try XCTUnwrap(main.item(withTitle: "About Chytanka"))
    let index = main.index(of: about)
    XCTAssertNil(about.submenu)
    XCTAssertTrue(about.target === delegate)
    XCTAssertTrue(main.item(at: index + 1)?.isSeparatorItem == true)
    XCTAssertTrue(main.item(at: index + 2) === item)
    XCTAssertEqual(main.item(at: index + 3)?.title, "Check for Updates…")
    XCTAssertTrue(main.item(at: index + 4)?.isSeparatorItem == true)
    XCTAssertEqual(item.keyEquivalent, ",")
    XCTAssertEqual(main.item(withTitle: "Quit Chytanka")?.keyEquivalent, "q")

    let window = delegate.settingsWindow
    XCTAssertTrue(window === delegate.settingsWindow)
    XCTAssertFalse(window.isReleasedWhenClosed)
    XCTAssertTrue(window.canBecomeKey)
    XCTAssertEqual(window.speed.itemArray.map(\.tag), ReadingSpeed.allCases.map(\.rawValue))
    XCTAssertEqual(window.speed.selectedTag(), ReadingSpeed.fast.rawValue)
    XCTAssertEqual(window.translation.state, .on)
    for control in [window.speed, window.translation, window.login] {
      XCTAssertTrue(control.window === window)
      XCTAssertTrue(control.target === delegate)
      XCTAssertNotNil(control.action)
    }
    for speed in ReadingSpeed.allCases {
      window.speed.selectItem(withTag: speed.rawValue)
      XCTAssertTrue(window.speed.sendAction(window.speed.action, to: window.speed.target))
      XCTAssertEqual(ReadingSpeed.current(in: defaults), speed)
    }
    window.translation.performClick(nil)
    XCTAssertFalse(translation.isEnabled)
    let reopened = AppDelegate(settingsDefaults: defaults)
    XCTAssertEqual(reopened.settingsWindow.translation.state, .off)
    XCTAssertEqual(reopened.settingsWindow.speed.selectedTag(), ReadingSpeed.faster.rawValue)
  }
}
