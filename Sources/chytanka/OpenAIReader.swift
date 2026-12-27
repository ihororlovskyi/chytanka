import ChytankaCore
import Foundation
import Security

enum OpenAIReader {
  static let maximumCharacters = 3_000
  private static let maximumPCMBytes = 24_000 * 2 * 180
  private static let keyQuery: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "com.ihororlovskyi.chytanka") + ".openai",
    kSecAttrAccount as String: "api-key",
  ]

  enum Failure: LocalizedError {
    case keychain, keyDenied, noKey, tooLong, authorization, unavailable, output, translation
    var errorDescription: String? {
      switch self {
      case .keychain: return String(localized: "Could not save the OpenAI key in Keychain.")
      case .keyDenied: return String(localized: "Chytanka was not allowed to read the OpenAI key in Keychain. Choose Allow Access in Settings.")
      case .noKey: return String(localized: "Add your OpenAI API key in Settings → Voice first.")
      case .tooLong: return String(localized: "Select no more than 3,000 characters for OpenAI reading.")
      case .authorization: return String(localized: "OpenAI rejected the request. Check your API key, credits, and model access.")
      case .unavailable: return String(localized: "Could not reach OpenAI or finish reading. Try again or select a local voice.")
      case .output: return String(localized: "OpenAI did not return complete audio.")
      case .translation: return String(localized: "OpenAI could not translate the selection. Try again or turn off translation.")
      }
    }
  }

  static func storeKey(_ key: String) throws {
    if key.isEmpty {
      let status = SecItemDelete(keyQuery as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain }
      return
    }
    let data = Data(key.utf8)
    let attributes = [kSecValueData as String: data]
    let status = SecItemUpdate(keyQuery as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      var item = keyQuery
      item[kSecValueData as String] = data
      guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw Failure.keychain }
    } else if status != errSecSuccess {
      throw Failure.keychain
    }
  }

  @MainActor static let key = OpenAIKey(read: readKeychain)

  @Sendable private nonisolated static func readKeychain(interactive: Bool) -> OpenAIKey.Read {
    // The key is in the login keychain, a file-based one. This switch is what stops its
    // dialog; kSecUseAuthenticationUI works only for the data protection keychain.
    var allowed: DarwinBoolean = true
    if !interactive {
      SecKeychainGetUserInteractionAllowed(&allowed)
      guard SecKeychainSetUserInteractionAllowed(false) == errSecSuccess else { return .denied }
    }
    defer { if !interactive { SecKeychainSetUserInteractionAllowed(allowed.boolValue) } }
    var query = keyQuery
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    // Anything but an answer about the item itself is a refusal, such as a cancelled dialog.
    if status == errSecItemNotFound { return .missing }
    guard status == errSecSuccess else { return .denied }
    guard let data = result as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty
    else { return .missing }
    return .key(key)
  }

  static func fitsLimit(_ text: String) -> Bool {
    text.count <= maximumCharacters && text.utf8.count <= maximumCharacters * 4
  }

  /// `quiet` never lets macOS ask about the key: for speech the user did not start just now.
  static func audio(for text: String, voice: OpenAIVoice, quiet: Bool = false) async throws -> Data {
    guard fitsLimit(text) else { throw Failure.tooLong }
    var pcm = Data()
    return try await exchange(voice.readingRequest(for: text), quiet: quiet) { type, event in
      switch type {
      case "response.output_audio.delta":
        guard let delta = event["delta"] as? String, let chunk = Data(base64Encoded: delta),
              pcm.count + chunk.count <= maximumPCMBytes else { throw Failure.output }
        pcm.append(chunk)
        return nil
      case "response.done":
        let response = event["response"] as? [String: Any]
        guard response?["status"] as? String == "completed", !pcm.isEmpty, pcm.count.isMultiple(of: 2)
        else { throw Failure.output }
        return wave(pcm)
      default:
        return nil
      }
    }
  }

  /// Streams the Ukrainian translation sentence by sentence; a sentence is yielded only once it is
  /// complete, and an unfinished tail is dropped when the response fails. Ending the iteration
  /// (Stop, a new reading) cancels the request.
  static func translation(of text: String) -> AsyncThrowingStream<String, Error> {
    // The key is in memory by now; a translation never asks for it.
    AsyncThrowingStream { continuation in
      let task = Task {
        do {
          guard fitsLimit(text) else { throw Failure.tooLong }
          var splitter = SentenceSplitter()
          var yielded = false
          try await exchange(OpenAITranslation.request(for: text), quiet: true) { type, event -> Void? in
            switch type {
            // The GA name, plus the beta one; neither is exercised by a live request in tests.
            case "response.output_text.delta", "response.text.delta":
              guard let delta = event["delta"] as? String else { throw Failure.translation }
              for sentence in splitter.append(delta) {
                yielded = true
                continuation.yield(sentence)
              }
              return nil
            case "response.done":
              let response = event["response"] as? [String: Any]
              guard response?["status"] as? String == "completed" else { throw Failure.translation }
              for sentence in splitter.finish() {
                yielded = true
                continuation.yield(sentence)
              }
              guard yielded else { throw Failure.translation }
              return ()
            default:
              return nil
            }
          }
          continuation.finish()
        } catch Failure.unavailable, Failure.output {
          continuation.finish(throwing: Failure.translation)
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  /// One Realtime request: sends `payload`, passes each server event to `handle` until it returns a result.
  private static func exchange<Output>(
    _ payload: [String: Any],
    quiet: Bool = false,
    handle: (String?, [String: Any]) throws -> Output?
  ) async throws -> Output {
    var request = URLRequest(url: URL(string: "wss://api.openai.com/v1/realtime?model=gpt-realtime-2.1-mini")!)
    let secret = try await key.value(interactive: !quiet)
    // Stop may have been chosen while Keychain was asking. Then nothing is sent.
    try Task.checkCancellation()
    request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
    let session = URLSession(configuration: .ephemeral)
    let socket = session.webSocketTask(with: request)
    defer {
      socket.cancel(with: .goingAway, reason: nil)
      session.invalidateAndCancel()
    }
    let timeout = Task {
      try await Task.sleep(for: .seconds(60))
      socket.cancel(with: .goingAway, reason: nil)
    }
    defer { timeout.cancel() }
    socket.resume()
    return try await withTaskCancellationHandler {
      do {
        try await send(payload, over: socket)
        while true {
          try Task.checkCancellation()
          let message = try await socket.receive()
          let data: Data
          switch message {
          case .string(let value): data = Data(value.utf8)
          case .data(let value): data = value
          @unknown default: throw Failure.output
          }
          guard let event = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.output
          }
          let type = event["type"] as? String
          if type == "error" { throw Failure.authorization }
          if let output = try handle(type, event) { return output }
        }
      } catch let error as Failure {
        throw error
      } catch {
        try Task.checkCancellation()
        if let result = socket.response as? HTTPURLResponse, [401, 403, 429].contains(result.statusCode) {
          throw Failure.authorization
        }
        throw Failure.unavailable
      }
    } onCancel: {
      socket.cancel(with: .goingAway, reason: nil)
    }
  }

  private static func send(_ payload: [String: Any], over socket: URLSessionWebSocketTask) async throws {
    let data = try JSONSerialization.data(withJSONObject: payload)
    try await socket.send(.string(String(decoding: data, as: UTF8.self)))
  }

  static func wave(_ pcm: Data) -> Data {
    var result = Data("RIFF".utf8)
    func append<T: FixedWidthInteger>(_ value: T) {
      var littleEndian = value.littleEndian
      withUnsafeBytes(of: &littleEndian) { result.append(contentsOf: $0) }
    }
    append(UInt32(36 + pcm.count))
    result.append(Data("WAVEfmt ".utf8))
    append(UInt32(16))
    append(UInt16(1)) // PCM
    append(UInt16(1)) // mono
    append(UInt32(24_000))
    append(UInt32(48_000))
    append(UInt16(2))
    append(UInt16(16))
    result.append(Data("data".utf8))
    append(UInt32(pcm.count))
    result.append(pcm)
    return result
  }
}
