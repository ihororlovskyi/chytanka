import AppKit
import ChytankaCore
import XCTest
@testable import chytanka

final class AboutWindowTests: XCTestCase {
  @MainActor
  private func labels(_ view: NSView) -> [String] {
    if view.isHidden { return [] }
    if let field = view as? NSTextField { return [field.stringValue] }
    if let button = view as? NSButton { return [button.title] }
    return view.subviews.flatMap { labels($0) }
  }

  @MainActor
  func testAboutOpensByActionFromTheMenu() throws {
    _ = NSApplication.shared
    let delegate = AppDelegate()
    let item = try XCTUnwrap(delegate.statusMenu.item(withTitle: "About Chytanka"))
    XCTAssertNil(item.submenu)
    XCTAssertTrue(item.target === delegate)
    XCTAssertTrue(delegate.responds(to: try XCTUnwrap(item.action)))
  }

  @MainActor
  func testRowsLinksAndTheUpdateRow() throws {
    _ = NSApplication.shared
    var opened: [String] = []
    var checks = 0
    let window = AboutWindow(name: "Chytanka", info: [
      "CFBundleShortVersionString": "0.0.11", AboutInfo.prereleaseKey: "rc1",
      AboutInfo.commitKey: "a1b2c3d", AboutInfo.buildDateKey: "2026-12-24",
    ], icon: NSImage(size: NSSize(width: 96, height: 96)), open: { opened.append($0.absoluteString) })
    window.showUpdates = { checks += 1 }
    XCTAssertEqual(window.title, "About Chytanka")
    var rows = ["Chytanka", "Version 0.0.11-rc1 (a1b2c3d)", "Released 24 Dec 2026",
                "Release Notes", "·", "GitHub", "·", "Report an Issue", "MIT License", "© 2026 Ihor Orlovskyi"]
    XCTAssertEqual(labels(try XCTUnwrap(window.contentView)), rows)
    window.offer("v0.0.12")
    rows.insert("Update available v0.0.12", at: 3)
    XCTAssertEqual(labels(try XCTUnwrap(window.contentView)), rows)
    window.update.performClick(nil)
    XCTAssertEqual(checks, 1)
    for button in window.linkButtons { button.performClick(nil) }
    let repository = "https://github.com/ihororlovskyi/chytanka"
    XCTAssertEqual(opened, [repository + "/releases", repository, repository + "/issues/new"])
  }
}
