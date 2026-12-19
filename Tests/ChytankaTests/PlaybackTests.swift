import AppKit
import AVFoundation
import ChytankaCore
import XCTest
@testable import chytanka

final class PlaybackTests: XCTestCase {
  @MainActor
  func testOnlyCurrentSuccessfulPassageCanComplete() async throws {
    var pending: [(AVSpeechSynthesizer, AVSpeechUtterance)] = []
    let speaker = Speaker(enqueue: { pending.append(($0, $1)) })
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
  func testMenuToggleClearsFinishedIconAndDoesNotReviveIt() async throws {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var pending: (AVSpeechSynthesizer, AVSpeechUtterance)?
    let speaker = Speaker(enqueue: { pending = ($0, $1) })
    let app = AppDelegate(speaker: speaker, checkDefaults: defaults)
    let button = NSButton()
    app.bindReadingButton(button)
    let idle = try XCTUnwrap(button.image)
    speaker.speak("Тест.", voiceIdentifier: nil, speed: .normal)
    let playing = try XCTUnwrap(button.image)
    XCTAssertFalse(playing === idle)
    let next = try XCTUnwrap(pending)
    speaker.speechSynthesizer(next.0, didFinish: next.1)
    let deadline = ContinuousClock.now + .seconds(2)
    while !speaker.completed && ContinuousClock.now < deadline { await Task.yield() }
    XCTAssertTrue(speaker.completed)
    let check = try XCTUnwrap(button.image)
    XCTAssertFalse(check === playing || check === idle)
    XCTAssertEqual(button.accessibilityLabel(), String(localized: "Reading finished"))
    let toggle = NSMenuItem()
    app.toggleCheck(toggle)
    XCTAssertEqual(toggle.state, .off)
    XCTAssertTrue(button.image === idle)
    app.toggleCheck(toggle)
    XCTAssertEqual(toggle.state, .on)
    XCTAssertTrue(button.image === idle)
    XCTAssertFalse(speaker.completed)
  }

  @MainActor
  func testPipelineWaitsForLastUtteranceAndClearsOnFailure() async {
    var queued = expectation(description: "first sentence")
    var pending: (AVSpeechSynthesizer, AVSpeechUtterance)?
    let speaker = Speaker(enqueue: {
      pending = ($0, $1)
      queued.fulfill()
    })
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
    queued = expectation(description: "utterance before failure")
    speaker.read(AsyncThrowingStream { $0.yield("Раз."); $0.yield(" "); $0.finish() },
                 voice: .local(identifier: nil), speed: .normal) { error in
      XCTAssertFalse(speaker.isSpeaking)
      XCTAssertTrue(error is Speaker.PlaybackFailure)
      failed.fulfill()
    }
    XCTAssertFalse(speaker.completed)
    await fulfillment(of: [queued], timeout: 2)
    guard let next = pending else { return XCTFail("Missing first utterance") }
    speaker.speechSynthesizer(next.0, didFinish: next.1)
    await fulfillment(of: [failed], timeout: 2)
    XCTAssertFalse(speaker.completed)
  }

  @MainActor
  func testUnsuccessfulAudioDelegateNeverCompletes() async throws {
    for decodeError in [false, true] {
      let ready = expectation(description: "silent player prepared")
      let failed = expectation(description: "playback failed")
      var pending: AVAudioPlayer?
      let speaker = Speaker(audio: { _, _ in
        OpenAIReader.wave(Data(repeating: 0, count: 2400))
      }, startPlayer: { player in
        pending = player
        ready.fulfill()
        return true // Never call play() in tests.
      })
      speaker.read(AsyncThrowingStream { $0.yield("Тест."); $0.finish() },
                   voice: .cloud(.marin), speed: .normal) { error in
        XCTAssertTrue(error is Speaker.PlaybackFailure)
        failed.fulfill()
      }
      await fulfillment(of: [ready], timeout: 2)
      let player = try XCTUnwrap(pending)
      XCTAssertFalse(player.isPlaying)
      XCTAssertFalse(speaker.completed)
      if decodeError {
        speaker.audioPlayerDecodeErrorDidOccur(player, error: nil)
      } else {
        speaker.audioPlayerDidFinishPlaying(player, successfully: false)
      }
      await fulfillment(of: [failed], timeout: 2)
      XCTAssertFalse(speaker.isSpeaking)
      XCTAssertFalse(speaker.completed)
    }
  }
}
