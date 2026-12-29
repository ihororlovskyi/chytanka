import AppKit
import ChytankaCore
import XCTest
@testable import chytanka

final class VoiceMenuTests: XCTestCase {
  @MainActor
  func testAllRealtimeVoicesInSharedAndAgentPopups() async throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let delegate = AppDelegate(settingsDefaults: defaults)
    delegate.holos = HolosWorker(paths: HolosPaths(runtime: "/none", model: "/none", script: "/none"))
    let window = delegate.settingsWindow
    let popups = [window.voice] + SummaryAgent.allCases.compactMap { window.agents[$0]?.voice }
    XCTAssertEqual(popups.count, 4)
    for (index, popup) in popups.enumerated() {
      let choices = popup.itemArray.filter { $0.title.hasPrefix("OpenAI · ") }
      XCTAssertEqual(choices.map(\.title), ["Marin", "Cedar", "Coral", "Sage", "Ash"].map { "OpenAI · \($0) (AI)" })
      XCTAssertTrue(choices.allSatisfy { $0.target === delegate && $0.action != nil })
      XCTAssertEqual(popup.item(withTitle: "Use Default Voice") != nil, index != 0)
      XCTAssertEqual(popup.item(withTitle: "Set or Remove OpenAI API Key…") != nil, index == 0)
      XCTAssertEqual(popup.item(withTitle: "Set or Remove Gemini API Key…") != nil, index == 0)
      XCTAssertEqual(popup.itemTitles.filter { $0.hasPrefix("Gemini") }, ["Gemini · Fola (AI)", "Gemini · Koda (AI)"])
    }
    XCTAssertEqual(popups[1].titleOfSelectedItem, "Use Default Voice")
    // A voice that is no longer installed is named as missing and not replaced.
    VoicePreference(in: defaults).select("missing.voice", for: .pi) { _ in false }
    delegate.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
    XCTAssertEqual(popups[3].titleOfSelectedItem, "Selected voice unavailable")
    XCTAssertEqual(popups[2].titleOfSelectedItem, "Use Default Voice")
    XCTAssertFalse(popups.contains { $0.itemTitles.contains { $0.contains("Speaker_") || $0.contains("Holos") } })
  }

  @MainActor
  func testVoicesSubmenuChoosesTheDefaultVoice() async throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let delegate = AppDelegate(settingsDefaults: defaults)
    let menu = try XCTUnwrap(delegate.statusMenu.item(withTitle: "Voices")?.submenu)
    func open() -> [NSMenuItem] {
      menu.delegate?.menuNeedsUpdate?(menu)
      return menu.items
    }
    let own = VoicePreference(in: defaults)
    own.select(OpenAIVoice.sage.identifier, for: .codex) { _ in true }
    own.select(OpenAIVoice.ash.identifier, for: nil) { _ in true }
    XCTAssertEqual(open().filter { $0.state == .on }.map(\.title), ["OpenAI · Ash (AI)"])
    // The same voices as in Settings, without the key setup and the agent choices.
    let shared = delegate.settingsWindow.voice.itemTitles
    XCTAssertEqual(menu.items.map(\.title), Array(shared.dropLast(3)))
    XCTAssertEqual(shared.last, "Set or Remove Gemini API Key…")
    // A local voice needs no confirmation.
    let local = try XCTUnwrap(Speaker.ukrainianVoices().first)
    menu.performActionForItem(at: menu.indexOfItem(withTitle: Speaker.title(of: local)))
    XCTAssertEqual(VoicePreference(in: defaults).identifier, local.identifier)
    XCTAssertEqual(open().filter { $0.state == .on }.map(\.title), [Speaker.title(of: local)])
    XCTAssertEqual(delegate.settingsWindow.voice.titleOfSelectedItem, Speaker.title(of: local))
    XCTAssertEqual(VoicePreference(in: defaults).overrideIdentifier(for: .codex), OpenAIVoice.sage.identifier)
  }
}
