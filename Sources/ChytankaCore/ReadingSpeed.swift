import Foundation

public enum ReadingSpeed: Int, CaseIterable {
  case slower = 75
  case slow = 85
  case normal = 100
  case fast = 115
  case faster = 130

  public var multiplier: Float { Float(rawValue) / 100 }

  private static let key = "chytanka.speed"

  public static func current(in defaults: UserDefaults) -> ReadingSpeed {
    ReadingSpeed(rawValue: defaults.integer(forKey: key)) ?? .normal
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
      if let speed = ReadingSpeed(rawValue: defaults.integer(forKey: previousKey)) {
        speed.save(in: defaults)
        return
      }
    }
  }
}
