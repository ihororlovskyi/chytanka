import Foundation
import XCTest
@testable import ChytankaCore

final class AboutInfoTests: XCTestCase {
  private let en = Locale(identifier: "en_US")
  private let uk = Locale(identifier: "uk_UA")

  func testBuildAndConfirmedDistributionHaveDistinctLabels() throws {
    var info = [AboutInfo.buildDateKey: "2024-02-29"]
    XCTAssertEqual(AboutInfo.dateLine(info: info, locale: en), "Built February 29, 2024")
    XCTAssertTrue(try XCTUnwrap(AboutInfo.dateLine(info: info, locale: uk)).hasPrefix("Зібрано 29 лютого 2024"))
    info[AboutInfo.distributionDateKey] = "2024-03-01"
    XCTAssertEqual(AboutInfo.dateLine(info: info, locale: en), "Released March 1, 2024")
    XCTAssertTrue(try XCTUnwrap(AboutInfo.dateLine(info: info, locale: uk)).hasPrefix("Випущено 1 березня 2024"))
  }

  func testInvalidReleaseFallsBackOnlyToValidBuildMetadata() {
    XCTAssertNil(AboutInfo.dateLine(info: [:], locale: en))
    for bad in ["", "2025-02-29", "2024-3-01", "2024-01-01 extra", 123] as [Any] {
      var info: [String: Any] = [AboutInfo.distributionDateKey: bad, AboutInfo.buildDateKey: bad]
      XCTAssertNil(AboutInfo.dateLine(info: info, locale: en))
      info[AboutInfo.buildDateKey] = "2024-03-01"
      XCTAssertEqual(AboutInfo.dateLine(info: info, locale: en), "Built March 1, 2024")
    }
  }
}
