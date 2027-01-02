import AppKit
import ChytankaCore

/// One window with five tabs: General, Voices, Agents, API and Log.
@MainActor
final class SettingsWindow: NSWindow, NSToolbarDelegate, NSTextFieldDelegate {
  enum Page: String, CaseIterable { case general, voices, agents, api, log }

  struct AgentControls {
    let read: NSButton
    let voice: NSPopUpButton
    let manage: NSButton
  }

  /// The key of a cloud provider on the API tab.
  struct KeyControls {
    /// Takes a new key. A stored one is never loaded back: dots only say that it is there.
    let field: NSSecureTextField
    let allowed: NSTextField
    /// Shown while access is denied. A click asks macOS for the access.
    let allow: NSButton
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
  let keys: [CloudProvider: KeyControls]
  let keysNote = NSTextField(wrappingLabelWithString: "")
  /// The first item is the title, then one item for each provider.
  let removeKey = NSPopUpButton(frame: .zero, pullsDown: true)
  private(set) lazy var cancelKeys = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(discardKeys))
  let saveKeys = NSButton(title: String(localized: "Save"), target: nil, action: nil)
  let keyNotice = NSTextField(wrappingLabelWithString: "")
  let voiceUnavailable = NSTextField(labelWithString: String(localized: "Selected voice unavailable"))
  let summariesUnavailable = NSTextField(labelWithString: String(localized: "Summary playback unavailable"))
  let connectionsNote = NSTextField(wrappingLabelWithString: "")

  private lazy var generalScreen = makeGeneralScreen()
  private lazy var agentsScreen = makeAgentsScreen()
  private lazy var apiScreen = makeAPIScreen()
  private(set) lazy var voicesPane = VoicesPane(header: makeVoiceHeader())
  private(set) lazy var logPane = LogPane(width: SettingsWindow.width)
  private(set) var page = Page.general
  /// Called when a tab opens that depends on the keys: Voices or API.
  var onShowKeys: (() -> Void)?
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
    keys = Dictionary(uniqueKeysWithValues: CloudProvider.allCases.enumerated().map { index, provider in
      let field = NSSecureTextField()
      field.cell?.sendsActionOnEndEditing = false
      field.setAccessibilityLabel(String(format: String(localized: "%@ API Key"), provider.name))
      let allowed = NSTextField(labelWithString: String(localized: "Access allowed"))
      let allow = NSButton(title: String(localized: "Access needs allow"), target: nil, action: nil)
      allow.isBordered = false
      allow.contentTintColor = .linkColor
      allow.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
      allow.setAccessibilityLabel(provider.name + ", " + allow.title)
      allowed.font = allow.font
      allowed.textColor = .secondaryLabelColor
      allowed.setAccessibilityLabel(provider.name + ", " + allowed.stringValue)
      allow.tag = index
      return (provider, KeyControls(field: field, allowed: allowed, allow: allow))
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
    for controls in keys.values { controls.field.delegate = self }
    removeKey.addItem(withTitle: String(localized: "Remove Key"))
    for (index, provider) in CloudProvider.allCases.enumerated() {
      removeKey.addItem(withTitle: provider.name)
      removeKey.lastItem?.tag = index
    }
    cancelKeys.keyEquivalent = "\u{1b}"
    discardKeys()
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
    case .denied: keyNotice.stringValue = String(format: String(localized: "%@ key needs access. Allow it in API. Summaries use a local voice for now."), provider.name)
    case .missing: keyNotice.stringValue = String(format: String(localized: "No %@ key. Add it in API. Summaries use a local voice for now."), provider.name)
    case .unknown, .ready: break
    }
    keyNotice.isHidden = keyAccess == .unknown || keyAccess == .ready
  }

  /// The row of the provider on the API tab.
  func show(_ access: CloudKey.Access, of provider: CloudProvider) {
    guard let controls = keys[provider] else { return }
    let isStored = access == .ready || access == .denied
    controls.field.placeholderString = isStored ? "••••••••••••" : ""
    controls.allowed.isHidden = access != .ready
    controls.allow.isHidden = access != .denied
    let items = removeKey.itemArray.dropFirst()
    for item in items where item.title == provider.name { item.isHidden = !isStored }
    removeKey.isEnabled = items.contains { !$0.isHidden }
  }

  /// What was typed for each provider, without the spaces around it.
  var typedKeys: [CloudProvider: String] {
    keys.mapValues { $0.field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.value.isEmpty }
  }

  /// Nothing typed stays in a field that is out of sight.
  @objc func discardKeys() {
    for controls in keys.values { controls.field.stringValue = "" }
    showKeys(error: nil)
  }

  func controlTextDidChange(_ notification: Notification) { showKeys(error: nil) }

  func showKeys(error: Error?) {
    saveKeys.isEnabled = !typedKeys.isEmpty
    cancelKeys.isEnabled = keys.values.contains { !$0.field.stringValue.isEmpty }
    let text = error?.localizedDescription ?? String(localized: "Paste the API key of a project. Keys are stored in this Mac’s Keychain.")
    guard keysNote.stringValue != text else { return }
    keysNote.stringValue = text
    keysNote.textColor = error == nil ? .secondaryLabelColor : .systemRed
    if page == .api { fit() }
  }

  func show(connectionsAvailable: Bool) {
    for controls in agents.values { controls.manage.isEnabled = connectionsAvailable }
    let text = connectionsAvailable ? String(localized: "Chytanka shows what it will change before it saves anything.")
      : String(localized: "To change a connection, turn on Agent Summaries in Agents.")
    guard connectionsNote.stringValue != text else { return }
    connectionsNote.stringValue = text
    if page == .api { fit() }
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
    case .api: (String(localized: "API"), "key")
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
    if opened && self.page == .api { discardKeys() }
    self.page = page
    toolbar?.selectedItemIdentifier = .init(page.rawValue)
    let content: NSView = switch page {
    case .general: generalScreen
    case .voices: voicesPane
    case .agents: agentsScreen
    case .api: apiScreen
    case .log: logPane
    }
    contentView = content
    fit()
    if opened && (page == .voices || page == .api) { onShowKeys?() }
    if opened && page == .log { onShowLog?() }
  }

  private func fit() {
    guard let content = contentView else { return }
    let before = frame
    setContentSize(content.fittingSize)
    // Keep the title bar in place when the tabs differ in height, unless a taller tab would go behind the Dock.
    if isVisible {
      let bottom = frame.height > before.height ? screen?.visibleFrame.minY ?? -.infinity : -.infinity
      setFrameOrigin(NSPoint(x: frame.minX, y: max(before.maxY - frame.height, bottom)))
    }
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
    keyNotice.isHidden = true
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
      keyNotice,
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
        return Self.section(agent.name, [Self.row(controls.read, controls.voice)])
      }
    }
    return Self.screen([shared] + sections + [summariesUnavailable])
  }

  /// The keys of the cloud voices and the connections of the agents.
  private func makeAPIScreen() -> NSView {
    let keyRows = CloudProvider.allCases.compactMap { provider in
      keys[provider].map { controls in
        let name = NSStackView(views: [Self.label(provider.name), controls.allowed, controls.allow])
        name.orientation = .vertical
        name.alignment = .leading
        name.spacing = 2
        controls.field.widthAnchor.constraint(equalToConstant: Self.controlWidth).isActive = true
        return Self.row(name, controls.field)
      }
    }
    let connections = SummaryAgent.connected.compactMap { agent in
      agents[agent].map { Self.row(Self.label(agent.name), $0.manage) }
    }
    return Self.screen([
      Self.section(String(localized: "Keys of Cloud Voices"), keyRows + [Self.note(keysNote)]),
      NSStackView(views: [removeKey, NSView(), cancelKeys, saveKeys]),
      Self.section(String(localized: "Agent Connections"), connections + [Self.note(connectionsNote)]),
    ])
  }

  /// A text as the last row of a card.
  private static func note(_ text: NSTextField) -> NSView {
    text.textColor = .secondaryLabelColor
    text.isSelectable = false
    text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let row = NSStackView(views: [text])
    row.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
    return row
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
