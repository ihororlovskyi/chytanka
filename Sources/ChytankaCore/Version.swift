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

  /// A release candidate `N-rcK` is older than `N`, so the stable release is offered to it.
  public static func isNewer(_ candidate: String, than current: String) -> Bool {
    let lhs = components(candidate)
    let rhs = components(current)
    for index in 0..<max(lhs.numbers.count, rhs.numbers.count) {
      let a = index < lhs.numbers.count ? lhs.numbers[index] : 0
      let b = index < rhs.numbers.count ? rhs.numbers[index] : 0
      if a != b { return a > b }
    }
    return lhs.candidate ?? .max > rhs.candidate ?? .max
  }

  /// The number of a release candidate label such as `rc1`.
  public static func candidate(_ label: String) -> Int? {
    guard label.hasPrefix("rc"), let number = Int(label.dropFirst(2)), number > 0,
          label == "rc\(number)" else { return nil }
    return number
  }

  private static func components(_ version: String) -> (numbers: [Int], candidate: Int?) {
    let number = version.hasPrefix("v") ? version.dropFirst() : version[...]
    let parts = number.split(separator: "-", maxSplits: 1)
    return ((parts.first ?? "").split(separator: ".").map { Int($0) ?? 0 },
            parts.count == 2 ? candidate(String(parts[1])) : nil)
  }
}
