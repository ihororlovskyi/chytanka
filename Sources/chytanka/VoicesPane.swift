import AppKit

struct VoiceRow: Equatable {
  let identifier: String
  let name: String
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

/// The Voices tab: every voice with its place in the random pool and a sample.
@MainActor
final class VoicesPane: NSView {
  struct Controls {
    let include: NSButton
    let play: NSButton
  }

  let hint = NSTextField(wrappingLabelWithString: "")
  private(set) var controls: [String: Controls] = [:]
  /// The checkbox before the title of a group.
  private(set) var allButtons: [String: NSButton] = [:]
  private(set) var setupButtons: [String: NSButton] = [:]
  private(set) var groups: [VoiceGroup] = []
  var onInclude: (([String], Bool) -> Void)?
  var onPlay: ((String) -> Void)?
  var onSetup: ((String) -> Void)?

  private let scroll = NSScrollView()
  private static let height: CGFloat = 480

  init(width: CGFloat) {
    super.init(frame: .zero)
    hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    hint.textColor = .secondaryLabelColor
    hint.isSelectable = false
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.automaticallyAdjustsContentInsets = false
    for view in [hint, scroll] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      hint.topAnchor.constraint(equalTo: topAnchor, constant: 18),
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
    for group in groups {
      guard let all = allButtons[group.title] else { continue }
      let included = group.voices.filter(\.included).count
      all.state = included == 0 ? .off : (included == group.voices.count ? .on : .mixed)
      all.isEnabled = included > 0 || group.voices.contains(where: \.isReady)
    }
  }

  private static func layout(_ groups: [VoiceGroup]) -> [[String?]] {
    groups.map { [$0.title, $0.status, $0.note, $0.setup] + $0.voices.flatMap { [$0.identifier, $0.name] } }
  }

  private func build() {
    controls = [:]
    allButtons = [:]
    setupButtons = [:]
    let place = scroll.contentView.bounds.origin
    let content = SettingsWindow.screen(groups.map(section))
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
    var rows: [NSView] = group.voices.map { voice in
      let include = NSButton(checkboxWithTitle: voice.name, target: self, action: #selector(include(_:)))
      include.toolTip = String(localized: "Include in random selection")
      include.setAccessibilityLabel(voice.name + ", " + String(localized: "Include in random selection"))
      let play = NSButton(image: NSImage(), target: self, action: #selector(play(_:)))
      play.isBordered = false
      for button in [include, play] { button.identifier = NSUserInterfaceItemIdentifier(voice.identifier) }
      controls[voice.identifier] = Controls(include: include, play: play)
      return SettingsWindow.row(include, play, height: 30)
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
    let all = NSButton(checkboxWithTitle: "", target: self, action: #selector(includeAll(_:)))
    all.attributedTitle = NSAttributedString(string: title, attributes: [
      .font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize), .foregroundColor: NSColor.secondaryLabelColor,
    ])
    all.allowsMixedState = true
    all.identifier = NSUserInterfaceItemIdentifier(group.title)
    all.toolTip = String(localized: "All Voices")
    all.setAccessibilityLabel(title + ", " + String(localized: "All Voices"))
    allButtons[group.title] = all
    return SettingsWindow.section(titled: all, rows)
  }

  @objc private func include(_ sender: NSButton) {
    guard let voice = sender.identifier?.rawValue else { return }
    onInclude?([voice], sender.state == .on)
  }

  /// Checks the whole group, or clears it when all of it is checked.
  @objc private func includeAll(_ sender: NSButton) {
    guard let group = groups.first(where: { $0.title == sender.identifier?.rawValue }) else { return }
    let include = group.voices.contains { !$0.included && $0.isReady }
    onInclude?(group.voices.filter { $0.included != include && ($0.isReady || !include) }.map(\.identifier), include)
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
