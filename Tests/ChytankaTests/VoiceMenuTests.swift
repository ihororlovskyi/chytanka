import AppKit
import ChytankaCore
import XCTest
@testable import chytanka

final class VoiceMenuTests: XCTestCase {
  @MainActor
  func testAllRealtimeVoicesInSharedAndAgentMenus() async throws {
    _ = NSApplication.shared
    let delegate = AppDelegate()
    let root = delegate.statusMenu
    delegate.menuNeedsUpdate(root)
    let summaries = try XCTUnwrap(root.item(withTitle: "Agent Summaries")?.submenu)
    let menus = [root.item(withTitle: "Voice")] + SummaryAgent.allCases.map {
      summaries.item(withTitle: $0.name + " · Voice")
    }
    XCTAssertEqual(menus.count, 4)
    XCTAssertNotNil(summaries.item(withTitle: "Read Pi Summaries"))
    XCTAssertNotNil(summaries.item(withTitle: "Pi · Manage Connection…")?.action)
    for (index, parent) in menus.enumerated() {
      let menu = try XCTUnwrap(parent?.submenu)
      let choices = menu.items.filter { $0.title.hasPrefix("OpenAI · ") }
      XCTAssertEqual(choices.map(\.title), ["Marin", "Cedar", "Coral", "Sage", "Ash"].map { "OpenAI · \($0) (AI)" })
      XCTAssertTrue(choices.allSatisfy { $0.target === delegate && $0.action != nil })
      XCTAssertEqual(menu.item(withTitle: "Use default voice") != nil, index != 0)
    }
  }
}
