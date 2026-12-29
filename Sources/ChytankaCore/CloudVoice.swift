import Foundation

public enum CloudProvider: CaseIterable, Sendable {
  case openAI, gemini

  public var name: String { switch self { case .openAI: "OpenAI"; case .gemini: "Gemini" } }
  public var voices: [CloudVoice] { CloudVoice.allCases.filter { $0.provider == self } }
}

/// A voice whose text leaves this Mac.
public enum CloudVoice: Hashable, Sendable, CaseIterable {
  case openAI(OpenAIVoice), gemini(GeminiVoice)

  public static let allCases = OpenAIVoice.allCases.map(CloudVoice.openAI) + GeminiVoice.allCases.map(CloudVoice.gemini)

  public init?(identifier: String?) {
    guard let voice = Self.allCases.first(where: { $0.identifier == identifier }) else { return nil }
    self = voice
  }

  public var provider: CloudProvider { switch self { case .openAI: .openAI; case .gemini: .gemini } }
  public var identifier: String { switch self { case .openAI(let voice): voice.identifier; case .gemini(let voice): voice.identifier } }
  public var name: String { switch self { case .openAI(let voice): voice.name; case .gemini(let voice): voice.name } }
  /// Only a provider with many voices sorts them.
  public var category: String? { switch self { case .openAI: nil; case .gemini(let voice): voice.category } }
}
