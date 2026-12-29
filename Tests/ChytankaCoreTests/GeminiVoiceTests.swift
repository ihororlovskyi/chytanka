import ChytankaCore
import Foundation
import XCTest

extension GeminiVoice {
  static let fola = voice("Fola"), koda = voice("Koda")
  static func voice(_ name: String) -> GeminiVoice { allCases.first { $0.name == name }! }
}

final class GeminiVoiceTests: XCTestCase {
  func testVoicesFollowTheUseCasesOfGoogleAIStudio() {
    XCTAssertEqual(GeminiVoice.categories.map { "\($0.name): " + $0.voices.map(\.name).joined(separator: " ") }, [
      "Tutor: Bodi Lumi Sola Varo Sadaltager Sulafat Zephyr",
      "Commercial Voiceover: Koda Nika Tavi Zeno Kore",
      "Instructional: Kira Ludo Mako Rina Algenib Despina Erinome Rasalgethi",
      "Podcast: Brio Jori Rami Veda Alnilam Laomedeia",
      "Storyteller: Enzo Riko Sami Zali Achird Zubenelgenubi",
      "Digital Assistant: Gero Neno Olin Tari Algieba Aoede Autonoe Callirrhoe Enceladus Iapetus Umbriel",
      "Call Center: Daro Fola Hali Milo Achernar Charon Puck",
      "Concierge: Arlo Cleo Finn Lora Fenrir Leda Orus",
      "Tech Support: Enya Jett Knox Nyla Sadachbia Vindemiatrix",
      "Professional: Cruz Elio Tova Zuri Gacrux Pulcherrima Schedar",
    ])
    XCTAssertEqual(GeminiVoice.allCases.count, 70)
    // Saved by earlier builds.
    XCTAssertEqual([GeminiVoice.fola, .koda].map(\.identifier), ["chytanka.gemini.fola", "chytanka.gemini.koda"])
    // At Google only the voices with a language have it in their names.
    let request = GeminiVoice.voice("Kore").readingRequest(for: "Готово.") as NSDictionary
    XCTAssertEqual(request.value(forKeyPath: "generation_config.speech_config.voice") as? [String], ["kore"])
  }

  func testRequestIsAPlainTranscriptThatIsNotStored() throws {
    let request = GeminiVoice.koda.readingRequest(for: "Тип <T> готовий.") as NSDictionary
    XCTAssertEqual(request["model"] as? String, "gemini-3.8-flash-lite-tts")
    XCTAssertEqual(request["store"] as? Bool, false)
    XCTAssertEqual(request.value(forKeyPath: "generation_config.speech_config.voice") as? [String], ["en-us-koda"])
    let content = try XCTUnwrap((request["input"] as? [[String: Any]])?.first?["content"] as? [[String: String]])
    XCTAssertEqual(content, [["type": "text", "text": "Тип  T  готовий."]], "no instructions and no sound tags")
    XCTAssertEqual(Set(CloudVoice.allCases.map(\.identifier)).count, 75)
    for voice in CloudVoice.allCases { XCTAssertEqual(CloudVoice(identifier: voice.identifier), voice) }
  }

  func testOnlyACompleteAnswerWithSoundIsUsed() {
    let sound = Data("RIFF".utf8) + Data(repeating: 1, count: 60)
    func answer(_ status: String, _ step: String, _ type: String, _ data: String) -> Data {
      Data(#"{"status":"\#(status)","id":"x","steps":[{"type":"thought"},{"type":"\#(step)","content":[{"type":"\#(type)","data":"\#(data)"}]}]}"#.utf8)
    }
    let encoded = sound.base64EncodedString()
    XCTAssertEqual(GeminiVoice.audio(in: answer("completed", "model_output", "audio", encoded)), sound)
    XCTAssertNil(GeminiVoice.audio(in: answer("incomplete", "model_output", "audio", encoded)))
    XCTAssertNil(GeminiVoice.audio(in: answer("completed", "user_input", "audio", encoded)))
    XCTAssertNil(GeminiVoice.audio(in: answer("completed", "model_output", "text", encoded)))
    XCTAssertNil(GeminiVoice.audio(in: answer("completed", "model_output", "audio", Data("RIFF".utf8).base64EncodedString())))
    XCTAssertNil(GeminiVoice.audio(in: answer("completed", "model_output", "audio", Data(repeating: 1, count: 60).base64EncodedString())))
    XCTAssertNil(GeminiVoice.audio(in: Data("{}".utf8)))
  }

  func testRemovingOneKeyKeepsTheVoicesOfTheOther() throws {
    let suite = UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let voice = VoicePreference(in: defaults)
    XCTAssertFalse(voice.select(GeminiVoice.fola.identifier, for: nil) { _ in false }, "needs consent")
    XCTAssertTrue(voice.select(GeminiVoice.fola.identifier, for: nil) { $0 == .gemini(.fola) })
    XCTAssertTrue(voice.select(OpenAIVoice.ash.identifier, for: .codex) { _ in true })
    XCTAssertEqual(voice.summaryVoice(for: .claude) { ["lesya"] }, .cloud(.gemini(.fola)))
    voice.clearCloudSelection(of: .openAI, local: nil)
    XCTAssertEqual(voice.summaryVoice(for: .codex) { [] }, .cloud(.openAI(.ash)), "without a local voice it stays and cannot speak")
    voice.clearCloudSelection(of: .openAI, local: "lesya")
    XCTAssertEqual(voice.cloudVoice, .gemini(.fola))
    // Codex was never allowed to go to Gemini, so it does not inherit the shared voice.
    XCTAssertEqual(voice.summaryVoice(for: .codex) { ["lesya"] }, .local("lesya"))
    XCTAssertEqual(voice.summaryVoice(for: .claude) { ["lesya"] }, .cloud(.gemini(.fola)))
    voice.clearCloudSelection(of: .gemini, local: "lesya")
    XCTAssertNil(voice.cloudVoice)
  }
}
