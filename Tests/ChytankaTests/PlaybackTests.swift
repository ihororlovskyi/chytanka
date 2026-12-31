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
  func testFinishedIconReturnsToIdleEvenWithLegacyPreference() async throws {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var pending: (AVSpeechSynthesizer, AVSpeechUtterance)?
    let speaker = Speaker(enqueue: { pending = ($0, $1) })
    defaults.set(true, forKey: "showCompletionCheckmark")
    let app = AppDelegate(speaker: speaker, settingsDefaults: defaults)
    let button = NSButton()
    app.bindReadingButton(button)
    let idle = try XCTUnwrap(app.iconView.image)
    speaker.speak("Тест.", voiceIdentifier: nil, speed: .normal)
    let playing = try XCTUnwrap(app.iconView.image)
    XCTAssertFalse(playing === idle)
    let next = try XCTUnwrap(pending)
    speaker.speechSynthesizer(next.0, didFinish: next.1)
    let deadline = ContinuousClock.now + .seconds(2)
    while !speaker.completed && ContinuousClock.now < deadline { await Task.yield() }
    XCTAssertTrue(speaker.completed)
    XCTAssertTrue(app.iconView.image === idle)
    XCTAssertEqual(button.accessibilityLabel(), "Chytanka")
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
      let speaker = Speaker(audio: { _, _, _ in
        OpenAIReader.wave(Data(repeating: 0, count: 2400))
      }, startPlayer: { player in
        pending = player
        ready.fulfill()
        return true // Never call play() in tests.
      })
      speaker.read(AsyncThrowingStream { $0.yield("Тест."); $0.finish() },
                   voice: .cloud(.openAI(.marin)), speed: .normal) { error in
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

extension PlaybackTests {
  /// Stands for the wait after the last word that was reported.
  @MainActor
  private final class Quiet {
    private(set) var asked: [Duration] = []
    private var passed = 0
    func wait(_ limit: Duration) async throws {
      asked.append(limit)
      let number = asked.count
      while passed < number { try await Task.sleep(for: .milliseconds(2)) }
    }
    func pass() { passed = asked.count }
  }

  @MainActor
  private func wait(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
    let limit = ContinuousClock.now + .seconds(3)
    while !condition() && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(2)) }
    XCTAssertTrue(condition(), file: file, line: line)
  }

  @MainActor
  func testSpeechThatNeverReportsItsEndCompletes() async throws {
    var pending: [(AVSpeechSynthesizer, AVSpeechUtterance)] = []
    let quiet = Quiet()
    let speaker = Speaker(enqueue: { pending.append(($0, $1)) }, speechIsSounding: { _ in true },
                          quietLimit: { try await quiet.wait($0) })
    speaker.speak("Раз два.", voiceIdentifier: nil, speed: .normal)
    let (synthesizer, lost) = try XCTUnwrap(pending.last)
    speaker.speechSynthesizer(synthesizer, didStart: lost)
    try await wait { quiet.asked.count == 1 }
    speaker.speechSynthesizer(synthesizer, willSpeakRangeOfSpeechString: NSRange(location: 4, length: 4), utterance: lost)
    try await wait { quiet.asked.count == 2 }
    XCTAssertTrue(speaker.isSpeaking)
    quiet.pass()
    try await wait { !speaker.isSpeaking }
    XCTAssertTrue(speaker.completed)

    // The report that comes too late does not touch the next reading.
    speaker.speak("Три.", voiceIdentifier: nil, speed: .normal)
    speaker.speechSynthesizer(synthesizer, didFinish: lost)
    speaker.speechSynthesizer(synthesizer, didCancel: lost)
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertTrue(speaker.isSpeaking)
    speaker.stop()
  }

  @MainActor
  func testWordsReportedOutOfOrderStillComplete() async throws {
    var pending: (AVSpeechSynthesizer, AVSpeechUtterance)?
    let quiet = Quiet()
    let speaker = Speaker(enqueue: { pending = ($0, $1) }, quietLimit: { try await quiet.wait($0) })
    speaker.speak("Раз два.", voiceIdentifier: nil, speed: .normal)
    let next = try XCTUnwrap(pending)
    speaker.speechSynthesizer(next.0, willSpeakRangeOfSpeechString: NSRange(location: 4, length: 4), utterance: next.1)
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertTrue(quiet.asked.isEmpty)
    speaker.speechSynthesizer(next.0, didStart: next.1)
    try await wait { quiet.asked.count == 1 }
    speaker.speechSynthesizer(next.0, willSpeakRangeOfSpeechString: NSRange(location: 0, length: 3), utterance: next.1)
    try await wait { quiet.asked.count == 2 }
    quiet.pass()
    try await wait { !speaker.isSpeaking }
    XCTAssertTrue(speaker.completed)
  }

  @MainActor
  func testSpeechThatStopsInTheMiddleIsNotComplete() async throws {
    var pending: (AVSpeechSynthesizer, AVSpeechUtterance)?
    let quiet = Quiet()
    let speaker = Speaker(enqueue: { pending = ($0, $1) }, quietLimit: { try await quiet.wait($0) })
    speaker.speak("Раз два.", voiceIdentifier: nil, speed: .normal)
    let next = try XCTUnwrap(pending)
    speaker.speechSynthesizer(next.0, didStart: next.1)
    try await wait { quiet.asked.count == 1 }
    quiet.pass()
    try await wait { !speaker.isSpeaking }
    XCTAssertFalse(speaker.completed)
  }

  /// A word that is still sounding, a pause and a new word all keep the reading.
  @MainActor
  func testTheWaitNeverCutsLiveSpeech() async throws {
    var pending: (AVSpeechSynthesizer, AVSpeechUtterance)?
    let quiet = Quiet()
    let speaker = Speaker(pauseSpeech: { _ in true }, resumeSpeech: { _ in true }, enqueue: { pending = ($0, $1) },
                          quietLimit: { try await quiet.wait($0) })
    let digits = String(repeating: "7", count: 60)
    speaker.speak("Код " + digits, voiceIdentifier: nil, speed: .slower)
    let next = try XCTUnwrap(pending)
    speaker.speechSynthesizer(next.0, didStart: next.1)
    try await wait { quiet.asked.count == 1 }
    speaker.speechSynthesizer(next.0, willSpeakRangeOfSpeechString: NSRange(location: 4, length: 60), utterance: next.1)
    try await wait { quiet.asked.count == 2 }
    // Lesya needs 24 s for these digits at half speed.
    XCTAssertGreaterThan(try XCTUnwrap(quiet.asked.last), .seconds(75))

    speaker.pause()
    quiet.pass()
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertTrue(speaker.isSpeaking && speaker.isPaused)
    XCTAssertEqual(quiet.asked.count, 2)
    speaker.resume()
    try await wait { quiet.asked.count == 3 }
    XCTAssertTrue(speaker.isSpeaking)
    speaker.speechSynthesizer(next.0, didFinish: next.1)
    try await wait { !speaker.isSpeaking }
    XCTAssertTrue(speaker.completed)
    quiet.pass()
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertTrue(speaker.completed)
  }

  @MainActor
  func testTheNextSentenceStartsOnceAfterALostEnd() async throws {
    var pending: [(AVSpeechSynthesizer, AVSpeechUtterance)] = []
    let quiet = Quiet()
    let speaker = Speaker(enqueue: { pending.append(($0, $1)) }, quietLimit: { try await quiet.wait($0) })
    speaker.read(AsyncThrowingStream { $0.yield("Раз."); $0.yield("Два."); $0.finish() },
                 voice: .local(identifier: nil), speed: .normal) { _ in XCTFail() }
    try await wait { pending.count == 1 }
    let first = pending[0]
    speaker.speechSynthesizer(first.0, didStart: first.1)
    speaker.speechSynthesizer(first.0, willSpeakRangeOfSpeechString: NSRange(location: 0, length: 4), utterance: first.1)
    try await wait { quiet.asked.count == 2 }
    quiet.pass()
    try await wait { pending.count == 2 }
    speaker.speechSynthesizer(first.0, didCancel: first.1)
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(pending.map { $0.1.speechString }, ["Раз.", "Два."])
    XCTAssertTrue(speaker.isSpeaking)
    speaker.speechSynthesizer(pending[1].0, didFinish: pending[1].1)
    try await wait { !speaker.isSpeaking }
    XCTAssertTrue(speaker.completed)
  }
}
