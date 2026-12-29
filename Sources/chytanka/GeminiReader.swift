import ChytankaCore
import Foundation

enum GeminiReader {
  /// About five minutes of sound in Base64.
  private static let maximumAnswer = 20_000_000

  enum Failure: LocalizedError {
    case keychain, keyDenied, noKey, tooLong, authorization, limit, unavailable, output
    var errorDescription: String? {
      switch self {
      case .keychain: return String(localized: "Could not save the Gemini key in Keychain.")
      case .keyDenied: return String(localized: "Chytanka was not allowed to read the Gemini key in Keychain. Choose Allow Access in Settings.")
      case .noKey: return String(localized: "Add your Gemini API key in Settings → Voices first.")
      case .tooLong: return String(localized: "Select no more than 3,000 characters for Gemini reading.")
      case .authorization: return String(localized: "Gemini rejected the request. Check your API key, billing, and model access in Google AI Studio.")
      case .limit: return String(localized: "Gemini refused because of a rate or spending limit. Try again later or select a local voice.")
      case .unavailable: return String(localized: "Could not reach Gemini or finish reading. Try again or select a local voice.")
      case .output: return String(localized: "Gemini did not return complete audio.")
      }
    }
  }

  static let keychain = KeychainItem(service: "gemini")
  @MainActor static let key = CloudKey(missing: Failure.noKey, denied: Failure.keyDenied, read: keychain.read)

  /// `quiet` never lets macOS ask about the key: for speech the user did not start just now.
  static func audio(for text: String, voice: GeminiVoice, quiet: Bool = false) async throws -> Data {
    guard OpenAIReader.fitsLimit(text) else { throw Failure.tooLong }
    let secret = try await key.value(interactive: !quiet)
    // Stop may have been chosen while Keychain was asking. Then nothing is sent.
    try Task.checkCancellation()
    return try await audio(for: text, voice: voice, key: secret)
  }

  static func audio(for text: String, voice: GeminiVoice, key: String,
                    configuration: URLSessionConfiguration = .ephemeral) async throws -> Data {
    var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!,
                             cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
    request.httpMethod = "POST"
    request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: voice.readingRequest(for: text))
    // Not even in memory.
    configuration.urlCache = nil
    let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let answer: Data, response: URLResponse
    do { (answer, response) = try await session.data(for: request) } catch {
      try Task.checkCancellation()
      throw Failure.unavailable
    }
    // The body of an error can repeat the request, so only the status counts.
    switch (response as? HTTPURLResponse)?.statusCode {
    case 200: break
    case 400, 401, 403: throw Failure.authorization
    case 429: throw Failure.limit
    default: throw Failure.unavailable
    }
    guard answer.count <= maximumAnswer, let audio = GeminiVoice.audio(in: answer) else { throw Failure.output }
    return audio
  }

  /// The key goes to the one address in the code and never to another one.
  private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
  }
}

enum CloudReader {
  static func audio(for text: String, voice: CloudVoice, quiet: Bool) async throws -> Data {
    switch voice {
    case .openAI(let voice): return try await OpenAIReader.audio(for: text, voice: voice, quiet: quiet)
    case .gemini(let voice): return try await GeminiReader.audio(for: text, voice: voice, quiet: quiet)
    }
  }

  static func provider(of error: Error) -> CloudProvider { error is GeminiReader.Failure ? .gemini : .openAI }

  static func tooLong(_ provider: CloudProvider) -> Error {
    switch provider {
    case .openAI: return OpenAIReader.Failure.tooLong
    case .gemini: return GeminiReader.Failure.tooLong
    }
  }

  static func storeKey(_ key: String, for provider: CloudProvider) throws {
    switch provider {
    case .openAI: guard OpenAIReader.keychain.store(key) else { throw OpenAIReader.Failure.keychain }
    case .gemini: guard GeminiReader.keychain.store(key) else { throw GeminiReader.Failure.keychain }
    }
  }
}
