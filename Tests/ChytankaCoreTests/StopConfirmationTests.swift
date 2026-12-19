import XCTest
import ChytankaCore

@MainActor
final class StopConfirmationTests: XCTestCase {
  func testLocalIsImmediateAndSkipsFetch() async {
    var phrases: [String] = []
    StopConfirmation().start(useCloud: false, fetch: { _ in XCTFail(); return Data() },
                             play: { _ in XCTFail() }, local: { phrases.append($0) })
    XCTAssertEqual(phrases, ["Зупиняюся."])
  }

  func testFastCloudOrFailureProducesOneConfirmation() async throws {
    let confirmation = StopConfirmation()
    for failure in ["none", "network", "player"] {
      var voices: [String] = []
      confirmation.start(useCloud: true, limit: .milliseconds(100)) { phrase in
        XCTAssertEqual(phrase, "Зупиняюся.")
        if failure == "network" { throw URLError(.notConnectedToInternet) }
        return Data([42])
      } play: { data in
        if failure == "player" { throw URLError(.cannotDecodeContentData) }
        XCTAssertEqual(data, Data([42]))
        voices.append("Marin")
      } local: { _ in voices.append("Lesya") }
      try await Task.sleep(for: .milliseconds(150))
      XCTAssertEqual(voices, [failure == "none" ? "Marin" : "Lesya"])
    }
  }

  func testTimeoutAndNewReadingSuppressLateAudio() async throws {
    let confirmation = StopConfirmation()
    for cancelled in [false, true] {
      var voices: [String] = []
      let started = ContinuousClock.now
      confirmation.start(useCloud: true) { _ in
        // Simulate a provider that returns data even after cancellation.
        try? await Task.sleep(for: .seconds(3))
        return Data([42])
      } play: { _ in voices.append("Marin") } local: { _ in
        print("Stub fallback after", started.duration(to: .now))
        voices.append("Lesya")
      }
      try await Task.sleep(for: .milliseconds(30))
      if cancelled { confirmation.cancel() }
      try await Task.sleep(for: .milliseconds(800))
      XCTAssertEqual(voices, cancelled ? [] : ["Lesya"])
    }
  }
}
