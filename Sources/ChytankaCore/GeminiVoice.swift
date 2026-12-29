import Foundation

/// Voices of Gemini 3.8 Flash-Lite TTS. They are listed as English, and the model reads the language of the text.
public enum GeminiVoice: String, CaseIterable, Sendable {
  case fola
  case koda

  public static let model = "gemini-3.8-flash-lite-tts"

  public var identifier: String { "chytanka.gemini.\(rawValue)" }

  public var name: String {
    switch self {
    case .fola: return "Fola"
    case .koda: return "Koda"
    }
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
      "generation_config": ["speech_config": [["voice": "en-us-\(rawValue)"]]],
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
