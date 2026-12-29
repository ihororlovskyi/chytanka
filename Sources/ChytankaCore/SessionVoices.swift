import Foundation

/// A voice of its own for each agent session, so that sessions can be told apart by ear.
public struct SessionVoices {
  private let defaults: UserDefaults
  private let enabledKey = "chytanka.sessionVoices.enabled"
  private let voicesKey = "chytanka.sessionVoices"
  private static let limit = 100

  public init(in defaults: UserDefaults) {
    self.defaults = defaults
  }

  public var isEnabled: Bool {
    get { defaults.bool(forKey: enabledKey) }
    nonmutating set { defaults.set(newValue, forKey: enabledKey) }
  }

  /// The voice this session already has, or a random one that no remembered session has. When
  /// every voice is taken, the one unheard for the longest time. Nil without any voice.
  /// `keeps` tells whether a voice that is not ready now still belongs to the session that has it.
  public func voice(for session: String, among available: [String], keeps: (String) -> Bool = { _ in false }) -> String? {
    // Pairs of session and voice, the last heard at the end.
    var known = (defaults.array(forKey: voicesKey) as? [[String]] ?? []).filter { $0.count == 2 }
    let own = known.firstIndex { $0[0] == session }.map { known.remove(at: $0)[1] }
    let taken = known.map { $0[1] }
    let voice = own.flatMap { available.contains($0) || keeps($0) ? $0 : nil }
      ?? available.filter { !taken.contains($0) }.randomElement()
      ?? available.min { (taken.lastIndex(of: $0) ?? 0) < (taken.lastIndex(of: $1) ?? 0) }
    guard let voice else { return nil }
    defaults.set(Array((known + [[session, voice]]).suffix(Self.limit)), forKey: voicesKey)
    return voice
  }

  /// The session has ended, so its voice is free for another one.
  public func end(_ session: String) {
    let known = defaults.array(forKey: voicesKey) as? [[String]] ?? []
    defaults.set(known.filter { $0.first != session }, forKey: voicesKey)
  }
}
