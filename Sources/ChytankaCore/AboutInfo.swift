import Foundation

/// What the build stamped into Info.plist. A missing or malformed key hides its part.
public enum AboutInfo {
  public static let prereleaseKey = "AppPrerelease"
  public static let commitKey = "AppCommit"
  public static let buildDateKey = "AppBuildDate"

  /// `0.0.11`, or `0.0.11-rc1` for a release candidate.
  public static func version(in info: [String: Any]) -> String? {
    guard let number = Version.about(in: info)?.dropFirst() else { return nil }
    guard let prerelease = info[prereleaseKey] as? String, Version.candidate(prerelease) != nil
    else { return String(number) }
    return number + "-" + prerelease
  }

  public static func versionLine(info: [String: Any]) -> String? {
    guard let version = version(in: info).map({ "v" + $0 }) else { return nil }
    guard let commit = info[commitKey] as? String, (7...40).contains(commit.count),
          commit.allSatisfy(\.isHexDigit) else { return String(localized: "Version \(version)") }
    return String(localized: "Version \(version + " (" + commit + ")")")
  }

  /// The date follows the language of the app, like the words around it.
  public static func dateLine(info: [String: Any],
                              locale: Locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")) -> String? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyy-MM-dd"
    formatter.isLenient = false
    guard let text = info[buildDateKey] as? String, let date = formatter.date(from: text),
          formatter.string(from: date) == text else { return nil }
    formatter.locale = locale
    formatter.dateFormat = "dd MMM yyyy"
    return String(localized: "Released \(formatter.string(from: date))")
  }
}
