import AppKit

struct VoiceRow: Equatable {
  let identifier: String
  let name: String
  /// Voices with a category are shown under it, folded until the user opens it.
  var category: String?
  var included = false
  /// A voice that cannot be used now may leave the pool but not enter it.
  var isReady = true
  /// Reads everything that has no voice of its own. It does not depend on the pool.
  var isDefault = false
  var isPlaying = false
}

struct VoiceGroup: Equatable {
  let title: String
  /// A short state after the title, such as Not configured.
  var status: String?
  var note: String?
  /// Only a cloud provider has a key. Its button and state stand at the right of the title.
  var key: CloudKey.Access?
  /// The title of the button under the voices.
  var setup: String?
  var voices: [VoiceRow] = []
}

/// The Voices tab in one scroll: the reading speed, then every voice with its place in the random pool, the star of
/// the default voice and a sample.
@MainActor
final class VoicesPane: NSView {
  struct Controls {
    let include: NSButton
    let star: NSButton
    let play: NSButton
  }

  let hint = NSTextField(wrappingLabelWithString: "")
  private(set) var controls: [String: Controls] = [:]
  /// The checkbox before the title of a group or a category.
  private(set) var allButtons: [String: NSButton] = [:]
  /// The triangles of the categories.
  private(set) var foldButtons: [String: NSButton] = [:]
  private(set) var setupButtons: [String: NSButton] = [:]
  /// Add Key or Edit of each cloud provider.
  private(set) var keyButtons: [String: NSButton] = [:]
  /// The state of the key. While access is denied a click on it asks macOS for the access.
  private(set) var accessButtons: [String: NSButton] = [:]
  private(set) var groups: [VoiceGroup] = []
  var onInclude: (([String], Bool) -> Void)?
  var onStar: ((String) -> Void)?
  var onPlay: ((String) -> Void)?
  var onSetup: ((String) -> Void)?
  var onKey: ((String) -> Void)?
  var onAllow: ((String) -> Void)?

  private var categoryLists: [String: NSStackView] = [:]
  private var counts: [String: NSTextField] = [:]
  let scroll = NSScrollView()
  private let list = NSStackView()
  private let width: CGFloat
  /// With the title bar and the tabs it fits a screen of 1024 × 768 with the Dock.
  private static let height: CGFloat = 520

  init(width: CGFloat, header: NSView) {
    self.width = width
    super.init(frame: .zero)
    hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    hint.textColor = .secondaryLabelColor
    hint.isSelectable = false
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.automaticallyAdjustsContentInsets = false
    list.orientation = .vertical
    list.alignment = .leading
    list.spacing = 16
    let content = SettingsWindow.screen([header, hint, list]), page = FlippedView()
    for (view, parent) in [(scroll, self), (content, page)] {
      view.translatesAutoresizingMaskIntoConstraints = false
      parent.addSubview(view)
      NSLayoutConstraint.activate([
        view.topAnchor.constraint(equalTo: parent.topAnchor),
        view.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        view.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
        view.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
      ])
    }
    page.translatesAutoresizingMaskIntoConstraints = false
    scroll.documentView = page
    NSLayoutConstraint.activate([
      page.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
      page.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
      scroll.widthAnchor.constraint(equalTo: page.widthAnchor),
      scroll.heightAnchor.constraint(equalToConstant: Self.height),
    ])
  }

  required init?(coder: NSCoder) { nil }

  func show(_ groups: [VoiceGroup], hint text: String) {
    hint.stringValue = text
    // The same rows only change their state, so the list keeps its place and the keyboard focus.
    // The state is always set again: a declined choice has already moved the checkbox.
    let sameRows = Self.layout(groups) == Self.layout(self.groups)
    self.groups = groups
    if !sameRows { build() }
    for voice in groups.flatMap(\.voices) {
      guard let row = controls[voice.identifier] else { continue }
      row.include.state = voice.included ? .on : .off
      row.include.isEnabled = voice.isReady || voice.included
      row.star.state = voice.isDefault ? .on : .off
      row.star.contentTintColor = voice.isDefault ? .controlAccentColor : .tertiaryLabelColor
      row.play.isEnabled = voice.isReady
      let action = voice.isPlaying ? String(localized: "Stop Sample") : String(localized: "Play Sample")
      row.play.image = NSImage(systemSymbolName: voice.isPlaying ? "stop.fill" : "play.fill", accessibilityDescription: nil)
      row.play.toolTip = action
      row.play.setAccessibilityLabel(voice.name + ", " + action)
    }
    for (title, all) in allButtons {
      let voices = voices(under: title), included = voices.filter(\.included).count
      all.state = included == 0 ? .off : (included == voices.count ? .on : .mixed)
      all.isEnabled = included > 0 || voices.contains(where: \.isReady)
      // A folded category must not hide which voice is the default one.
      let isDefault = voices.contains(where: \.isDefault)
      counts[title]?.stringValue = (isDefault ? "★ " : "") + "\(included)/\(voices.count)"
      counts[title]?.toolTip = isDefault ? String(localized: "Default Voice") : nil
    }
  }

  /// The voices of a group or of a category.
  private func voices(under title: String) -> [VoiceRow] {
    groups.first { $0.title == title }?.voices ?? groups.flatMap(\.voices).filter { $0.category == title }
  }

  private static func layout(_ groups: [VoiceGroup]) -> [[String?]] {
    groups.map { [$0.title, $0.status, $0.note, $0.setup, $0.key.map { "\($0)" }] + $0.voices.flatMap { [$0.identifier, $0.name, $0.category] } }
  }

  private func build() {
    controls = [:]
    allButtons = [:]
    setupButtons = [:]
    keyButtons = [:]
    accessButtons = [:]
    categoryLists = [:]
    counts = [:]
    // The open categories stay open when the list is built again. The first time it is the one of the default voice.
    let open = foldButtons.isEmpty ? Set(groups.flatMap(\.voices).filter(\.isDefault).compactMap(\.category))
      : Set(foldButtons.filter { $0.value.state == .on }.keys)
    foldButtons = [:]
    let place = scroll.contentView.bounds.origin
    for view in list.arrangedSubviews { view.removeFromSuperview() }
    for section in groups.map(section) {
      list.addArrangedSubview(section)
      section.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
    }
    for (category, fold) in foldButtons {
      fold.state = open.contains(category) ? .on : .off
      showVoices(of: category)
    }
    layoutSubtreeIfNeeded()
    scroll.contentView.scroll(to: place)
    scroll.reflectScrolledClipView(scroll.contentView)
  }

  private func section(_ group: VoiceGroup) -> NSView {
    var cells: [NSView] = [], categories: [(name: String, cells: [NSView])] = []
    for voice in group.voices {
      let include = NSButton(checkboxWithTitle: voice.name, target: self, action: #selector(include(_:)))
      // A long name is cut in its half of the row and stays whole in the tooltip.
      include.lineBreakMode = .byTruncatingTail
      include.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      include.toolTip = voice.name + "\n" + String(localized: "Include in random selection")
      include.setAccessibilityLabel(voice.name + ", " + String(localized: "Include in random selection"))
      let play = NSButton(image: NSImage(), target: self, action: #selector(play(_:)))
      play.isBordered = false
      let star = NSButton(image: NSImage(systemSymbolName: "star", accessibilityDescription: nil) ?? NSImage(),
                          target: self, action: #selector(star(_:)))
      star.setButtonType(.toggle)
      star.alternateImage = NSImage(systemSymbolName: "star.fill", accessibilityDescription: nil)
      star.isBordered = false
      star.toolTip = String(localized: "Default Voice")
      star.setAccessibilityRole(.radioButton)
      star.setAccessibilityLabel(voice.name + ", " + String(localized: "Default Voice"))
      for button in [include, star, play] { button.identifier = NSUserInterfaceItemIdentifier(voice.identifier) }
      for button in [star, play] { button.widthAnchor.constraint(equalToConstant: 18).isActive = true }
      controls[voice.identifier] = Controls(include: include, star: star, play: play)
      let cell = NSStackView(views: [include, NSView(), star, play])
      cell.spacing = 6
      guard let category = voice.category else { cells.append(cell); continue }
      if categories.last?.name != category { categories.append((category, [])) }
      categories[categories.count - 1].cells.append(cell)
    }
    var rows = Self.pairs(cells)
    for category in categories {
      let list = SettingsWindow.list([header(of: category.name)] + Self.pairs(category.cells, indent: 24))
      categoryLists[category.name] = list
      rows.append(list)
    }
    if let note = group.note {
      let label = NSTextField(wrappingLabelWithString: note)
      label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
      label.textColor = .secondaryLabelColor
      label.isSelectable = false
      label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      let row = NSStackView(views: [label])
      row.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
      rows.append(row)
    }
    if let setup = group.setup {
      let button = NSButton(title: setup, target: self, action: #selector(setUp(_:)))
      button.identifier = NSUserInterfaceItemIdentifier(group.title)
      setupButtons[group.title] = button
      rows.append(SettingsWindow.row(button, NSView(), height: 40))
    }
    let title = group.title + (group.status.map { " - " + $0 } ?? "")
    if group.voices.isEmpty { return SettingsWindow.section(title, rows) }
    return SettingsWindow.section(titled: heading(of: group, title), rows)
  }

  /// Two voices in a row.
  private static func pairs(_ cells: [NSView], indent: CGFloat = 0) -> [NSView] {
    stride(from: 0, to: cells.count, by: 2).map { index in
      let row = NSStackView(views: [cells[index], index + 1 < cells.count ? cells[index + 1] : NSView()])
      row.distribution = .fillEqually
      row.spacing = 24
      row.edgeInsets = NSEdgeInsets(top: 0, left: 14 + indent, bottom: 0, right: 14)
      row.heightAnchor.constraint(greaterThanOrEqualToConstant: 30).isActive = true
      return row
    }
  }

  private func heading(of group: VoiceGroup, _ title: String) -> NSView {
    let all = allButton(title, of: group.title)
    all.attributedTitle = NSAttributedString(string: title, attributes: [
      .font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize), .foregroundColor: NSColor.secondaryLabelColor,
    ])
    guard let access = group.key else { return all }
    let edit = NSButton(title: access == .missing ? String(localized: "Add Key") : String(localized: "Edit"),
                        target: self, action: #selector(editKey(_:)))
    // Until the first read says so, nobody knows whether there is a key.
    edit.isHidden = access == .unknown
    keyButtons[group.title] = edit
    let key = NSStackView(views: [edit])
    key.orientation = .vertical
    key.alignment = .trailing
    key.spacing = 3
    if access == .ready || access == .denied {
      let isDenied = access == .denied
      let state = NSButton(title: "", target: self, action: #selector(allow(_:)))
      state.isBordered = false
      state.attributedTitle = NSAttributedString(
        string: isDenied ? String(localized: "Access needs allow") : String(localized: "Access allowed"),
        attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                     .foregroundColor: isDenied ? NSColor.linkColor : .secondaryLabelColor])
      // Nothing to do once access is allowed: then it is only a text.
      if !isDenied {
        state.target = nil
        state.action = nil
        state.refusesFirstResponder = true
        state.setAccessibilityRole(.staticText)
      }
      accessButtons[group.title] = state
      key.addArrangedSubview(state)
    }
    for button in key.arrangedSubviews.compactMap({ $0 as? NSButton }) {
      button.identifier = NSUserInterfaceItemIdentifier(group.title)
      button.setAccessibilityLabel(group.title + ", " + button.title)
    }
    let heading = NSStackView(views: [all, NSView(), key])
    heading.alignment = .bottom
    heading.widthAnchor.constraint(equalToConstant: width).isActive = true
    return heading
  }

  private func allButton(_ title: String, of voices: String) -> NSButton {
    let all = NSButton(checkboxWithTitle: title, target: self, action: #selector(includeAll(_:)))
    all.allowsMixedState = true
    all.identifier = NSUserInterfaceItemIdentifier(voices)
    all.toolTip = String(localized: "All Voices")
    all.setAccessibilityLabel(title + ", " + String(localized: "All Voices"))
    allButtons[voices] = all
    return all
  }

  private func header(of category: String) -> NSView {
    let fold = NSButton(title: "", target: self, action: #selector(fold(_:)))
    fold.bezelStyle = .disclosure
    fold.setButtonType(.pushOnPushOff)
    fold.identifier = NSUserInterfaceItemIdentifier(category)
    fold.setAccessibilityLabel(category + ", " + String(localized: "Show Voices"))
    foldButtons[category] = fold
    let count = NSTextField(labelWithString: "")
    count.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    count.textColor = .secondaryLabelColor
    counts[category] = count
    let title = NSStackView(views: [fold, allButton(category, of: category)])
    title.spacing = 6
    return SettingsWindow.row(title, count, height: 34)
  }

  private func showVoices(of category: String) {
    let isOpen = foldButtons[category]?.state == .on
    for view in categoryLists[category]?.arrangedSubviews.dropFirst() ?? [] { view.isHidden = !isOpen }
  }

  @objc private func fold(_ sender: NSButton) {
    if let category = sender.identifier?.rawValue { showVoices(of: category) }
  }

  @objc private func include(_ sender: NSButton) {
    guard let voice = sender.identifier?.rawValue else { return }
    onInclude?([voice], sender.state == .on)
  }

  /// Checks the whole group or category, or clears it when all of it is checked.
  @objc private func includeAll(_ sender: NSButton) {
    guard let title = sender.identifier?.rawValue else { return }
    let voices = voices(under: title), include = voices.contains { !$0.included && $0.isReady }
    onInclude?(voices.filter { $0.included != include && ($0.isReady || !include) }.map(\.identifier), include)
  }

  @objc private func star(_ sender: NSButton) {
    if let voice = sender.identifier?.rawValue { onStar?(voice) }
  }

  @objc private func editKey(_ sender: NSButton) {
    if let group = sender.identifier?.rawValue { onKey?(group) }
  }

  @objc private func allow(_ sender: NSButton) {
    if let group = sender.identifier?.rawValue { onAllow?(group) }
  }

  @objc private func play(_ sender: NSButton) {
    if let voice = sender.identifier?.rawValue { onPlay?(voice) }
  }

  @objc private func setUp(_ sender: NSButton) {
    if let group = sender.identifier?.rawValue { onSetup?(group) }
  }
}

/// Starts at the top like any list. AppKit counts from the bottom.
private final class FlippedView: NSView {
  override var isFlipped: Bool { true }
}
