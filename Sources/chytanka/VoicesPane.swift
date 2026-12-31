import AppKit

struct VoiceRow: Equatable {
  let identifier: String
  let name: String
  /// Voices with a category are shown under it, folded until the user opens it.
  var category: String?
  var included = false
  /// A voice that cannot be used now may leave the pool but not enter it.
  var isReady = true
  var isPlaying = false
}

struct VoiceGroup: Equatable {
  let title: String
  /// A short state after the title, such as Not configured.
  var status: String?
  var note: String?
  /// The title of the button under the voices, for example to set the key.
  var setup: String?
  var voices: [VoiceRow] = []
}

/// The Voices tab: the default voice, then every voice with its place in the random pool and a sample.
@MainActor
final class VoicesPane: NSView {
  struct Controls {
    let include: NSButton
    let play: NSButton
  }

  let hint = NSTextField(wrappingLabelWithString: "")
  private(set) var controls: [String: Controls] = [:]
  /// The checkbox before the title of a group or a category.
  private(set) var allButtons: [String: NSButton] = [:]
  /// The triangles of the categories.
  private(set) var foldButtons: [String: NSButton] = [:]
  private(set) var setupButtons: [String: NSButton] = [:]
  private(set) var groups: [VoiceGroup] = []
  var onInclude: (([String], Bool) -> Void)?
  var onPlay: ((String) -> Void)?
  var onSetup: ((String) -> Void)?

  private var categoryLists: [String: NSStackView] = [:]
  private var counts: [String: NSTextField] = [:]
  private let scroll = NSScrollView()
  private static let height: CGFloat = 400

  init(width: CGFloat, header: NSView) {
    super.init(frame: .zero)
    hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    hint.textColor = .secondaryLabelColor
    hint.isSelectable = false
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.automaticallyAdjustsContentInsets = false
    for view in [header, hint, scroll] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: topAnchor, constant: 18),
      header.leadingAnchor.constraint(equalTo: hint.leadingAnchor),
      header.trailingAnchor.constraint(equalTo: hint.trailingAnchor),
      hint.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),
      hint.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
      hint.widthAnchor.constraint(equalToConstant: width),
      hint.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
      scroll.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 12),
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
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
      counts[title]?.stringValue = "\(included)/\(voices.count)"
    }
  }

  /// The voices of a group or of a category.
  private func voices(under title: String) -> [VoiceRow] {
    groups.first { $0.title == title }?.voices ?? groups.flatMap(\.voices).filter { $0.category == title }
  }

  private static func layout(_ groups: [VoiceGroup]) -> [[String?]] {
    groups.map { [$0.title, $0.status, $0.note, $0.setup] + $0.voices.flatMap { [$0.identifier, $0.name, $0.category] } }
  }

  private func build() {
    controls = [:]
    allButtons = [:]
    setupButtons = [:]
    categoryLists = [:]
    counts = [:]
    // The open categories stay open when the list is built again.
    let open = Set(foldButtons.filter { $0.value.state == .on }.keys)
    foldButtons = [:]
    let place = scroll.contentView.bounds.origin
    let content = SettingsWindow.screen(groups.map(section))
    for (category, fold) in foldButtons {
      fold.state = open.contains(category) ? .on : .off
      showVoices(of: category)
    }
    let page = FlippedView()
    page.translatesAutoresizingMaskIntoConstraints = false
    content.translatesAutoresizingMaskIntoConstraints = false
    page.addSubview(content)
    scroll.documentView = page
    NSLayoutConstraint.activate([
      content.topAnchor.constraint(equalTo: page.topAnchor),
      content.bottomAnchor.constraint(equalTo: page.bottomAnchor),
      content.leadingAnchor.constraint(equalTo: page.leadingAnchor),
      content.trailingAnchor.constraint(equalTo: page.trailingAnchor),
      page.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
      page.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
    ])
    layoutSubtreeIfNeeded()
    scroll.contentView.scroll(to: place)
    scroll.reflectScrolledClipView(scroll.contentView)
  }

  private func section(_ group: VoiceGroup) -> NSView {
    var rows: [NSView] = [], categories: [(name: String, rows: [NSView])] = []
    for voice in group.voices {
      let include = NSButton(checkboxWithTitle: voice.name, target: self, action: #selector(include(_:)))
      include.toolTip = String(localized: "Include in random selection")
      include.setAccessibilityLabel(voice.name + ", " + String(localized: "Include in random selection"))
      let play = NSButton(image: NSImage(), target: self, action: #selector(play(_:)))
      play.isBordered = false
      for button in [include, play] { button.identifier = NSUserInterfaceItemIdentifier(voice.identifier) }
      controls[voice.identifier] = Controls(include: include, play: play)
      let row = SettingsWindow.row(include, play, height: 30, indent: voice.category == nil ? 0 : 38)
      guard let category = voice.category else { rows.append(row); continue }
      if categories.last?.name != category { categories.append((category, [])) }
      categories[categories.count - 1].rows.append(row)
    }
    for category in categories {
      let list = SettingsWindow.list([header(of: category.name)] + category.rows)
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
    let all = allButton(title, of: group.title)
    all.attributedTitle = NSAttributedString(string: title, attributes: [
      .font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize), .foregroundColor: NSColor.secondaryLabelColor,
    ])
    return SettingsWindow.section(titled: all, rows)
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
