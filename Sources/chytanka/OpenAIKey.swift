import Foundation

/// The OpenAI key from Keychain, kept in memory after the first successful read and never logged.
///
/// A rebuilt ad-hoc app is a stranger to its own Keychain item: macOS asks for the password and
/// the read blocks until the dialog is closed. So only a read the user started may ask. An agent
/// summary reads quietly and, without the key, is read with a local voice instead.
@MainActor
final class OpenAIKey {
  enum Read: Sendable {
    case key(String), missing, denied
  }

  /// What the last read said.
  enum Access: Equatable {
    case unknown, ready, denied, missing
  }

  /// The argument says whether macOS may show its dialog.
  private let read: @Sendable (Bool) -> Read
  /// One Keychain call at a time: switching the dialog off is a setting of the whole process.
  private let queue = DispatchQueue(label: "chytanka.openai-key", qos: .userInitiated)
  private var cached: String?
  /// The read that may be showing a dialog.
  private var asking: Task<Read, Never>?
  /// Grows when the key is replaced, so a read that started earlier is not kept.
  private var generation = 0
  private(set) var access = Access.unknown { didSet { if access != oldValue { onChange?() } } }
  var onChange: (() -> Void)?

  init(read: @escaping @Sendable (Bool) -> Read) { self.read = read }

  /// The key is in memory, so reading with it asks nothing.
  var isReady: Bool { cached != nil }

  func value(interactive: Bool) async throws -> String {
    while true {
      if let cached { return cached }
      // Never wait behind an open dialog.
      if !interactive && asking != nil { throw OpenAIReader.Failure.keyDenied }
      let started = generation
      let result = interactive ? await (asking ?? ask()).value : await perform(interactive: false)
      // The key was replaced during the read: look again.
      if started != generation { continue }
      keep(result)
      switch result {
      case .key(let key): return key
      case .missing: throw OpenAIReader.Failure.noKey
      case .denied: throw OpenAIReader.Failure.keyDenied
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
      queue.async { continuation.resume(returning: read(interactive)) }
    }
  }

  private func ask() -> Task<Read, Never> {
    let started = generation
    let task = Task { @MainActor in
      let result = await perform(interactive: true)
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
