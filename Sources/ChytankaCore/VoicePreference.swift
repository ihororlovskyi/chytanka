import Foundation

public struct VoicePreference {
  private let defaults: UserDefaults
  private let key = "chytanka.voice"

  public init(in defaults: UserDefaults) {
    self.defaults = defaults
  }

  public var identifier: String? {
    get { defaults.string(forKey: key) }
    nonmutating set { defaults.set(newValue, forKey: key) }
  }

  public var cloudVoice: OpenAIVoice? { OpenAIVoice(identifier: identifier) }

  public func clearCloudSelection() {
    if cloudVoice != nil { defaults.removeObject(forKey: key) }
  }
}
