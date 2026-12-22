import Foundation
import XCTest
@testable import ChytankaCore

final class AboutInfoTests: XCTestCase {
  private let en = Locale(identifier: "en_US")
  private let uk = Locale(identifier: "uk_UA")

  func testCompactBuildDate() {
    let info = [AboutInfo.buildDateKey: "2026-12-21"]
    XCTAssertEqual(AboutInfo.dateLine(info: info, locale: en), "21 Dec 2026")
    XCTAssertEqual(AboutInfo.dateLine(info: info, locale: uk), "21 груд. 2026")
  }

  func testBuildAndConfirmedDistributionHaveDistinctLabels() {
    var info = [AboutInfo.buildDateKey: "2024-02-29"]
    XCTAssertEqual(AboutInfo.dateLine(info: info, locale: en), "29 Feb 2024")
    XCTAssertEqual(AboutInfo.dateLine(info: info, locale: uk), "29 лют. 2024")
    info[AboutInfo.distributionDateKey] = "2024-03-01"
    XCTAssertEqual(AboutInfo.dateLine(info: info, locale: en), "Released 1 Mar 2024")
    XCTAssertEqual(AboutInfo.dateLine(info: info, locale: uk), "Випущено 1 бер. 2024")
  }

  func testInvalidReleaseFallsBackOnlyToValidBuildMetadata() {
    XCTAssertNil(AboutInfo.dateLine(info: [:], locale: en))
    for bad in ["", "2025-02-29", "2024-3-01", "2024-01-01 extra", 123] as [Any] {
      var info: [String: Any] = [AboutInfo.distributionDateKey: bad, AboutInfo.buildDateKey: bad]
      XCTAssertNil(AboutInfo.dateLine(info: info, locale: en))
      info[AboutInfo.buildDateKey] = "2024-03-01"
      XCTAssertEqual(AboutInfo.dateLine(info: info, locale: en), "1 Mar 2024")
    }
  }
}
