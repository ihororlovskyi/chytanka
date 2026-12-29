import AppKit
import AVFoundation
import ChytankaCore
import XCTest
@testable import chytanka

final class PauseTests: XCTestCase {
  @MainActor
  private func press(_ title: String, in menu: NSMenu) throws {
    let item = try XCTUnwrap(menu.item(withTitle: title))
    XCTAssertFalse(item.isHidden)
    menu.performActionForItem(at: menu.index(of: item))
  }

  @MainActor
  private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !condition() {
      if ContinuousClock.now >= deadline { throw Speaker.PlaybackFailure() }
      try await Task.sleep(for: .milliseconds(5))
    }
  }

  @MainActor
  func testMenuPauseResumeAndStopLocal() async throws {
    _ = NSApplication.shared
    var queued = 0
    var pauses = 0
    var resumes = 0
    var feedback = 0
    let speaker = Speaker(pauseSpeech: { _ in pauses += 1; return true },
                          resumeSpeech: { _ in resumes += 1; return true },
                          enqueue: { _, _ in queued += 1 })
    let app = AppDelegate(speaker: speaker, feedback: Speaker(enqueue: { _, _ in feedback += 1 }))
    let button = NSButton()
    app.bindReadingButton(button)
    let menu = app.statusMenu
    speaker.speak("Раз два три.", voiceIdentifier: nil, speed: .normal)
    try press("Pause", in: menu)
    XCTAssertEqual(button.accessibilityLabel(), "Paused")
    XCTAssertTrue(speaker.isPaused && speaker.isSpeaking)
    try press("Resume", in: menu)
    XCTAssertFalse(speaker.isPaused)
    XCTAssertEqual(queued, 1)
    XCTAssertEqual(resumes, 1)
    try press("Pause", in: menu)
    try press("Stop", in: menu)
    XCTAssertEqual(pauses, 2)
    XCTAssertEqual(feedback, 1)
    XCTAssertFalse(speaker.isPaused || speaker.isSpeaking)
    XCTAssertEqual(button.accessibilityLabel(), "Chytanka")
    XCTAssertNil(menu.item(withTitle: "Resume"))
    speaker.resume()
    XCTAssertEqual(resumes, 1)
  }

  @MainActor
  func testDeclinedResumeKeepsUtteranceForRetry() async throws {
    var attempts = 0, queued = 0
    let speaker = Speaker(pauseSpeech: { _ in true },
                          resumeSpeech: { _ in attempts += 1; return attempts == 2 },
                          enqueue: { _, _ in queued += 1 })
    speaker.speak("Раз.", voiceIdentifier: nil, speed: .normal)
    speaker.pause()
    speaker.resume()
    XCTAssertTrue(speaker.isPaused && speaker.isSpeaking)
    speaker.resume()
    XCTAssertTrue(speaker.isSpeaking && !speaker.isPaused)
    XCTAssertEqual(queued, 1)
    speaker.stop()
  }

  @MainActor
  func testPauseBetweenTranslatedSentencesAndDiscardOnStop() async throws {
    var queue: [(AVSpeechSynthesizer, AVSpeechUtterance)] = []
    let speaker = Speaker(enqueue: { queue.append(($0, $1)) })
    let (stream, source) = AsyncThrowingStream<String, Error>.makeStream()
    speaker.read(stream, voice: .local(identifier: nil), speed: .normal) { _ in XCTFail() }
    source.yield("Раз.")
    try await waitUntil { queue.count == 1 }
    let finished = expectation(description: "first sentence finished")
    speaker.onActivityChange = { finished.fulfill() }
    speaker.speechSynthesizer(queue[0].0, didFinish: queue[0].1)
    await fulfillment(of: [finished], timeout: 3)
    speaker.onActivityChange = nil
    speaker.pause()
    source.yield("Два.")
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(queue.count, 1)
    speaker.resume()
    try await waitUntil { queue.count == 2 }
    XCTAssertEqual(queue.last?.1.speechString, "Два.")
    speaker.speechSynthesizer(queue[1].0, didFinish: queue[1].1)
    speaker.pause()
    source.yield("Три.")
    source.finish()
    try await Task.sleep(for: .milliseconds(100))
    speaker.stop()
    speaker.resume()
    speaker.speak("Нове.", voiceIdentifier: nil, speed: .normal)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(queue.map { $0.1.speechString }, ["Раз.", "Два.", "Нове."])
    speaker.stop()
  }

  @MainActor
  func testCloudKeepsPositionAndDoesNotRefetchWhilePaused() async throws {
    _ = NSApplication.shared
    let requested = expectation(description: "one request")
    requested.assertForOverFulfill = true
    let (responses, reply) = AsyncStream<Data>.makeStream()
    var players: [AVAudioPlayer] = []
    var paused: AVAudioPlayer?
    let speaker = Speaker(audio: { _, _, _ in
      requested.fulfill()
      for await data in responses { return data }
      throw Speaker.PlaybackFailure()
    }, startPlayer: { player in players.append(player); return true },
       pausePlayer: { player in paused = player; return true })
    let app = AppDelegate(speaker: speaker)
    app.bindReadingButton(nil)
    let menu = app.statusMenu
    let (stream, input) = AsyncThrowingStream<String, Error>.makeStream()
    speaker.read(stream, voice: .cloud(.openAI(.marin)), speed: .normal) { _ in XCTFail() }
    input.yield("Раз.")
    await fulfillment(of: [requested], timeout: 3)
    try press("Pause", in: menu)
    reply.yield(OpenAIReader.wave(Data(repeating: 0, count: 48000)))
    reply.finish()
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertTrue(players.isEmpty)
    try press("Resume", in: menu)
    try await waitUntil { players.count == 1 }
    let player = try XCTUnwrap(players.first)
    player.currentTime = 0.4
    try press("Pause", in: menu)
    XCTAssertTrue(paused === player)
    try press("Resume", in: menu)
    XCTAssertEqual(players.count, 2)
    XCTAssertTrue(players.last === player)
    XCTAssertEqual(player.currentTime, 0.4, accuracy: 0.01)
    try press("Pause", in: menu)
    input.yield("Два.")
    input.finish()
    try await Task.sleep(for: .milliseconds(100))
    speaker.stop()
    speaker.audioPlayerDidFinishPlaying(player, successfully: true)
    speaker.resume()
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertFalse(speaker.isSpeaking || speaker.isPaused)
    XCTAssertEqual(players.count, 2)
  }
}

extension PauseTests {
  @MainActor
  func testCloudPauseWhenFinishedCallbackIsPendingDoesNotReplay() async throws {
    var players: [AVAudioPlayer] = []
    let speaker = Speaker(audio: { _, _, _ in OpenAIReader.wave(Data(repeating: 0, count: 2400)) },
                          startPlayer: { players.append($0); return true })
    speaker.read(AsyncThrowingStream { $0.yield("Раз."); $0.yield("Два."); $0.finish() },
                 voice: .cloud(.openAI(.cedar)), speed: .normal) { _ in XCTFail() }
    try await waitUntil { players.count == 1 }
    let first = players[0]
    speaker.pause()
    speaker.resume()
    XCTAssertEqual(players.count, 1)
    speaker.pause()
    speaker.audioPlayerDidFinishPlaying(first, successfully: true)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(players.count, 1)
    speaker.resume()
    try await waitUntil { players.count == 2 }
    XCTAssertFalse(first === players[1])
    speaker.audioPlayerDidFinishPlaying(players[1], successfully: true)
    try await waitUntil { !speaker.isSpeaking }
    XCTAssertTrue(speaker.completed)
    XCTAssertFalse(speaker.isPaused)
  }
}
