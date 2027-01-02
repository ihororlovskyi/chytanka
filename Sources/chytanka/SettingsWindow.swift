import AppKit
import ChytankaCore

/// One window with four tabs: General, Voices, Agents and Log.
@MainActor
final class SettingsWindow: NSWindow, NSToolbarDelegate {
  enum Page: String, CaseIterable { case general, voices, agents, log }

  struct AgentControls {
    let read: NSButton
    let voice: NSPopUpButton
    let manage: NSButton
  }

  let enabled = SettingsWindow.checkbox(String(localized: "Enabled"))
  let login = SettingsWindow.checkbox(String(localized: "Launch at Login"))
  let loginLabel = NSTextField(labelWithString: String(localized: "Launch at Login"))
  let speed = NSSlider(value: 0, minValue: 0, maxValue: Double(ReadingSpeed.allCases.count - 1), target: nil, action: nil)
  let speedValue = NSTextField(labelWithString: "")
  let translation = SettingsWindow.checkbox(String(localized: "Translate English Selections"))
  let summaries = NSSwitch()
  let sessionVoices = SettingsWindow.checkbox(String(localized: "Random Voice for Each Session"))
  let reviews = SettingsWindow.checkbox(String(localized: "Cross-review: Start and Results"))
  let agents: [SummaryAgent: AgentControls]
  let keyNotice = NSTextField(wrappingLabelWithString: "")
  let allowKey = NSButton(title: String(localized: "Allow Access…"), target: nil, action: nil)
  let voiceUnavailable = NSTextField(labelWithString: String(localized: "Selected voice unavailable"))
  private lazy var keyRow = NSStackView(views: [keyNotice, allowKey])
  let summariesUnavailable = NSTextField(labelWithString: String(localized: "Summary playback unavailable"))

  private lazy var generalScreen = makeGeneralScreen()
  private lazy var agentsScreen = makeAgentsScreen()
  private(set) lazy var voicesPane = VoicesPane(width: SettingsWindow.width, header: makeVoiceHeader())
  private(set) lazy var logPane = LogPane(width: SettingsWindow.width)
  private(set) var page = Page.general
  /// Called when the Voices tab opens.
  var onShowVoices: (() -> Void)?
  /// Called when the Log tab opens.
  var onShowLog: (() -> Void)?

  private static let width: CGFloat = 440
  private static let controlWidth: CGFloat = 215

  init() {
    agents = Dictionary(uniqueKeysWithValues: SummaryAgent.connected.map { agent in
      let read = NSButton(checkboxWithTitle: String(localized: "Read Summaries"), target: nil, action: nil)
      let voice = NSPopUpButton(frame: .zero, pullsDown: false)
      let manage = NSButton(title: String(localized: "Manage Connection…"), target: nil, action: nil)
      // The visible titles repeat in every group, so VoiceOver also needs the agent.
      read.setAccessibilityLabel(agent.name + ", " + read.title)
      voice.setAccessibilityLabel(agent.name + ", " + String(localized: "Voice"))
      manage.setAccessibilityLabel(agent.name + ", " + manage.title)
      for control in [read, voice, manage] as [NSControl] { control.tag = Int(agent.rawValue) }
      return (agent, AgentControls(read: read, voice: voice, manage: manage))
    })
    super.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
    isReleasedWhenClosed = false
    collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    autorecalculatesKeyViewLoop = true

    speed.setAccessibilityLabel(String(localized: "Reading Speed"))
    speed.numberOfTickMarks = ReadingSpeed.allCases.count
    speed.allowsTickMarkValuesOnly = true
    speed.tickMarkPosition = .below
    speedValue.alignment = .right
    speedValue.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    speedValue.setAccessibilityElement(false)
    summaries.setAccessibilityLabel(String(localized: "Agent Summaries"))
    summariesUnavailable.textColor = .secondaryLabelColor
    summariesUnavailable.isHidden = true
    title = String(localized: "Chytanka Settings")
    let tabs = NSToolbar(identifier: "settings")
    tabs.delegate = self
    tabs.allowsUserCustomization = false
    tabs.displayMode = .iconAndLabel
    toolbar = tabs
    toolbarStyle = .preference
    show(.general)
    center()
  }

  /// One quiet line under Reading Speed while the voices of a cloud provider cannot be used.
  func show(keyAccess: CloudKey.Access, provider: CloudProvider) {
    _ = voicesPane
    switch keyAccess {
    case .denied: keyNotice.stringValue = String(format: String(localized: "%@ key needs access. Summaries use a local voice for now."), provider.name)
    case .missing: keyNotice.stringValue = String(format: String(localized: "No %@ key. Summaries use a local voice for now."), provider.name)
    case .unknown, .ready: break
    }
    keyRow.isHidden = keyAccess == .unknown || keyAccess == .ready
    // A missing key is added beside its provider; there is nothing to allow.
    allowKey.isHidden = keyAccess != .denied
  }

  func show(summariesAvailable: Bool) {
    guard summariesUnavailable.isHidden != summariesAvailable else { return }
    summariesUnavailable.isHidden = summariesAvailable
    if page == .agents { show(.agents) }
  }

  func select(_ value: ReadingSpeed) {
    speed.integerValue = ReadingSpeed.allCases.firstIndex(of: value) ?? 0
    speedValue.stringValue = "\(value.rawValue)%"
    speed.setAccessibilityValueDescription(speedValue.stringValue)
  }

  var selectedSpeed: ReadingSpeed { ReadingSpeed.allCases[speed.integerValue] }

  @objc private func openTab(_ sender: NSToolbarItem) {
    if let page = Page(rawValue: sender.itemIdentifier.rawValue) { show(page) }
  }

  private var tabs: [NSToolbarItem.Identifier] { Page.allCases.map { .init($0.rawValue) } }
  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { tabs }
  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { tabs }
  func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { tabs }

  func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
               willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
    guard let page = Page(rawValue: identifier.rawValue) else { return nil }
    let (label, symbol) = switch page {
    case .general: (String(localized: "General"), "gearshape")
    case .voices: (String(localized: "Voices"), "waveform")
    case .agents: (String(localized: "Agents"), "terminal")
    case .log: (String(localized: "Log"), "list.bullet.rectangle")
    }
    let item = NSToolbarItem(itemIdentifier: identifier)
    item.label = label
    item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    item.target = self
    item.action = #selector(openTab(_:))
    return item
  }

  func show(_ page: Page) {
    let opened = page != self.page
    self.page = page
    toolbar?.selectedItemIdentifier = .init(page.rawValue)
    let content: NSView = switch page {
    case .general: generalScreen
    case .voices: voicesPane
    case .agents: agentsScreen
    case .log: logPane
    }
    let before = frame
    contentView = content
    setContentSize(content.fittingSize)
    // Keep the title bar in place when the tabs differ in height, unless a taller tab would go behind the Dock.
    if isVisible {
      let bottom = frame.height > before.height ? screen?.visibleFrame.minY ?? -.infinity : -.infinity
      setFrameOrigin(NSPoint(x: frame.minX, y: max(before.maxY - frame.height, bottom)))
    }
    if opened && page == .voices { onShowVoices?() }
    if opened && page == .log { onShowLog?() }
  }

  private func makeGeneralScreen() -> NSView {
    Self.screen([
      Self.section(String(localized: "General"), [
        Self.row(Self.label(String(localized: "Enabled")), enabled),
        Self.row(loginLabel, login),
        Self.row(Self.label(String(localized: "Translate English Selections")), translation),
      ]),
    ])
  }

  /// The speed of every voice, above the list of all voices.
  private func makeVoiceHeader() -> NSView {
    keyNotice.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    keyNotice.textColor = .secondaryLabelColor
    keyNotice.isSelectable = false
    keyNotice.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    keyRow.spacing = 10
    keyRow.alignment = .centerY
    keyRow.isHidden = true
    let speedControls = NSStackView(views: [speed, speedValue])
    speedControls.spacing = 10
    speedValue.widthAnchor.constraint(equalToConstant: 42).isActive = true
    speedControls.widthAnchor.constraint(equalToConstant: Self.controlWidth).isActive = true
    voiceUnavailable.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    voiceUnavailable.textColor = .secondaryLabelColor
    voiceUnavailable.isHidden = true
    let header = NSStackView(views: [
      Self.section(nil, [Self.row(Self.label(String(localized: "Reading Speed")), speedControls)]),
      voiceUnavailable,
      keyRow,
    ])
    header.orientation = .vertical
    header.alignment = .leading
    header.spacing = 12
    for view in header.arrangedSubviews { view.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true }
    return header
  }

  private func makeAgentsScreen() -> NSView {
    let shared = Self.section(nil, [
      Self.row(Self.label(String(localized: "Agent Summaries"), bold: true), summaries),
      Self.row(Self.label(String(localized: "Random Voice for Each Session")), sessionVoices),
      Self.row(Self.label(String(localized: "Cross-review: Start and Results")), reviews),
    ])
    let sections = SummaryAgent.connected.compactMap { agent in
      agents[agent].map { controls in
        controls.voice.widthAnchor.constraint(equalToConstant: Self.controlWidth).isActive = true
        return Self.section(nil, [Self.row(Self.label(agent.name, bold: true), controls.manage),
                                  Self.row(controls.read, controls.voice)])
      }
    }
    return Self.screen([shared] + sections + [summariesUnavailable])
  }

  private static func checkbox(_ name: String) -> NSButton {
    let button = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    button.setAccessibilityLabel(name)
    return button
  }

  private static func label(_ text: String, bold: Bool = false) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    if bold { label.font = .boldSystemFont(ofSize: NSFont.systemFontSize) }
    return label
  }

  static func row(_ leading: NSView, _ trailing: NSView, height: CGFloat = 44, indent: CGFloat = 0) -> NSView {
    let row = NSStackView(views: [leading, NSView(), trailing])
    row.alignment = .centerY
    row.edgeInsets = NSEdgeInsets(top: 0, left: 14 + indent, bottom: 0, right: 14)
    row.heightAnchor.constraint(greaterThanOrEqualToConstant: height).isActive = true
    return row
  }

  static func section(_ header: String?, _ rows: [NSView]) -> NSView {
    let title = header.map { label($0, bold: true) }
    title?.textColor = .secondaryLabelColor
    return section(titled: title, rows)
  }

  /// Rows with a line between each two.
  static func list(_ rows: [NSView]) -> NSStackView {
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.spacing = 0
    for (index, row) in rows.enumerated() {
      if index > 0 {
        let line = NSBox()
        line.boxType = .separator
        stack.addArrangedSubview(line)
        line.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true
      }
      stack.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    return stack
  }

  static func section(titled title: NSView?, _ rows: [NSView]) -> NSView {
    let stack = list(rows)
    let card = NSBox()
    card.boxType = .custom
    card.cornerRadius = 10
    card.borderWidth = 1
    card.borderColor = .separatorColor
    card.fillColor = NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.05) : .white
    }
    card.contentViewMargins = .zero
    let content = NSView()
    card.contentView = content
    stack.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      stack.topAnchor.constraint(equalTo: content.topAnchor),
      stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
    ])
    guard let title else { return card }
    let group = NSStackView(views: [title, card])
    group.orientation = .vertical
    group.alignment = .leading
    group.spacing = 6
    card.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
    return group
  }

  static func screen(_ sections: [NSView]) -> NSView {
    let stack = NSStackView(views: sections)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 16
    stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 20, right: 20)
    for section in sections { section.widthAnchor.constraint(equalToConstant: width).isActive = true }
    return stack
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
