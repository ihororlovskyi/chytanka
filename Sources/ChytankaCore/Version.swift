import Foundation

/// Compares numeric bundle versions and release tags with an optional v prefix.
public enum Version {
  /// The user-facing version, independent of the build number and update feed.
  public static func short(in info: [String: Any]?) -> String? {
    guard let value = info?["CFBundleShortVersionString"] as? String else { return nil }
    let version = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return version.isEmpty ? nil : version
  }

  /// About uses a single lowercase prefix, even for an already-prefixed bundle.
  public static func about(in info: [String: Any]?) -> String? {
    guard let version = short(in: info) else { return nil }
    let number = version.drop { $0 == "v" || $0 == "V" }
    return number.isEmpty ? nil : "v" + number
  }

  public static func isNewer(_ candidate: String, than current: String) -> Bool {
    let lhs = components(candidate)
    let rhs = components(current)
    for index in 0..<max(lhs.count, rhs.count) {
      let a = index < lhs.count ? lhs[index] : 0
      let b = index < rhs.count ? rhs[index] : 0
      if a != b { return a > b }
    }
    return false
  }

  private static func components(_ version: String) -> [Int] {
    let number = version.hasPrefix("v") ? version.dropFirst() : version[...]
    return number.split(separator: ".").map { Int($0) ?? 0 }
  }
}
