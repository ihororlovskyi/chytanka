import AppKit
import ChytankaCore
import XCTest
@testable import chytanka

extension NSMenu {
  /// The rows without a submenu, at any depth.
  var leaves: [NSMenuItem] { items.flatMap { $0.submenu?.leaves ?? [$0] } }

  @MainActor
  func choose(_ title: String) throws {
    let item = try XCTUnwrap(leaves.first { $0.title == title }), menu = try XCTUnwrap(item.menu)
    menu.performActionForItem(at: menu.index(of: item))
  }
}

extension AppDelegate {
  /// The Voices submenu as it opens now.
  var openVoices: NSMenu {
    let menu = statusMenu.item(withTitle: "Voices")!.submenu!
    menu.delegate?.menuNeedsUpdate?(menu)
    return menu
  }
}

final class VoiceMenuTests: XCTestCase {
  @MainActor
  func testAllCloudVoicesInTheMenuAndAgentPopups() async throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let delegate = AppDelegate(settingsDefaults: defaults)
    delegate.holos = HolosWorker(paths: HolosPaths(runtime: "/none", model: "/none", script: "/none"))
    let window = delegate.settingsWindow
    let popups = SummaryAgent.allCases.compactMap { window.agents[$0]?.voice }
    XCTAssertEqual(popups.count, 3)
    for (index, popup) in ([delegate.openVoices] + popups.compactMap(\.menu)).enumerated() {
      let choices = try XCTUnwrap(popup.item(withTitle: "OpenAI (AI)")?.submenu).items
      XCTAssertEqual(choices.map(\.title), ["Marin", "Cedar", "Coral", "Sage", "Ash"])
      XCTAssertTrue(choices.allSatisfy { $0.target === delegate && $0.action != nil })
      XCTAssertEqual(popup.item(withTitle: "Use Default Voice") != nil, index != 0)
      XCTAssertEqual(popup.items.map(\.title).filter { $0.hasPrefix("Gemini") }, ["Gemini (AI)"])
      let categories = try XCTUnwrap(popup.item(withTitle: "Gemini (AI)")?.submenu).items
      XCTAssertEqual(categories.map(\.title), GeminiVoice.categories.map(\.name))
      let voices = categories.flatMap { $0.submenu?.items ?? [] }
      XCTAssertEqual(voices.map(\.title), GeminiVoice.allCases.map(\.name))
      XCTAssertTrue(voices.allSatisfy { $0.target === delegate && $0.action != nil })
    }
    XCTAssertEqual(popups[0].titleOfSelectedItem, "Use Default Voice")
    // The chosen Gemini voice is also in the list itself, so that the closed button names it.
    VoicePreference(in: defaults).select(GeminiVoice.koda.identifier, for: .claude) { _ in true }
    delegate.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
    let claude = try XCTUnwrap(window.agents[.claude]?.voice)
    XCTAssertEqual(claude.titleOfSelectedItem, "Gemini · Koda (AI)")
    let submenus = try XCTUnwrap(claude.item(withTitle: "Gemini (AI)")?.submenu).items.compactMap(\.submenu)
    XCTAssertEqual(submenus.flatMap(\.items).filter { $0.state == .on }.map(\.title), ["Koda"])
    // With another voice it is only in its submenu again.
    let local = try XCTUnwrap(Speaker.ukrainianVoices().first)
    try XCTUnwrap(claude.menu).choose(Speaker.title(of: local))
    XCTAssertEqual(claude.titleOfSelectedItem, Speaker.title(of: local))
    XCTAssertEqual(claude.itemTitles.filter { $0.hasPrefix("Gemini") }, ["Gemini (AI)"])
    // A voice that is no longer installed is named as missing and not replaced.
    VoicePreference(in: defaults).select("missing.voice", for: .pi) { _ in false }
    delegate.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
    XCTAssertEqual(popups[2].titleOfSelectedItem, "Selected voice unavailable")
    XCTAssertEqual(popups[1].titleOfSelectedItem, "Use Default Voice")
    XCTAssertFalse(popups.contains { $0.menu?.leaves.contains { $0.title.contains("Speaker_") } == true || $0.itemTitles.contains { $0.contains("Holos") } })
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
    func checked() -> [String] { menu.leaves.filter { $0.state == .on }.map(\.title) }
    // The check marks lead to the chosen voice.
    XCTAssertEqual(open().filter { $0.state == .on }.map(\.title), ["OpenAI (AI)"])
    XCTAssertEqual(checked(), ["Ash"])
    XCTAssertTrue(menu.items.allSatisfy { $0.submenu != nil }, "only providers at the first level")
    XCTAssertEqual(menu.items.first?.title, "Apple (TTS)")
    XCTAssertEqual(menu.items.first?.submenu?.items.map(\.title), Speaker.ukrainianVoices().map(Speaker.title))
    // The same providers as in the lists of the agents, without the choices of an agent.
    let agentTitles = try XCTUnwrap(delegate.settingsWindow.agents[.claude]?.voice).itemTitles
    XCTAssertEqual(Array(agentTitles.suffix(menu.items.count)), menu.items.map(\.title))
    XCTAssertEqual(delegate.defaultVoice, OpenAIVoice.ash.identifier)
    // A local voice needs no confirmation.
    let local = try XCTUnwrap(Speaker.ukrainianVoices().first)
    try menu.choose(Speaker.title(of: local))
    XCTAssertEqual(VoicePreference(in: defaults).identifier, local.identifier)
    XCTAssertEqual(open().filter { $0.state == .on }.map(\.title), ["Apple (TTS)"])
    XCTAssertEqual(checked(), [Speaker.title(of: local)])
    XCTAssertEqual(delegate.settingsWindow.voicesPane.controls[local.identifier]?.star.state, .on, "the star follows the menu")
    // A voice in a category checks the category and the provider.
    own.select(GeminiVoice.koda.identifier, for: nil) { _ in true }
    let gemini = try XCTUnwrap(open().first { $0.state == .on })
    XCTAssertEqual(gemini.title, "Gemini (AI)")
    XCTAssertEqual(gemini.submenu?.items.filter { $0.state == .on }.count, 1)
    XCTAssertEqual(checked(), ["Koda"])
    XCTAssertEqual(VoicePreference(in: defaults).overrideIdentifier(for: .codex), OpenAIVoice.sage.identifier)
  }
}
