import AppKit
import ChytankaCore

@MainActor
final class SettingsWindow: NSWindow {
  let speed = NSPopUpButton(frame: .zero, pullsDown: false)
  let translation = NSButton(checkboxWithTitle: String(localized: "Translate English Selections"), target: nil, action: nil)
  let login = NSButton(checkboxWithTitle: String(localized: "Launch at Login"), target: nil, action: nil)

  init(includeLogin: Bool) {
    super.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
    title = String(localized: "Settings")
    isReleasedWhenClosed = false
    collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

    let label = NSTextField(labelWithString: String(localized: "Reading Speed"))
    speed.setAccessibilityLabel(label.stringValue)
    for value in ReadingSpeed.allCases {
      speed.addItem(withTitle: value == .normal
        ? String(localized: "100% (Normal)") : value.rawValue.formatted(.number) + "%")
      speed.lastItem?.tag = value.rawValue
    }
    let row = NSStackView(views: [label, NSView(), speed])
    row.alignment = .centerY
    let stack = NSStackView(views: [row, translation])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 14
    if includeLogin { stack.addArrangedSubview(login) }

    let content = NSView()
    contentView = content
    stack.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(stack)
    // Reserve space for the longer pending-approval label in both languages.
    let approval = NSButton(checkboxWithTitle: String(localized: "Launch at Login - Approval Required"),
                            target: nil, action: nil)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
      stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 22),
      stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -22),
      row.widthAnchor.constraint(equalTo: stack.widthAnchor),
      stack.widthAnchor.constraint(greaterThanOrEqualToConstant: max(300, approval.fittingSize.width)),
    ])
    setContentSize(content.fittingSize)
    center()
  }

  // This menu-bar app has no main Window menu to handle Command-W.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.isChytankaCloseShortcut {
      performClose(nil)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}

extension NSEvent {
  var isChytankaCloseShortcut: Bool {
    modifierFlags.intersection([.command, .control, .option, .shift]) == .command
      && ["w", "ц"].contains(charactersIgnoringModifiers?.lowercased() ?? "")
  }
}
