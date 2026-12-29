import ChytankaCore
import Foundation
import XCTest

final class SessionVoicesTests: XCTestCase {
  private let suite = UUID().uuidString
  private var voices: SessionVoices { SessionVoices(in: UserDefaults(suiteName: suite)!) }

  override func tearDown() {
    UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite)
    super.tearDown()
  }

  func testOffUntilTurnedOnAndKept() {
    XCTAssertFalse(voices.isEnabled)
    voices.isEnabled = true
    XCTAssertTrue(voices.isEnabled)
  }

  func testEachSessionKeepsItsOwnVoice() {
    let all = (1...20).map { "voice \($0)" }
    let first = (1...20).map { voices.voice(for: "session \($0)", among: all) }
    XCTAssertEqual(Set(first), Set(all), "no voice repeats while one is free")
    XCTAssertNotEqual(first, all, "chosen at random")
    // Read again from the saved settings, as after a restart.
    XCTAssertEqual((1...20).map { voices.voice(for: "session \($0)", among: all) }, first)
  }

  func testTakenVoicesRepeatFromTheLongestUnheard() {
    let all = ["a", "b"]
    let first = voices.voice(for: "1", among: all), second = voices.voice(for: "2", among: all)
    XCTAssertEqual(voices.voice(for: "1", among: all), first)
    XCTAssertEqual(voices.voice(for: "3", among: all), second)
    XCTAssertEqual(voices.voice(for: "4", among: all), first)
  }

  func testMissingVoiceIsReplacedAndNothingIsInvented() {
    XCTAssertNil(voices.voice(for: "1", among: []))
    XCTAssertEqual(voices.voice(for: "1", among: ["a"]), "a")
    XCTAssertEqual(voices.voice(for: "1", among: ["b"]), "b")
    XCTAssertEqual(voices.voice(for: "1", among: ["a", "b"]), "b")
  }

  func testEndedSessionFreesItsVoice() {
    let all = ["a", "b"]
    let first = voices.voice(for: "1", among: all)
    let second = voices.voice(for: "2", among: all)
    voices.end("1")
    voices.end("unknown")
    XCTAssertEqual(voices.voice(for: "3", among: all), first, "the only free voice")
    XCTAssertEqual(voices.voice(for: "2", among: all), second)
  }

  func testAVoiceThatIsNotReadyStaysWithItsSessionOnly() {
    XCTAssertEqual(voices.voice(for: "1", among: ["cloud"]), "cloud")
    XCTAssertEqual(voices.voice(for: "1", among: ["a"], keeps: ["a", "cloud"].contains), "cloud")
    XCTAssertEqual(voices.voice(for: "2", among: ["a"], keeps: ["a", "cloud"].contains), "a")
    XCTAssertEqual(voices.voice(for: "1", among: ["a"], keeps: ["a"].contains), "a", "taken out of the pool")
    XCTAssertNil(voices.voice(for: "3", among: [], keeps: ["cloud"].contains))
  }

  func testOldSessionsAreForgotten() {
    for session in 0..<150 { _ = voices.voice(for: "\(session)", among: ["a", "b"]) }
    XCTAssertEqual(UserDefaults(suiteName: suite)!.array(forKey: "chytanka.sessionVoices")?.count, 100)
  }
}
