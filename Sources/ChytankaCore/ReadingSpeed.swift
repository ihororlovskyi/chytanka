import Foundation

public enum ReadingSpeed: Int, CaseIterable {
  case slow = 75
  case normal = 100
  case fast = 125

  public var multiplier: Float { Float(rawValue) / 100 }

  private static let key = "chytanka.speed"

  public static func current(in defaults: UserDefaults) -> ReadingSpeed {
    saved(in: defaults, forKey: key) ?? .normal
  }

  public func save(in defaults: UserDefaults) {
    defaults.set(rawValue, forKey: Self.key)
  }

  public static func migrate(in defaults: UserDefaults, preferMarin: Bool) {
    guard defaults.object(forKey: key) == nil else { return }
    let previousKeys = preferMarin
      ? ["chytanka.speed.marin", "chytanka.speed.lesya"]
      : ["chytanka.speed.lesya", "chytanka.speed.marin"]
    for previousKey in previousKeys {
      if let speed = saved(in: defaults, forKey: previousKey) {
        speed.save(in: defaults)
        return
      }
    }
  }

  /// Up to v0.0.12 there were also 85, 115 and 130 %. The saved number stays as it is until the user moves the slider,
  /// so an older version still finds it after a rollback.
  private static func saved(in defaults: UserDefaults, forKey key: String) -> ReadingSpeed? {
    switch defaults.integer(forKey: key) {
    case 85: .slow
    case 115, 130: .fast
    case let value: ReadingSpeed(rawValue: value)
    }
  }
}
