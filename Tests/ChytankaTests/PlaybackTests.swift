import AVFoundation
import ChytankaCore
import XCTest
@testable import chytanka

final class PlaybackTests: XCTestCase {
  @MainActor
  func testOnlyCurrentSuccessfulPassageCanComplete() async throws {
    var pending: [(AVSpeechSynthesizer, AVSpeechUtterance)] = []
    let speaker = Speaker { pending.append(($0, $1)) }
    func start() throws -> (AVSpeechSynthesizer, AVSpeechUtterance) {
      speaker.speak("Тест.", voiceIdentifier: nil, speed: .normal)
      XCTAssertFalse(speaker.completed)
      return try XCTUnwrap(pending.last)
    }

    func awaitFinish(_ action: () -> Void) async {
      let finished = expectation(description: "playback delegate returned")
      speaker.onActivityChange = { [weak speaker] in
        if speaker?.isSpeaking == false { finished.fulfill() }
      }
      action()
      await fulfillment(of: [finished], timeout: 2)
      speaker.onActivityChange = nil
      XCTAssertFalse(speaker.isSpeaking)
    }

    let old = try start()
    speaker.stop()
    let current = try start()
    speaker.speechSynthesizer(old.0, didFinish: old.1)
    await awaitFinish {
      speaker.speechSynthesizer(current.0, didCancel: current.1)
    }
    XCTAssertFalse(speaker.completed)

    let last = try start()
    await awaitFinish {
      speaker.speechSynthesizer(last.0, didFinish: last.1)
    }
    XCTAssertTrue(speaker.completed)
    _ = try start()
    speaker.stop()
    XCTAssertFalse(speaker.completed)
  }
}
