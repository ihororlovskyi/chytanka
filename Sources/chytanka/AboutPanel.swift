import AppKit
import ChytankaCore

enum AboutPanel {
  @MainActor
  static func options(name: String, info: [String: Any], locale: Locale, repository: URL,
                      credit: String) -> [NSApplication.AboutPanelOptionKey: Any] {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    paragraph.lineSpacing = 3
    let style: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 11), .paragraphStyle: paragraph,
    ]
    let credits = NSMutableAttributedString()
    if let date = AboutInfo.dateLine(info: info, locale: locale) {
      credits.append(NSAttributedString(string: date + "\n", attributes: style))
    }
    var link = style
    link[.link] = repository
    credits.append(NSAttributedString(string: "GitHub", attributes: link))
    credits.append(NSAttributedString(string: "\n" + credit, attributes: style))
    return [
      .applicationName: name, .applicationVersion: Version.about(in: info) ?? "",
      .version: "", .credits: credits,
    ]
  }
}
