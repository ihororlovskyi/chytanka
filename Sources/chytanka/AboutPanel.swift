import AppKit
import ChytankaCore

enum AboutPanel {
  @MainActor
  static func options(name: String, info: [String: Any], locale: Locale, repository: URL,
                      credit: String, creditLink: String, license: URL?) -> [NSApplication.AboutPanelOptionKey: Any] {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    paragraph.lineSpacing = 3
    let style: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 11), .paragraphStyle: paragraph,
    ]
    let credits = NSMutableAttributedString()
    // Keep the date in the native version field so both lines share AppKit's
    // version font and line spacing, with no empty version row above the credits.
    let metadata = [Version.about(in: info), AboutInfo.dateLine(info: info, locale: locale)].compactMap { $0 }
    let attribution = NSMutableAttributedString(string: credit, attributes: style)
    if let license, let range = credit.range(of: creditLink) {
      attribution.addAttribute(.link, value: license, range: NSRange(range, in: credit))
    }
    credits.append(attribution)
    credits.append(NSAttributedString(string: "\n", attributes: style))
    var link = style
    link[.link] = repository
    credits.append(NSAttributedString(string: "GitHub", attributes: link))
    return [
      .applicationName: name, .applicationVersion: metadata.joined(separator: "\n"),
      .version: "", .credits: credits,
    ]
  }
}
