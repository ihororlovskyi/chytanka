import ChytankaCore
import Foundation
import XCTest

final class ReadingSpeedTests: XCTestCase {
  func testPresetsPreserveDefaultRateAndOfferSlowerAndFaster() {
    XCTAssertEqual(ReadingSpeed.allCases.map(\.multiplier), [0.75, 1, 1.25])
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

    ReadingSpeed.slow.save(in: defaults)
    ReadingSpeed.migrate(in: defaults, preferMarin: false)
    XCTAssertEqual(ReadingSpeed.current(in: defaults), .slow)
  }

  func testSpeedsOfOlderVersionsBecomeTheNearestOneAndStaySaved() throws {
    let name = "chytanka.speed.tests.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    for (old, speed) in [(75, .slow), (85, .slow), (100, .normal), (115, .fast), (130, .fast), (7, .normal)] as [(Int, ReadingSpeed)] {
      defaults.set(old, forKey: "chytanka.speed")
      ReadingSpeed.migrate(in: defaults, preferMarin: false)
      XCTAssertEqual(ReadingSpeed.current(in: defaults), speed, "\(old)")
      XCTAssertEqual(defaults.integer(forKey: "chytanka.speed"), old)
    }
  }
}
