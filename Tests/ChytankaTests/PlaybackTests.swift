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

extension PlaybackTests {
  @MainActor
  func testCheckmarkRequiresEnabledIdleSuccess() async {
    for enabled in [false, true] {
      for busy in [false, true] {
        for completed in [false, true] {
          XCTAssertEqual(AppDelegate.showCompletion(busy: busy, completed: completed, enabled: enabled),
                         enabled && completed && !busy)
        }
      }
    }
  }

  @MainActor
  func testPipelineWaitsForLastUtteranceAndClearsOnFailure() async {
    var queued = expectation(description: "first sentence")
    var pending: (AVSpeechSynthesizer, AVSpeechUtterance)?
    let speaker = Speaker {
      pending = ($0, $1)
      queued.fulfill()
    }
    let finished = expectation(description: "both sentences finished")
    speaker.onActivityChange = { [weak speaker] in
      if speaker?.completed == true { finished.fulfill() }
    }
    let (stream, source) = AsyncThrowingStream<String, Error>.makeStream()
    source.yield("Раз.")
    source.yield("Два.")
    source.finish()
    speaker.read(stream, voice: .local(identifier: nil), speed: .normal) { _ in XCTFail() }
    for index in 1...2 {
      await fulfillment(of: [queued], timeout: 2)
      guard let next = pending else { return XCTFail("Missing utterance") }
      pending = nil
      if index == 1 { queued = expectation(description: "last sentence") }
      XCTAssertFalse(speaker.completed)
      speaker.speechSynthesizer(next.0, didFinish: next.1)
    }
    await fulfillment(of: [finished], timeout: 2)
    speaker.onActivityChange = nil
    XCTAssertTrue(speaker.completed)
    speaker.clearCompletion()
    XCTAssertFalse(speaker.completed)
    let failed = expectation(description: "playback failed")
    speaker.read(AsyncThrowingStream { $0.yield(" "); $0.finish() },
                 voice: .local(identifier: nil), speed: .normal) { error in
      XCTAssertTrue(error is Speaker.PlaybackFailure)
      failed.fulfill()
    }
    XCTAssertFalse(speaker.completed)
    await fulfillment(of: [failed], timeout: 2)
    XCTAssertFalse(speaker.completed)
  }
}
