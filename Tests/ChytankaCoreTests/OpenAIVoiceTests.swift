import ChytankaCore
import Foundation
import XCTest

final class OpenAIVoiceTests: XCTestCase {
  func testAllVoicesSendTheSameTextWithOnlyTheVoiceChanged() throws {
    let sample = "У Києві зараз 12:30. Перевірте файл README."
    XCTAssertEqual(OpenAIVoice.allCases.map(\.name), ["Marin", "Cedar", "Coral", "Sage", "Ash"])
    let ids = ["marin", "cedar", "coral", "sage", "ash"]
    var requests: [Data] = []
    for (voice, id) in zip(OpenAIVoice.allCases, ids) {
      XCTAssertEqual(voice.identifier, "chytanka.openai." + id)
      let payload = try JSONSerialization.data(withJSONObject: voice.readingRequest(for: sample))
      var request = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
      XCTAssertEqual(request["type"] as? String, "response.create")
      var response = try XCTUnwrap(request["response"] as? [String: Any])
      let input = try XCTUnwrap(response["input"] as? [[String: Any]])
      XCTAssertEqual(input.count, 1)
      let content = try XCTUnwrap(input.first?["content"] as? [[String: String]])
      XCTAssertEqual(content, [["type": "input_text", "text": sample]])
      var audio = try XCTUnwrap(response["audio"] as? [String: [String: Any]])
      XCTAssertEqual(audio["output"]?.removeValue(forKey: "voice") as? String, id)
      response["audio"] = audio
      request["response"] = response
      requests.append(try JSONSerialization.data(withJSONObject: request, options: .sortedKeys))
    }
    XCTAssertEqual(Set(requests).count, 1)
  }

  func testVoiceSelectionRoundTripsThroughUserDefaultsAndSharesOneSpeed() throws {
    let name = "chytanka.voice.tests.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let preference = VoicePreference(in: defaults)
    XCTAssertNil(preference.cloudVoice)
    defaults.set("chytanka.openai.marin", forKey: "chytanka.voice")
    XCTAssertEqual(preference.cloudVoice, .openAI(.marin))
    ReadingSpeed.fast.save(in: defaults)
    for voice in OpenAIVoice.allCases {
      preference.select(voice.identifier, for: nil) { _ in true }
      let reopened = try XCTUnwrap(UserDefaults(suiteName: name))
      XCTAssertEqual(VoicePreference(in: reopened).cloudVoice, .openAI(voice))
      XCTAssertEqual(ReadingSpeed.current(in: reopened), .fast)
      preference.clearCloudSelection(of: .openAI, local: "lesya")
      XCTAssertNil(preference.identifier)
    }
    preference.select("local.lesya", for: nil) { _ in true }
    XCTAssertNil(preference.cloudVoice)
    preference.clearCloudSelection(of: .openAI, local: "lesya")
    XCTAssertEqual(preference.identifier, "local.lesya")
  }

  func testMixedVoiceUpgradeDefaultsToLocalAndAsksOnlyOnce() throws {
    for manualCloud in [false, true] {
      for local in [nil, "local.lesya"] as [String?] {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let cloud = OpenAIVoice.marin.identifier
        defaults.set(manualCloud ? cloud : local, forKey: "chytanka.voice")
        defaults.set(manualCloud ? local : cloud, forKey: "chytanka.agents.voice")
        let voice = VoicePreference(in: defaults)
        XCTAssertEqual(voice.migrateToSharedVoice(), .openAI(.marin))
        XCTAssertEqual(voice.identifier, local)
        XCTAssertNil(defaults.object(forKey: "chytanka.agents.voice"))
        XCTAssertNil(VoicePreference(in: defaults).migrateToSharedVoice())
        XCTAssertNil(voice.cloudVoice)
        voice.select(OpenAIVoice.cedar.identifier, for: nil) { _ in true }
        XCTAssertNil(voice.migrateToSharedVoice())
        XCTAssertEqual(voice.cloudVoice, .openAI(.cedar))
        voice.select("local.enhanced", for: nil) { _ in true }
        XCTAssertNil(voice.cloudVoice)
        XCTAssertEqual(VoicePreference(in: defaults).identifier, "local.enhanced")
      }
    }
  }

  func testSameRouteKeepsManualVoiceAndNoDuplicatePickerState() throws {
    for cloud in [true, false] {
      let name = UUID().uuidString
      let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
      defer { defaults.removePersistentDomain(forName: name) }
      let manual = cloud ? OpenAIVoice.cedar.identifier : "local.compact"
      defaults.set(manual, forKey: "chytanka.voice")
      defaults.set(cloud ? OpenAIVoice.marin.identifier : "local.enhanced", forKey: "chytanka.agents.voice")
      let voice = VoicePreference(in: defaults)
      XCTAssertNil(voice.migrateToSharedVoice())
      XCTAssertEqual(voice.identifier, manual)
      XCTAssertNil(defaults.object(forKey: "chytanka.agents.voice"))
    }
  }
}
