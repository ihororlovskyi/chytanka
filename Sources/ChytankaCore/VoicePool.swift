import Foundation

/// The voices that Random Voice for Each Session may pick. Until the user changes it, the pool holds
/// every local voice, so a newly installed one joins by itself. A cloud voice is there only by choice.
public struct VoicePool {
  private let defaults: UserDefaults
  private let key = "chytanka.voicePool"

  public init(in defaults: UserDefaults) {
    self.defaults = defaults
  }

  private var chosen: [String]? { defaults.stringArray(forKey: key) }

  public func voices(among known: [String], local: [String]) -> [String] {
    let pool = Set(chosen ?? local)
    return known.filter(pool.contains)
  }

  /// Chosen by the user, whether or not the voice is on this Mac now.
  public func holds(_ identifier: String) -> Bool { chosen?.contains(identifier) == true }

  /// `local` is what an untouched pool holds: the first change must not drop the rest of it.
  public func set(_ identifier: String, included: Bool, local: [String]) {
    var pool = (chosen ?? local).filter { $0 != identifier }
    if included { pool.append(identifier) }
    defaults.set(pool, forKey: key)
  }

  /// The key of a cloud provider was removed, and with it the consent to its voices.
  public func remove(where matches: (String) -> Bool) {
    guard let chosen, chosen.contains(where: matches) else { return }
    defaults.set(chosen.filter { !matches($0) }, forKey: key)
  }
}
