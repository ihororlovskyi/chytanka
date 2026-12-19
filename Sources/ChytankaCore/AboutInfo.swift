import Foundation

public enum AboutInfo {
  public static let buildDateKey = "ChytankaBuildDate"
  /// Set only by the distributor after confirming the publication date.
  public static let distributionDateKey = "ChytankaDistributionDate"

  public static func dateLine(info: [String: Any], locale: Locale) -> String? {
    let parser = DateFormatter()
    parser.locale = Locale(identifier: "en_US_POSIX")
    parser.calendar = Calendar(identifier: .gregorian)
    parser.timeZone = TimeZone(secondsFromGMT: 0)
    parser.dateFormat = "yyyy-MM-dd"
    parser.isLenient = false
    func parse(_ key: String) -> Date? {
      guard let text = info[key] as? String, let date = parser.date(from: text),
            parser.string(from: date) == text else { return nil }
      return date
    }

    let ukrainian = locale.language.languageCode?.identifier == "uk"
    let label: String
    let date: Date
    if let released = parse(distributionDateKey) {
      label = ukrainian ? "Випущено" : "Released"
      date = released
    } else if let built = parse(buildDateKey) {
      label = ukrainian ? "Зібрано" : "Built"
      date = built
    } else {
      return nil
    }

    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateStyle = .long
    return label + " " + formatter.string(from: date)
  }
}
