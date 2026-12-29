import Foundation
import Security

/// The API key of one cloud provider from Keychain, kept in memory after the first successful read and never logged.
///
/// A rebuilt ad-hoc app is a stranger to its own Keychain item: macOS asks for the password and
/// the read blocks until the dialog is closed. So only a read the user started may ask. An agent
/// summary reads quietly and, without the key, is read with a local voice instead.
@MainActor
final class CloudKey {
  enum Read: Sendable {
    case key(String), missing, denied
  }

  /// What the last read said.
  enum Access: Equatable {
    case unknown, ready, denied, missing
  }

  /// The argument says whether macOS may show its dialog.
  private let read: @Sendable (Bool) -> Read
  private let missing: Error, denied: Error
  /// One Keychain call at a time for all keys: switching the dialog off is a setting of the whole process.
  private static let queue = DispatchQueue(label: "chytanka.cloud-key", qos: .userInitiated)
  /// Reads of any key that may be showing a dialog.
  private static var dialogs = 0
  private var cached: String?
  /// The read that may be showing a dialog.
  private var asking: Task<Read, Never>?
  /// Grows when the key is replaced, so a read that started earlier is not kept.
  private var generation = 0
  private(set) var access = Access.unknown { didSet { if access != oldValue { onChange?() } } }
  var onChange: (() -> Void)?

  init(missing: Error = OpenAIReader.Failure.noKey, denied: Error = OpenAIReader.Failure.keyDenied,
       read: @escaping @Sendable (Bool) -> Read) {
    self.missing = missing
    self.denied = denied
    self.read = read
  }

  /// The key is in memory, so reading with it asks nothing.
  var isReady: Bool { cached != nil }

  func value(interactive: Bool) async throws -> String {
    while true {
      if let cached { return cached }
      // Never wait behind an open dialog, also of the other key.
      if !interactive && Self.dialogs > 0 { throw denied }
      let started = generation
      let result = interactive ? await (asking ?? ask()).value : await perform(interactive: false)
      // The key was replaced during the read: look again.
      if started != generation { continue }
      keep(result)
      switch result {
      case .key(let key): return key
      case .missing: throw missing
      case .denied: throw denied
      }
    }
  }

  /// The key was saved or removed in this app.
  func replace(with key: String?) {
    generation += 1
    // A read still running answers about the old key. The next caller starts its own.
    asking = nil
    cached = key
    access = key == nil ? .missing : .ready
  }

  private func keep(_ result: Read) {
    // A quiet refusal that arrives after another read succeeded changes nothing.
    guard cached == nil else { return }
    switch result {
    case .key(let key):
      cached = key
      access = .ready
    case .denied: access = .denied
    case .missing: access = .missing
    }
  }

  private func perform(interactive: Bool) async -> Read {
    let read = read
    return await withCheckedContinuation { continuation in
      Self.queue.async { continuation.resume(returning: read(interactive)) }
    }
  }

  private func ask() -> Task<Read, Never> {
    let started = generation
    Self.dialogs += 1
    let task = Task { @MainActor in
      let result = await perform(interactive: true)
      Self.dialogs -= 1
      if started == generation {
        asking = nil
        keep(result)
      }
      return result
    }
    asking = task
    return task
  }
}

/// One API key in the login keychain.
struct KeychainItem: Sendable {
  private let service: String

  init(service: String) {
    self.service = (Bundle.main.bundleIdentifier ?? "com.ihororlovskyi.chytanka") + "." + service
  }

  private var query: [String: Any] {
    [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
     kSecAttrAccount as String: "api-key"]
  }

  /// An empty key removes the item. False when Keychain refuses.
  func store(_ key: String) -> Bool {
    if key.isEmpty {
      return [errSecSuccess, errSecItemNotFound].contains(SecItemDelete(query as CFDictionary))
    }
    let value = [kSecValueData as String: Data(key.utf8)]
    let status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
    guard status == errSecItemNotFound else { return status == errSecSuccess }
    return SecItemAdd(query.merging(value) { $1 } as CFDictionary, nil) == errSecSuccess
  }

  @Sendable func read(interactive: Bool) -> CloudKey.Read {
    // The key is in the login keychain, a file-based one. This switch is what stops its
    // dialog; kSecUseAuthenticationUI works only for the data protection keychain.
    var allowed: DarwinBoolean = true
    if !interactive {
      SecKeychainGetUserInteractionAllowed(&allowed)
      guard SecKeychainSetUserInteractionAllowed(false) == errSecSuccess else { return .denied }
    }
    defer { if !interactive { SecKeychainSetUserInteractionAllowed(allowed.boolValue) } }
    var query = query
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
}
