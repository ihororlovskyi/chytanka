import Foundation

public struct VoicePreference {
  private let defaults: UserDefaults
  private let key = "chytanka.voice"

  public init(in defaults: UserDefaults) {
    self.defaults = defaults
  }

  public private(set) var identifier: String? {
    get { defaults.string(forKey: key) }
    nonmutating set { defaults.set(newValue, forKey: key) }
  }

  public var cloudVoice: CloudVoice? { CloudVoice(identifier: identifier) }

  private func overrideKey(_ agent: SummaryAgent) -> String { "chytanka.\(agent.argument).voice" }

  public func overrideIdentifier(for agent: SummaryAgent) -> String? {
    defaults.string(forKey: overrideKey(agent))
  }

  public func effectiveIdentifier(for agent: SummaryAgent?) -> String? {
    agent.flatMap { overrideIdentifier(for: $0) } ?? identifier
  }

  public enum SummaryVoice: Equatable {
    case local(String), cloud(CloudVoice), unavailable
  }

  public func summaryVoice(for agent: SummaryAgent, localVoices: () -> [String]) -> SummaryVoice {
    let selected = effectiveIdentifier(for: agent)
    if let cloud = CloudVoice(identifier: selected) { return .cloud(cloud) }
    let installed = localVoices()
    if let selected, installed.contains(selected) { return .local(selected) }
    // A missing explicit voice must never fall through to a cloud default.
    guard overrideIdentifier(for: agent) == nil, let first = installed.first else { return .unavailable }
    return .local(first)
  }

  /// A nil agent is the shared preference. A nil choice restores inheritance.
  @discardableResult
  public func select(_ choice: String?, for agent: SummaryAgent?,
                     consent: (CloudVoice) -> Bool) -> Bool {
    let destination = agent.map(overrideKey) ?? key
    guard defaults.string(forKey: destination) != choice else { return false }
    let next = choice ?? (agent == nil ? nil : identifier)
    if let cloud = CloudVoice(identifier: next) {
      guard consent(cloud) else { return false }
      // A modal consent dialog may let other preference changes run.
      if choice == nil && identifier != next { return false }
    }
    defaults.set(choice, forKey: destination)
    return true
  }

  /// Resolve old, separate selections before registering the hotkey or listening
  /// for agents. A mixed profile stays local unless the user accepts the offer.
  public func migrateToSharedVoice() -> CloudVoice? {
    let migrated = "chytanka.sharedVoice.migrated"
    guard !defaults.bool(forKey: migrated) else { return nil }
    let legacyKey = "chytanka.agents.voice"
    let legacy = defaults.string(forKey: legacyKey)
    let manual = cloudVoice
    let agent = CloudVoice(identifier: legacy)
    let mixed = (manual == nil) != (agent == nil)
    if manual != nil && agent == nil { identifier = legacy }
    defaults.removeObject(forKey: legacyKey)
    defaults.set(true, forKey: migrated)
    return mixed ? (manual ?? agent) : nil
  }

  /// The key of the provider was removed. An agent with a voice of its own must not fall through to a
  /// shared voice of another provider, which the user never allowed for it: it gets `local` instead, or
  /// keeps the voice that cannot speak.
  public func clearCloudSelection(of provider: CloudProvider, local: String?) {
    if cloudVoice?.provider == provider { defaults.removeObject(forKey: key) }
    for agent in SummaryAgent.allCases where CloudVoice(identifier: overrideIdentifier(for: agent))?.provider == provider {
      if cloudVoice == nil {
        defaults.removeObject(forKey: overrideKey(agent))
      } else if let local {
        defaults.set(local, forKey: overrideKey(agent))
      }
    }
  }
}
