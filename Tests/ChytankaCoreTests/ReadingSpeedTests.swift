import ChytankaCore
import Foundation
import XCTest

final class ReadingSpeedTests: XCTestCase {
  func testPresetsPreserveDefaultRateAndOfferSlowerAndFaster() {
    XCTAssertEqual(ReadingSpeed.allCases.map(\.multiplier), [0.75, 0.85, 1, 1.15, 1.3])
  }

  func testOneSharedSpeedDefaultsToNormalAndPersists() throws {
    let name = "chytanka.speed.tests.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    XCTAssertEqual(ReadingSpeed.current(in: defaults), .normal)
    ReadingSpeed.fast.save(in: defaults)
    XCTAssertEqual(ReadingSpeed.current(in: defaults), .fast)
  }

  func testMigrationPrefersTheSelectedVoiceAndKeepsSubsequentChanges() throws {
    let name = "chytanka.speed.tests.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set(85, forKey: "chytanka.speed.lesya")
    defaults.set(115, forKey: "chytanka.speed.marin")
    ReadingSpeed.migrate(in: defaults, preferMarin: true)
    XCTAssertEqual(ReadingSpeed.current(in: defaults), .fast)

    ReadingSpeed.slower.save(in: defaults)
    ReadingSpeed.migrate(in: defaults, preferMarin: false)
    XCTAssertEqual(ReadingSpeed.current(in: defaults), .slower)
  }
}
