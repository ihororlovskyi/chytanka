import AppKit
import ChytankaCore
import XCTest
@testable import chytanka

final class AboutPanelTests: XCTestCase {
  @MainActor
  func testAboutOpensByActionAndKeepsMetadata() async throws {
    _ = NSApplication.shared
    let delegate = AppDelegate()
    let item = try XCTUnwrap(delegate.statusMenu.item(withTitle: "About Chytanka"))
    XCTAssertNil(item.submenu)
    XCTAssertTrue(item.target === delegate)
    XCTAssertTrue(delegate.responds(to: try XCTUnwrap(item.action)))
    let repository = try XCTUnwrap(URL(string: "https://github.com/ihororlovskyi/chytanka"))
    let license = URL(fileURLWithPath: "/tmp/cmudict-LICENSE.txt")
    for (language, date) in [("en", "21 Dec 2026"), ("uk", "21 груд. 2026")] {
      let word = language == "uk" ? "Вимова" : "Pronunciations"
      let credit = language == "uk" ? "Вимова для Лесі" : "Lesya Pronunciations"
      let options = AboutPanel.options(
        name: "Chytanka", info: ["CFBundleShortVersionString": "0.0.8", AboutInfo.buildDateKey: "2026-12-21"],
        locale: Locale(identifier: language), repository: repository, credit: credit, creditLink: word, license: license)
      XCTAssertEqual(options[.applicationVersion] as? String, "v0.0.8\n" + date)
      XCTAssertEqual(options[.version] as? String, "")
      let credits = try XCTUnwrap(options[.credits] as? NSAttributedString)
      XCTAssertEqual(credits.string, credit + "\nGitHub")
      let expected = (credits.string as NSString).range(of: word)
      let index = (credits.string as NSString).range(of: "GitHub").location
      XCTAssertEqual(credits.attribute(.link, at: index, effectiveRange: nil) as? URL, repository)
      var range = NSRange()
      XCTAssertEqual(credits.attribute(.link, at: expected.location, effectiveRange: &range) as? URL, license)
      XCTAssertEqual(range, expected)
      for i in 0..<index where !NSLocationInRange(i, expected) {
        XCTAssertNil(credits.attribute(.link, at: i, effectiveRange: nil))
      }
    }
  }
}
