import ChytankaCore
import Foundation
import XCTest

/// Ordered record of what the stubs did, with the time of each step.
private actor Events {
  private(set) var entries: [(name: String, at: ContinuousClock.Instant)] = []

  func add(_ name: String) {
    entries.append((name, .now))
  }

  var names: [String] { entries.map(\.name) }

  func time(of name: String) -> ContinuousClock.Instant? {
    entries.first { $0.name == name }?.at
  }
}

private func stream(_ sentences: [String]) -> AsyncThrowingStream<String, Error> {
  AsyncThrowingStream { continuation in
    for sentence in sentences { continuation.yield(sentence) }
    continuation.finish()
  }
}

private struct StubFailure: Error {}

final class ReadingPipelineTests: XCTestCase {
  func testFirstSentencePlaysBeforeTheDelayedSecondIsReady() async throws {
    let events = Events()
    let finished = try await ReadingPipeline.run(stream(["one", "two"]), prepare: { sentence in
      if sentence == "two" { try await Task.sleep(for: .milliseconds(300)) }
      await events.add("ready \(sentence)")
      return sentence
    }, play: { sentence in
      await events.add("play \(sentence)")
      try await Task.sleep(for: .milliseconds(20))
      await events.add("end \(sentence)")
    })
    XCTAssertTrue(finished)
    let names = await events.names
    XCTAssertEqual(names, ["ready one", "play one", "end one", "ready two", "play two", "end two"])
  }

  func testPlaysEachSentenceOnceInOrderWithoutOverlapAndPreparesAhead() async throws {
    let events = Events()
    let sentences = (1...4).map { "s\($0)" }
    try await ReadingPipeline.run(stream(sentences), prepare: { sentence in
      await events.add("ready \(sentence)")
      return sentence
    }, play: { sentence in
      await events.add("play \(sentence)")
      try await Task.sleep(for: .milliseconds(50))
      await events.add("end \(sentence)")
    })
    let names = await events.names
    let played = names.filter { $0.hasPrefix("play ") }
    XCTAssertEqual(played, sentences.map { "play \($0)" })
    let playback = names.filter { !$0.hasPrefix("ready ") }
    XCTAssertEqual(playback, sentences.flatMap { ["play \($0)", "end \($0)"] }, "a sentence starts only after the previous ends")
    let readyTwo = try XCTUnwrap(names.firstIndex(of: "ready s2"))
    let endOne = try XCTUnwrap(names.firstIndex(of: "end s1"))
    XCTAssertLessThan(readyTwo, endOne, "the next sentence is prepared while the current one plays")
  }

  func testPauseBetweenReadySentencesStaysShort() async throws {
    let events = Events()
    try await ReadingPipeline.run(stream(["a", "b"]), prepare: { $0 }, play: { sentence in
      await events.add("play \(sentence)")
      try await Task.sleep(for: .milliseconds(100))
      await events.add("end \(sentence)")
    })
    let endA = await events.time(of: "end a")
    let playB = await events.time(of: "play b")
    let end = try XCTUnwrap(endA)
    let next = try XCTUnwrap(playB)
    XCTAssertLessThan(end.duration(to: next), .milliseconds(100))
  }

  func testPauseWhileTheNextSentenceIsNotReadyLastsOnlyUntilItIs() async throws {
    let events = Events()
    try await ReadingPipeline.run(stream(["a", "b"]), prepare: { sentence in
      if sentence == "b" { try await Task.sleep(for: .milliseconds(250)) }
      await events.add("ready \(sentence)")
      return sentence
    }, play: { sentence in
      await events.add("play \(sentence)")
      await events.add("end \(sentence)")
    })
    let readyB = await events.time(of: "ready b")
    let playB = await events.time(of: "play b")
    let ready = try XCTUnwrap(readyB)
    let play = try XCTUnwrap(playB)
    XCTAssertLessThan(ready.duration(to: play), .milliseconds(100))
  }

  func testCancellationStopsPreparationAndDropsLateResults() async throws {
    let events = Events()
    let firstPlaying = expectation(description: "first sentence playing")
    let reading = Task {
      try await ReadingPipeline.run(stream(["one", "two", "three"]), prepare: { sentence in
        if sentence != "one" { try await Task.sleep(for: .milliseconds(200)) }
        await events.add("ready \(sentence)")
        return sentence
      }, play: { sentence in
        await events.add("play \(sentence)")
        if sentence == "one" { firstPlaying.fulfill() }
        try await Task.sleep(for: .milliseconds(400))
      })
    }
    await fulfillment(of: [firstPlaying], timeout: 2)
    reading.cancel()
    _ = await reading.result
    try await Task.sleep(for: .milliseconds(500))
    let names = await events.names
    XCTAssertEqual(names, ["ready one", "play one"])
  }

  func testPreparationErrorSurfacesAfterTheSentencesBeforeIt() async {
    let events = Events()
    do {
      try await ReadingPipeline.run(stream(["ok", "bad", "never"]), prepare: { sentence in
        if sentence == "bad" { throw StubFailure() }
        return sentence
      }, play: { sentence in
        await events.add("play \(sentence)")
      })
      XCTFail("expected the preparation error")
    } catch {
      XCTAssertTrue(error is StubFailure)
    }
    let names = await events.names
    XCTAssertEqual(names, ["play ok"])
  }

  func testSentenceStreamFailureKeepsTheCompletedSentencesOnly() async {
    let events = Events()
    let (sentences, continuation) = AsyncThrowingStream<String, Error>.makeStream()
    continuation.yield("Перше речення перекладу готове.")
    continuation.finish(throwing: StubFailure())
    do {
      try await ReadingPipeline.run(sentences, prepare: { $0 }, play: { await events.add($0) })
      XCTFail("expected the translation error")
    } catch {
      XCTAssertTrue(error is StubFailure)
    }
    let names = await events.names
    XCTAssertEqual(names, ["Перше речення перекладу готове."])
  }

  func testEmptyAndFailedPlaybackNeverReportCompletion() async throws {
    let empty = try await ReadingPipeline.run(stream([]), prepare: { $0 }, play: { _ in XCTFail() })
    XCTAssertFalse(empty)
    do {
      try await ReadingPipeline.run(stream(["first", "last"]), prepare: { $0 }) {
        if $0 == "last" { throw StubFailure() }
      }
      XCTFail("Failed playback must propagate")
    } catch is StubFailure {}
  }

  func testCancelledFinalPlaybackCannotReportSuccessEvenIfItReturnsNormally() async throws {
    let started = expectation(description: "playing final sentence")
    let (gate, release) = AsyncStream<Void>.makeStream()
    let task = Task {
      try await ReadingPipeline.run(stream(["last"]), prepare: { $0 }) { _ in
        started.fulfill()
        for await _ in gate {}
      }
    }
    await fulfillment(of: [started], timeout: 2)
    task.cancel()
    release.finish()
    let finished = try await task.value
    XCTAssertFalse(finished)
  }
}
