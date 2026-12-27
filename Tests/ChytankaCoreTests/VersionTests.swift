import XCTest
@testable import ChytankaCore

final class VersionTests: XCTestCase {
  func testShortVersionUsesOnlyTheMarketingVersion() {
    let info = ["CFBundleShortVersionString": " 2.10.3 ", "CFBundleVersion": "813"]
    XCTAssertEqual(Version.short(in: info), "2.10.3")
    XCTAssertNil(Version.short(in: ["CFBundleVersion": "813"]))
    XCTAssertNil(Version.short(in: ["CFBundleShortVersionString": "  \n"]))
    XCTAssertNil(Version.short(in: ["CFBundleShortVersionString": 813]))
    XCTAssertNil(Version.short(in: nil))
  }

  func testAboutUsesOneLowercasePrefix() {
    for value in ["0.0.12", " v0.0.12 ", "V0.0.12", "vv0.0.12"] {
      XCTAssertEqual(Version.about(in: ["CFBundleShortVersionString": value]), "v0.0.12")
    }
    XCTAssertNil(Version.about(in: ["CFBundleShortVersionString": "v"]))
    XCTAssertNil(Version.about(in: ["CFBundleVersion": "813"]))
  }

  func testReleaseTagComparedWithNumericBundle() {
    XCTAssertTrue(Version.isNewer("v0.0.7", than: "0.0.6"))
    XCTAssertTrue(Version.isNewer("v0.0.10", than: "0.0.9"))
    XCTAssertFalse(Version.isNewer("v0.0.7", than: "0.0.7"))
    XCTAssertFalse(Version.isNewer("0.0.6", than: "v0.0.7"))
    XCTAssertTrue(Version.isNewer("v1.0.0", than: "0.0.7"))
  }

  func testReleaseCandidateIsOlderThanItsRelease() {
    XCTAssertTrue(Version.isNewer("v0.0.11", than: "0.0.11-rc1"))
    XCTAssertFalse(Version.isNewer("0.0.11-rc1", than: "0.0.11"))
    XCTAssertTrue(Version.isNewer("0.0.11-rc2", than: "0.0.11-rc1"))
    XCTAssertTrue(Version.isNewer("0.0.11-rc1", than: "0.0.10"))
    XCTAssertFalse(Version.isNewer("0.0.11-rc1", than: "0.0.11-rc1"))
  }

  func testComparesComponentsNumerically() {
    XCTAssertTrue(Version.isNewer("0.0.10", than: "0.0.9"))
    XCTAssertTrue(Version.isNewer("0.1", than: "0.0.9"))
    XCTAssertFalse(Version.isNewer("0.0.4", than: "0.0.4"))
    XCTAssertFalse(Version.isNewer("0.0.3", than: "0.0.4"))
  }
}
