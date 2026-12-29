import ChytankaCore
import Foundation
import XCTest

final class AgentVoiceTests: XCTestCase {
  private let suite = UUID().uuidString
  private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
  private var voice: VoicePreference { VoicePreference(in: defaults) }
  private let marin = OpenAIVoice.marin.identifier
  private let cedar = OpenAIVoice.cedar.identifier

  override func tearDown() {
    defaults.removePersistentDomain(forName: suite)
    super.tearDown()
  }

  private func route(_ agent: SummaryAgent) -> VoicePreference.SummaryVoice {
    voice.summaryVoice(for: agent) { ["enhanced", "lesya"] }
  }

  private func local(_ id: String?, _ agent: SummaryAgent?) {
    XCTAssertTrue(voice.select(id, for: agent) { _ in XCTFail("Unexpected cloud request"); return false })
  }

  func testEveryVoicePersistsIndependentlyForEachAgent() {
    local("lesya", nil)
    for agent in SummaryAgent.allCases {
      let other: SummaryAgent = agent == .claude ? .codex : .claude
      for choice in CloudVoice.allCases {
        XCTAssertFalse(voice.select(choice.identifier, for: agent) { _ in false })
        XCTAssertTrue(voice.select(choice.identifier, for: agent) { $0 == choice })
        XCTAssertEqual(voice.overrideIdentifier(for: agent), choice.identifier)
        XCTAssertEqual(route(agent), .cloud(choice))
        XCTAssertEqual(route(other), .local("lesya"))
        XCTAssertEqual(voice.identifier, "lesya")
        local(nil, agent)
        XCTAssertEqual(route(agent), .local("lesya"))
      }
    }
  }

  func testInheritanceAndIndependentOverridesAcrossLaunches() {
    XCTAssertEqual(route(.claude), .local("enhanced"))
    XCTAssertEqual(route(.codex), .local("enhanced"))
    local("lesya", nil)
    XCTAssertEqual(route(.claude), .local("lesya"))
    XCTAssertEqual(route(.codex), .local("lesya"))
    local("enhanced", .claude)
    XCTAssertTrue(voice.select(cedar, for: .codex) { $0 == .openAI(.cedar) })
    XCTAssertEqual(voice.identifier, "lesya")
    XCTAssertEqual(route(.claude), .local("enhanced"))
    XCTAssertEqual(route(.codex), .cloud(.openAI(.cedar)))
    XCTAssertTrue(voice.select(marin, for: nil) { $0 == .openAI(.marin) })
    XCTAssertEqual(route(.claude), .local("enhanced"))
    XCTAssertEqual(route(.codex), .cloud(.openAI(.cedar)))
    local("lesya", nil)
    local(nil, .codex)
    XCTAssertEqual(route(.codex), .local("lesya"))
    XCTAssertEqual(route(.claude), .local("enhanced"))
    local(nil, .claude)
    XCTAssertEqual(route(.claude), .local("lesya"))
  }

  func testCloudRequiresConsentIncludingResetToCloudDefault() {
    XCTAssertFalse(voice.select(marin, for: nil) { _ in false })
    XCTAssertNil(voice.cloudVoice)
    XCTAssertTrue(voice.select(marin, for: nil) { _ in true })
    for agent in SummaryAgent.allCases {
      local("lesya", agent)
      XCTAssertFalse(voice.select(cedar, for: agent) { _ in false })
      XCTAssertFalse(voice.select(nil, for: agent) { _ in false })
      XCTAssertEqual(route(agent), .local("lesya"))
      XCTAssertTrue(voice.select(nil, for: agent) { $0 == .openAI(.marin) })
      XCTAssertEqual(route(agent), .cloud(.openAI(.marin)))
      XCTAssertNil(voice.overrideIdentifier(for: agent))
    }
    local("enhanced", nil)
    XCTAssertEqual(route(.claude), .local("enhanced"))
    XCTAssertEqual(route(.codex), .local("enhanced"))
  }

  func testUnavailableOverrideAndKeyRemovalNeverChooseCloud() {
    XCTAssertTrue(voice.select(marin, for: nil) { _ in true })
    local("missing", .claude)
    XCTAssertEqual(route(.claude), .unavailable)
    XCTAssertTrue(voice.select(cedar, for: .codex) { _ in true })
    voice.clearCloudSelection(of: .openAI, local: "lesya")
    XCTAssertNil(voice.identifier)
    XCTAssertNil(voice.overrideIdentifier(for: .codex))
    XCTAssertEqual(route(.codex), .local("enhanced"))
    XCTAssertEqual(route(.claude), .unavailable)
    XCTAssertEqual(voice.summaryVoice(for: .codex) { [] }, .unavailable)
  }

  func testPublic006HadOnlyManualVoiceAndRequiresNewConsent() {
    defaults.set(marin, forKey: "chytanka.voice")
    XCTAssertEqual(voice.migrateToSharedVoice(), .openAI(.marin))
    XCTAssertNil(voice.identifier)
    XCTAssertEqual(route(.claude), .local("enhanced"))
    XCTAssertEqual(route(.codex), .local("enhanced"))
    XCTAssertNil(voice.migrateToSharedVoice())
  }

  func testMixedUpgradeWithDeclinedCloudThenOneOptIn() {
    defaults.set(marin, forKey: "chytanka.voice")
    defaults.set("lesya", forKey: "chytanka.agents.voice")
    XCTAssertEqual(voice.migrateToSharedVoice(), .openAI(.marin))
    XCTAssertFalse(voice.select(marin, for: nil) { _ in false })
    XCTAssertTrue(voice.select(cedar, for: .claude) { _ in true })
    XCTAssertNil(voice.migrateToSharedVoice())
    XCTAssertEqual(route(.claude), .cloud(.openAI(.cedar)))
    XCTAssertEqual(route(.codex), .local("lesya"))
    XCTAssertEqual(voice.identifier, "lesya")
  }
}
