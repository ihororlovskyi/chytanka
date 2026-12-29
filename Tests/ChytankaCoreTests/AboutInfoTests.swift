import Foundation
import XCTest
@testable import ChytankaCore

final class AboutInfoTests: XCTestCase {
  func testReleaseCandidateLines() {
    let info = ["CFBundleShortVersionString": "0.0.11", AboutInfo.prereleaseKey: "rc1",
                AboutInfo.commitKey: "a1b2c3d", AboutInfo.buildDateKey: "2026-12-04"]
    XCTAssertEqual(AboutInfo.versionLine(info: info), "Version v0.0.11-rc1 (a1b2c3d)")
    XCTAssertEqual(AboutInfo.dateLine(info: info), "Released 04 Dec 2026")
    XCTAssertEqual(AboutInfo.dateLine(info: info, locale: Locale(identifier: "uk")), "Released 04 груд. 2026")
  }

  func testMissingOrMalformedKeysHideTheirPart() {
    XCTAssertNil(AboutInfo.versionLine(info: [:]))
    XCTAssertNil(AboutInfo.dateLine(info: [:]))
    var info: [String: Any] = ["CFBundleShortVersionString": "0.0.11"]
    XCTAssertEqual(AboutInfo.versionLine(info: info), "Version v0.0.11")
    for bad in ["", "rc", "rc0", "rc01", "beta", 1] as [Any] {
      info[AboutInfo.prereleaseKey] = bad
      info[AboutInfo.commitKey] = bad
      XCTAssertEqual(AboutInfo.versionLine(info: info), "Version v0.0.11")
    }
    for bad in ["", "2025-02-29", "2024-3-01", "2024-01-01 extra", 123] as [Any] {
      XCTAssertNil(AboutInfo.dateLine(info: [AboutInfo.buildDateKey: bad]))
    }
  }
}
