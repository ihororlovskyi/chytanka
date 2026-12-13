import ChytankaCore
import Foundation
import XCTest

final class OpenAIVoiceTests: XCTestCase {
  func testBothVoicesSendTheSameTextWithOnlyTheVoiceChanged() throws {
    let sample = "У Києві зараз 12:30. Перевірте файл README."
    XCTAssertEqual(OpenAIVoice.allCases.map(\.name), ["Marin", "Cedar"])
    var requests: [Data] = []
    for voice in OpenAIVoice.allCases {
      var request = voice.readingRequest(for: sample)
      var response = try XCTUnwrap(request["response"] as? [String: Any])
      let input = try XCTUnwrap(response["input"] as? [[String: Any]])
      XCTAssertEqual(input.count, 1)
      let content = try XCTUnwrap(input.first?["content"] as? [[String: String]])
      XCTAssertEqual(content, [["type": "input_text", "text": sample]])
      var audio = try XCTUnwrap(response["audio"] as? [String: [String: Any]])
      XCTAssertEqual(audio["output"]?.removeValue(forKey: "voice") as? String, voice.name.lowercased())
      response["audio"] = audio
      request["response"] = response
      requests.append(try JSONSerialization.data(withJSONObject: request, options: .sortedKeys))
    }
    XCTAssertEqual(requests.first, requests.last)
  }

  func testVoiceSelectionRoundTripsThroughUserDefaultsAndSharesOneSpeed() throws {
    let name = "chytanka.voice.tests.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let preference = VoicePreference(in: defaults)
    XCTAssertNil(preference.cloudVoice)
    defaults.set("chytanka.openai.marin", forKey: "chytanka.voice")
    XCTAssertEqual(preference.cloudVoice, .marin)
    ReadingSpeed.fast.save(in: defaults)
    for voice in [OpenAIVoice.cedar, .marin] {
      preference.identifier = voice.identifier
      let reopened = try XCTUnwrap(UserDefaults(suiteName: name))
      XCTAssertEqual(VoicePreference(in: reopened).cloudVoice, voice)
      XCTAssertEqual(ReadingSpeed.current(in: reopened), .fast)
      preference.clearCloudSelection()
      XCTAssertNil(preference.identifier)
    }
    preference.identifier = "local.lesya"
    XCTAssertNil(preference.cloudVoice)
    preference.clearCloudSelection()
    XCTAssertEqual(preference.identifier, "local.lesya")
  }
}
