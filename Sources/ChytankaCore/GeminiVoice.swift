import Foundation

/// Voices of Gemini 3.8 Flash-Lite TTS. They are listed as English, and the model reads the language of the text.
public struct GeminiVoice: Hashable, CaseIterable, Sendable {
  public static let model = "gemini-3.8-flash-lite-tts"

  /// The use cases of Google AI Studio with their voices, in its order: first the American English voices,
  /// whose names at Google start with `en-us-`, then those without a language.
  private static let table = [
    ("Tutor", "Bodi Lumi Sola Varo", "Sadaltager Sulafat Zephyr"),
    ("Commercial Voiceover", "Koda Nika Tavi Zeno", "Kore"),
    ("Instructional", "Kira Ludo Mako Rina", "Algenib Despina Erinome Rasalgethi"),
    ("Podcast", "Brio Jori Rami Veda", "Alnilam Laomedeia"),
    ("Storyteller", "Enzo Riko Sami Zali", "Achird Zubenelgenubi"),
    ("Digital Assistant", "Gero Neno Olin Tari", "Algieba Aoede Autonoe Callirrhoe Enceladus Iapetus Umbriel"),
    ("Call Center", "Daro Fola Hali Milo", "Achernar Charon Puck"),
    ("Concierge", "Arlo Cleo Finn Lora", "Fenrir Leda Orus"),
    ("Tech Support", "Enya Jett Knox Nyla", "Sadachbia Vindemiatrix"),
    ("Professional", "Cruz Elio Tova Zuri", "Gacrux Pulcherrima Schedar"),
  ]

  public static let allCases = table.flatMap { category, english, general in
    english.split(separator: " ").map { GeminiVoice(name: String($0), category: category, prefix: "en-us-") }
      + general.split(separator: " ").map { GeminiVoice(name: String($0), category: category, prefix: "") }
  }

  public static let categories = table.map { category, _, _ in
    (name: category, voices: allCases.filter { $0.category == category })
  }

  public let name: String
  public let category: String
  /// Saved in the settings of the user.
  public let identifier: String
  /// The name of the voice at Google.
  let voice: String

  private init(name: String, category: String, prefix: String) {
    self.name = name
    self.category = category
    identifier = "chytanka.gemini.\(name.lowercased())"
    voice = prefix + name.lowercased()
  }

  public func readingRequest(for text: String) -> [String: Any] {
    [
      "model": Self.model,
      // Without this Google keeps the text and the audio for up to 55 days.
      "store": false,
      "input": [[
        "type": "user_input",
        // The model takes the text as a transcript, but words in angle brackets as sounds to make.
        "content": [["type": "text", "text": String(text.map { "<>".contains($0) ? " " : $0 })]],
      ]],
      "response_format": ["type": "audio", "mime_type": "audio/wav"],
      "generation_config": ["speech_config": [["voice": voice]]],
    ] as [String: Any]
  }

  /// The WAV file of a complete answer, or nil.
  public static func audio(in answer: Data) -> Data? {
    struct Answer: Decodable {
      struct Step: Decodable {
        struct Content: Decodable {
          let type: String
          let data: String?
        }
        let type: String
        let content: [Content]?
      }
      let status: String
      let steps: [Step]
    }
    guard let answer = try? JSONDecoder().decode(Answer.self, from: answer), answer.status == "completed",
          let encoded = answer.steps.filter({ $0.type == "model_output" }).flatMap({ $0.content ?? [] })
            .last(where: { $0.type == "audio" })?.data,
          let audio = Data(base64Encoded: encoded), audio.count > 44, audio.starts(with: Data("RIFF".utf8)) else { return nil }
    return audio
  }
}
