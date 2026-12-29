import AppKit
import ChytankaCore

/// One window with two tabs, General and Voices. Agent Summaries is a second screen of General.
@MainActor
final class SettingsWindow: NSWindow, NSToolbarDelegate {
  enum Page { case main, agents, voices }

  struct AgentControls {
    let read: NSButton
    let voice: NSPopUpButton
    let manage: NSButton
  }

  let enabled = SettingsWindow.checkbox(String(localized: "Enabled"))
  let login = SettingsWindow.checkbox(String(localized: "Launch at Login"))
  let loginLabel = NSTextField(labelWithString: String(localized: "Launch at Login"))
  let voice = NSPopUpButton(frame: .zero, pullsDown: false)
  let speed = NSSlider(value: 0, minValue: 0, maxValue: Double(ReadingSpeed.allCases.count - 1), target: nil, action: nil)
  let speedValue = NSTextField(labelWithString: "")
  let translation = SettingsWindow.checkbox(String(localized: "Translate English Selections"))
  let summaries = NSSwitch()
  let agentsRow = SettingsLinkRow(title: String(localized: "Agents & Voices"),
                                  subtitle: SummaryAgent.allCases.map(\.name).joined(separator: ", "))
  let sessionVoices = SettingsWindow.checkbox(String(localized: "Random Voice for Each Session"))
  let agents: [SummaryAgent: AgentControls]
  let keyNotice = NSTextField(wrappingLabelWithString: "")
  let allowKey = NSButton(title: String(localized: "Allow Access…"), target: nil, action: nil)
  private lazy var keyRow = NSStackView(views: [keyNotice, allowKey])
  let summariesUnavailable = NSTextField(labelWithString: String(localized: "Summary playback unavailable"))
  let back = NSButton(image: NSImage(systemSymbolName: "chevron.left", accessibilityDescription: nil) ?? NSImage(),
                      target: nil, action: nil)

  private let backAccessory = NSTitlebarAccessoryViewController()
  private lazy var mainScreen = makeMainScreen()
  private lazy var agentsScreen = makeAgentsScreen()
  let voicesPane = VoicesPane(width: SettingsWindow.width)
  private(set) var page = Page.main
  var showsAgents: Bool { page == .agents }
  /// Called when the Voices tab opens.
  var onShowVoices: (() -> Void)?

  private static let generalTab = NSToolbarItem.Identifier("general"), voicesTab = NSToolbarItem.Identifier("voices")

  private static let width: CGFloat = 440
  private static let controlWidth: CGFloat = 215

  init() {
    agents = Dictionary(uniqueKeysWithValues: SummaryAgent.allCases.map { agent in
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

    voice.setAccessibilityLabel(String(localized: "Voice"))
    speed.setAccessibilityLabel(String(localized: "Reading Speed"))
    speed.numberOfTickMarks = ReadingSpeed.allCases.count
    speed.allowsTickMarkValuesOnly = true
    speed.tickMarkPosition = .below
    speedValue.alignment = .right
    speedValue.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    speedValue.setAccessibilityElement(false)
    summaries.setAccessibilityLabel(String(localized: "Agent Summaries"))
    agentsRow.button.target = self
    agentsRow.button.action = #selector(openAgents)

    back.isBordered = false
    back.target = self
    back.action = #selector(openMain)
    back.setAccessibilityLabel(String(localized: "Back"))
    back.toolTip = String(localized: "Back")
    back.frame = NSRect(x: 0, y: 0, width: 32, height: 28)
    backAccessory.view = back
    backAccessory.layoutAttribute = .left
    let tabs = NSToolbar(identifier: "settings")
    tabs.delegate = self
    tabs.allowsUserCustomization = false
    tabs.displayMode = .iconAndLabel
    toolbar = tabs
    toolbarStyle = .preference
    show(agents: false)
    center()
  }

  /// One quiet line under Voice while the voices of a cloud provider cannot be used.
  func show(keyAccess: CloudKey.Access, provider: CloudProvider) {
    _ = mainScreen
    switch keyAccess {
    case .denied: keyNotice.stringValue = String(format: String(localized: "%@ key needs access. Summaries use a local voice for now."), provider.name)
    case .missing: keyNotice.stringValue = String(format: String(localized: "No %@ key. Summaries use a local voice for now."), provider.name)
    case .unknown, .ready: break
    }
    keyRow.isHidden = keyAccess == .unknown || keyAccess == .ready
    // A missing key is added from the Voice list; there is nothing to allow.
    allowKey.isHidden = keyAccess != .denied
    if page == .main { show(.main) }
  }

  func select(_ value: ReadingSpeed) {
    speed.integerValue = ReadingSpeed.allCases.firstIndex(of: value) ?? 0
    speedValue.stringValue = "\(value.rawValue)%"
    speed.setAccessibilityValueDescription(speedValue.stringValue)
  }

  var selectedSpeed: ReadingSpeed { ReadingSpeed.allCases[speed.integerValue] }

  @objc private func openAgents() { show(agents: true) }
  @objc private func openMain() { show(agents: false) }

  @objc private func openVoices() { show(.voices) }

  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.generalTab, Self.voicesTab] }
  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.generalTab, Self.voicesTab] }
  func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.generalTab, Self.voicesTab] }

  func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
               willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
    let item = NSToolbarItem(itemIdentifier: identifier), general = identifier == Self.generalTab
    item.label = general ? String(localized: "General") : String(localized: "Voices")
    item.image = NSImage(systemSymbolName: general ? "gearshape" : "waveform", accessibilityDescription: nil)
    item.target = self
    item.action = general ? #selector(openMain) : #selector(openVoices)
    return item
  }

  func show(agents: Bool) { show(agents ? .agents : .main) }

  func show(_ page: Page) {
    let agents = page == .agents, opened = page == .voices && self.page != .voices
    self.page = page
    toolbar?.selectedItemIdentifier = page == .voices ? Self.voicesTab : Self.generalTab
    title = agents ? String(localized: "Agent Summaries") : String(localized: "Chytanka Settings")
    if let index = titlebarAccessoryViewControllers.firstIndex(of: backAccessory) {
      if !agents { removeTitlebarAccessoryViewController(at: index) }
    } else if agents {
      addTitlebarAccessoryViewController(backAccessory)
    }
    let content: NSView = switch page {
    case .main: mainScreen
    case .agents: agentsScreen
    case .voices: voicesPane
    }
    let top = frame.maxY
    contentView = content
    setContentSize(content.fittingSize)
    // Keep the title bar in place when the two screens differ in height.
    if isVisible { setFrameTopLeftPoint(NSPoint(x: frame.minX, y: top)) }
    if opened { onShowVoices?() }
  }

  private func makeMainScreen() -> NSView {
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
    for control in [voice, speedControls] { control.widthAnchor.constraint(equalToConstant: Self.controlWidth).isActive = true }
    return Self.screen([
      Self.section(String(localized: "General"), [
        Self.row(Self.label(String(localized: "Enabled")), enabled),
        Self.row(loginLabel, login),
      ]),
      Self.section(String(localized: "Voice"), [
        Self.row(Self.label(String(localized: "Voice")), voice),
        Self.row(Self.label(String(localized: "Reading Speed")), speedControls),
        Self.row(Self.label(String(localized: "Translate English Selections")), translation),
      ]),
      keyRow,
      Self.section(nil, [Self.row(Self.label(String(localized: "Agent Summaries"), bold: true), summaries), agentsRow]),
    ])
  }

  private func makeAgentsScreen() -> NSView {
    summariesUnavailable.textColor = .secondaryLabelColor
    summariesUnavailable.isHidden = true
    let shared = Self.section(nil, [Self.row(Self.label(String(localized: "Random Voice for Each Session")), sessionVoices)])
    let sections = SummaryAgent.allCases.compactMap { agent in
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

  static func row(_ leading: NSView, _ trailing: NSView, height: CGFloat = 44) -> NSView {
    let row = NSStackView(views: [leading, NSView(), trailing])
    row.alignment = .centerY
    row.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
    row.heightAnchor.constraint(greaterThanOrEqualToConstant: height).isActive = true
    return row
  }

  static func section(_ header: String?, _ rows: [NSView]) -> NSView {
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
    guard let header else { return card }
    let title = label(header, bold: true)
    title.textColor = .secondaryLabelColor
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

/// A row that opens another screen. The button covers the whole row, so the row is one
/// element for the mouse, the keyboard and VoiceOver.
@MainActor
final class SettingsLinkRow: NSView {
  let button = NSButton(title: "", target: nil, action: nil)
  private let title: NSTextField
  private let subtitle: NSTextField
  private let chevron = NSImageView(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil) ?? NSImage())

  init(title: String, subtitle: String) {
    self.title = NSTextField(labelWithString: title)
    self.subtitle = NSTextField(labelWithString: subtitle)
    super.init(frame: .zero)
    self.subtitle.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    let texts = NSStackView(views: [self.title, self.subtitle])
    texts.orientation = .vertical
    texts.alignment = .leading
    texts.spacing = 2
    button.isTransparent = true
    button.setAccessibilityLabel(title + ", " + subtitle)
    for view in [self.title, self.subtitle, chevron] { view.setAccessibilityElement(false) }
    for view in [texts, chevron, button] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      texts.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      texts.topAnchor.constraint(equalTo: topAnchor, constant: 9),
      texts.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
      chevron.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
      button.leadingAnchor.constraint(equalTo: leadingAnchor),
      button.trailingAnchor.constraint(equalTo: trailingAnchor),
      button.topAnchor.constraint(equalTo: topAnchor),
      button.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    isEnabled = true
  }

  required init?(coder: NSCoder) { nil }

  var isEnabled: Bool {
    get { button.isEnabled }
    set {
      button.isEnabled = newValue
      title.textColor = newValue ? .labelColor : .disabledControlTextColor
      subtitle.textColor = newValue ? .secondaryLabelColor : .disabledControlTextColor
      chevron.contentTintColor = newValue ? .secondaryLabelColor : .disabledControlTextColor
    }
  }
}

extension NSEvent {
  var isChytankaCloseShortcut: Bool {
    modifierFlags.intersection([.command, .control, .option, .shift]) == .command
      && ["w", "ц"].contains(charactersIgnoringModifiers?.lowercased() ?? "")
  }
}
