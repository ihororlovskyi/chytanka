import ChytankaCore
import Foundation
import XCTest

final class VoicePoolTests: XCTestCase {
  private let suite = UUID().uuidString
  private var pool: VoicePool { VoicePool(in: UserDefaults(suiteName: suite)!) }
  private let cloud = OpenAIVoice.ash.identifier

  override func tearDown() {
    UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite)
    super.tearDown()
  }

  func testUntouchedPoolHoldsLocalVoicesOnly() {
    XCTAssertEqual(pool.voices(among: ["a", "b", cloud], local: ["a", "b"]), ["a", "b"])
    XCTAssertEqual(pool.voices(among: ["a", "b", "new", cloud], local: ["a", "b", "new"]), ["a", "b", "new"])
  }

  func testChoiceIsKeptAndUnknownVoicesAreNotOffered() {
    pool.set("a", included: false, local: ["a", "b"])
    pool.set(cloud, included: true, local: ["a", "b"])
    XCTAssertEqual(pool.voices(among: ["a", "b", cloud], local: ["a", "b"]), ["b", cloud])
    XCTAssertEqual(pool.voices(among: ["a", "new"], local: ["a", "new"]), [], "only chosen voices after a change")
    pool.set("b", included: false, local: ["a", "b"])
    pool.set(cloud, included: false, local: ["a", "b"])
    XCTAssertEqual(pool.voices(among: ["a", "b", cloud], local: ["a", "b"]), [], "an emptied pool stays empty")
  }

  func testRemovingTheKeyTakesItsVoicesOut() {
    pool.remove { $0 == self.cloud }
    XCTAssertEqual(pool.voices(among: ["a"], local: ["a"]), ["a"], "an untouched pool stays untouched")
    pool.set(cloud, included: true, local: ["a"])
    pool.remove { $0 == self.cloud }
    XCTAssertEqual(pool.voices(among: ["a", cloud], local: ["a"]), ["a"])
  }
}
