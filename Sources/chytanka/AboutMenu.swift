import AppKit
import ChytankaCore

@MainActor
enum AboutMenu {
  static func make(bundle: Bundle = .main, development: Bool = false) -> NSMenuItem {
    let title = development ? String(localized: "About Chytanka - Dev", bundle: bundle)
                            : String(localized: "About Chytanka", bundle: bundle)
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    let menu = NSMenu(title: title)
    item.submenu = menu
    let info = bundle.infoDictionary ?? [:]
    let name = development ? "Chytanka - Dev" : "Chytanka"
    let heading = [name, Version.about(in: info)].compactMap { $0 }.joined(separator: " ")
    menu.addItem(.sectionHeader(title: heading))
    var details = [heading]
    let locale = Locale(identifier: bundle.preferredLocalizations.first ?? "en")
    if let date = AboutInfo.dateLine(info: info, locale: locale) {
      details.append(date)
      menu.addItem(withTitle: date, action: nil, keyEquivalent: "")
    }
    item.setAccessibilityHelp(details.joined(separator: ", "))
    menu.addItem(.separator())
    let link = menu.addItem(withTitle: String(localized: "GitHub", bundle: bundle),
                            action: #selector(Links.openRepository), keyEquivalent: "")
    link.target = Links.shared
    let credit = menu.addItem(withTitle: String(localized: "Pronunciations: CMU Pronouncing Dictionary", bundle: bundle),
                              action: nil, keyEquivalent: "")
    if let license = bundle.url(forResource: "cmudict-LICENSE", withExtension: nil) {
      credit.representedObject = license
      credit.action = #selector(Links.showLicense(_:))
      credit.target = Links.shared
    }
    if let copyright = info["NSHumanReadableCopyright"] as? String, !copyright.isEmpty {
      menu.addItem(withTitle: copyright, action: nil, keyEquivalent: "")
    }
    return item
  }

  @MainActor
  private final class Links: NSObject {
    static let shared = Links()
    @objc func openRepository() {
      NSWorkspace.shared.open(URL(string: "https://github.com/ihororlovskyi/chytanka")!)
    }

    @objc func showLicense(_ sender: NSMenuItem) {
      guard let url = sender.representedObject as? URL,
            let text = try? String(contentsOf: url, encoding: .utf8) else { return }
      let alert = NSAlert()
      alert.messageText = sender.title
      alert.informativeText = text
      NSApp.activate(ignoringOtherApps: true)
      alert.runModal()
    }
  }
}
