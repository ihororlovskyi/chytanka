import Foundation

/// Coordinates the two possible voices for a single menu Stop.
/// A cancelled request can finish late, even after another reading has begun.
@MainActor
public final class StopConfirmation {
  public static let phrase = "Зупиняюся."
  public nonisolated static let limit: Duration = .milliseconds(700)
  private var request: Task<Void, Never>?
  private var timeout: Task<Void, Never>?

  public init() {}

  /// True while the cloud phrase is still on its way.
  public var isPending: Bool { request != nil }

  public func cancel() {
    request?.cancel()
    timeout?.cancel()
    request = nil
    timeout = nil
  }

  public func start(useCloud: Bool, limit: Duration = StopConfirmation.limit,
                    fetch: @escaping (String) async throws -> Data,
                    play: @escaping (Data) throws -> Void,
                    local: @escaping (String) -> Void) {
    cancel()
    guard useCloud else { local(Self.phrase); return }
    let deadline = ContinuousClock.now + limit
    timeout = Task { [weak self] in
      try? await Task.sleep(until: deadline, clock: .continuous)
      guard let self, !Task.isCancelled else { return }
      self.cancel()
      local(Self.phrase)
    }
    request = Task { [weak self] in
      do {
        try Task.checkCancellation()
        let data = try await fetch(Self.phrase)
        guard let self, !Task.isCancelled else { return }
        self.timeout?.cancel()
        self.timeout = nil
        self.request = nil
        guard ContinuousClock.now < deadline else { local(Self.phrase); return }
        try play(data)
      } catch {
        guard let self, !Task.isCancelled else { return }
        self.cancel()
        local(Self.phrase)
      }
    }
  }

  deinit {
    request?.cancel()
    timeout?.cancel()
  }
}
