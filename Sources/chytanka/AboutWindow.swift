import AppKit
import ChytankaCore

/// Its own window instead of the standard panel, so that the update row can open Check for Updates.
@MainActor
final class AboutWindow: NSWindow {
  private static let repository = "https://github.com/ihororlovskyi/chytanka"
  static let links = [
    (String(localized: "Release Notes"), repository + "/releases"),
    ("GitHub", repository),
    (String(localized: "Report an Issue"), repository + "/issues/new"),
  ]

  var showUpdates: () -> Void = {}
  private let open: (URL) -> Void
  private(set) lazy var update = Self.link("", self, #selector(openUpdates), bold: true)
  private(set) var linkButtons: [NSButton] = []
  private let stack = NSStackView()

  init(name: String, info: [String: Any], icon: NSImage? = nil,
       open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
    self.open = open
    super.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
    title = String(format: String(localized: "About %@"), name)
    isReleasedWhenClosed = false
    collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

    let image = NSImageView(image: icon ?? NSApp.applicationIconImage)
    image.imageScaling = .scaleProportionallyUpOrDown
    image.setAccessibilityElement(false)
    linkButtons = Self.links.enumerated().map { index, entry in
      let button = Self.link(entry.0, self, #selector(openLink(_:)))
      button.tag = index
      return button
    }
    var row: [NSView] = []
    for button in linkButtons {
      if !row.isEmpty { row.append(Self.text("·", .secondaryLabelColor)) }
      row.append(button)
    }
    let links = NSStackView(views: row)
    links.spacing = 5

    let heading = Self.text(name, .labelColor, .boldSystemFont(ofSize: 20))
    var views: [NSView] = [image, heading]
    if let version = AboutInfo.versionLine(info: info) {
      views.append(Self.text(version, .labelColor, .systemFont(ofSize: 13, weight: .medium), selectable: true))
    }
    if let date = AboutInfo.dateLine(info: info) { views.append(Self.text(date, .secondaryLabelColor)) }
    views += [update, links, Self.text(String(localized: "MIT License"), .secondaryLabelColor),
              Self.text("© 2026 Ihor Orlovskyi", .secondaryLabelColor)]
    for view in views { stack.addArrangedSubview(view) }
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 6
    stack.setCustomSpacing(12, after: image)
    stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 18, right: 24)
    NSLayoutConstraint.activate([
      image.widthAnchor.constraint(equalToConstant: 96), image.heightAnchor.constraint(equalToConstant: 96),
      stack.widthAnchor.constraint(greaterThanOrEqualToConstant: 340),
    ])
    contentView = stack
    offer(nil)
    center()
  }

  /// One row, only while the last manual check found a newer version.
  func offer(_ version: String?) {
    update.isHidden = version == nil
    if let version {
      Self.style(update, String(format: String(localized: "Update available %@"), version), bold: true)
    }
    let top = frame.maxY
    setContentSize(stack.fittingSize)
    if isVisible { setFrameTopLeftPoint(NSPoint(x: frame.minX, y: top)) }
  }

  @objc private func openUpdates() { showUpdates() }

  @objc private func openLink(_ sender: NSButton) {
    if let url = URL(string: Self.links[sender.tag].1) { open(url) }
  }

  private static func text(_ string: String, _ color: NSColor, _ font: NSFont = .systemFont(ofSize: 11),
                           selectable: Bool = false) -> NSTextField {
    let field = NSTextField(labelWithString: string)
    field.textColor = color
    field.font = font
    field.isSelectable = selectable
    return field
  }

  private static func link(_ title: String, _ target: AnyObject, _ action: Selector, bold: Bool = false) -> NSButton {
    let button = NSButton(title: title, target: target, action: action)
    button.isBordered = false
    style(button, title, bold: bold)
    return button
  }

  private static func style(_ button: NSButton, _ title: String, bold: Bool) {
    button.attributedTitle = NSAttributedString(string: title, attributes: [
      .foregroundColor: NSColor.linkColor, .font: NSFont.systemFont(ofSize: 12, weight: bold ? .semibold : .regular),
    ])
  }

  // This menu-bar app has no main Window menu to handle Command-W.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.isChytankaCloseShortcut {
      performClose(nil)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  override func cancelOperation(_ sender: Any?) { performClose(sender) }
}
