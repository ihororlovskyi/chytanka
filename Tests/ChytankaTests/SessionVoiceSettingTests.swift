import AppKit
import AVFoundation
import ChytankaCore
import XCTest
@testable import chytanka

final class SessionVoiceSettingTests: XCTestCase {
  @MainActor
  func testSessionsUseLocalVoicesInPlaceOfPaidOnes() async throws {
    _ = NSApplication.shared
    let installed = Speaker.ukrainianVoices().map(\.identifier)
    try XCTSkipIf(installed.isEmpty, "Requires a Ukrainian system voice")
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let voices = VoicePreference(in: defaults)
    voices.select(OpenAIVoice.ash.identifier, for: nil) { _ in true }
    voices.select(OpenAIVoice.sage.identifier, for: .codex) { _ in true }
    var spoken: [String?] = []
    let speaker = Speaker(audio: { _, _, _ in XCTFail("Cloud request"); throw CancellationError() },
                          enqueue: { spoken.append($1.voice?.identifier) })
    let delegate = AppDelegate(speaker: speaker, feedback: Speaker(enqueue: { _, _ in }), settingsDefaults: defaults,
                               summaryGap: {})
    delegate.bindReadingButton(nil)
    delegate.summaries.isEnabled = true
    delegate.summaries[.claude] = true
    delegate.summaries[.codex] = true
    let window = delegate.settingsWindow
    let popups = window.agents.values.map(\.voice)
    XCTAssertEqual(window.sessionVoices.state, .off)
    XCTAssertTrue(popups.allSatisfy(\.isEnabled))
    window.sessionVoices.performClick(nil)
    XCTAssertTrue(SessionVoices(in: defaults).isEnabled)
    XCTAssertFalse(popups.contains(where: \.isEnabled))
    XCTAssertEqual(window.agents[.codex]?.voice.titleOfSelectedItem, "OpenAI · Sage (AI)")

    for (agent, session) in [(SummaryAgent.claude, "1"), (.codex, "2"), (.claude, "1")] {
      let count = spoken.count
      delegate.readSummary(agent, "Готово.", session: session)
      let limit = ContinuousClock.now + .seconds(3)
      while spoken.count == count && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
      speaker.stop()
    }
    XCTAssertEqual(spoken.count, 3)
    XCTAssertEqual(spoken[0], spoken[2])
    XCTAssertTrue(spoken.allSatisfy { installed.contains($0 ?? "") })
    if installed.count > 1 { XCTAssertNotEqual(spoken[0], spoken[1]) }

    // Off again: the agents get back the voices chosen for them.
    window.sessionVoices.performClick(nil)
    XCTAssertTrue(popups.allSatisfy(\.isEnabled))
    XCTAssertEqual(voices.effectiveIdentifier(for: .claude), OpenAIVoice.ash.identifier)
    XCTAssertEqual(voices.overrideIdentifier(for: .codex), OpenAIVoice.sage.identifier)
  }
}
