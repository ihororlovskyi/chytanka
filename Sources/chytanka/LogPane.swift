import AppKit
import ChytankaCore

/// The Log tab: the latest readings, the newest first, without their text.
@MainActor
final class LogPane: NSView, NSTableViewDataSource, NSTableViewDelegate {
  private enum Column: String, CaseIterable { case time, source, voice, characters, resume }

  let table = NSTableView()
  let showFile = NSButton(title: String(localized: "Show in Finder"), target: nil, action: nil)
  let clear = NSButton(title: String(localized: "Clear Log…"), target: nil, action: nil)
  let empty = NSTextField(labelWithString: String(localized: "No readings yet"))
  private(set) var entries: [ReadingLog.Entry] = []
  var onCopy: ((String) -> Void)?

  // Two formats, because one with both parts puts a long "at" between them.
  private let day = LogPane.format("dMMM"), time = LogPane.format("jmm")

  private static func format(_ template: String) -> DateFormatter {
    let format = DateFormatter()
    format.setLocalizedDateFormatFromTemplate(template)
    return format
  }

  init(width: CGFloat) {
    super.init(frame: .zero)
    for column in Column.allCases {
      let (title, size): (String, CGFloat) = switch column {
      case .time: (String(localized: "Time"), 102)
      case .source: (String(localized: "Source"), 100)
      case .voice: (String(localized: "Voice"), 92)
      case .characters: (String(localized: "Characters"), 66)
      case .resume: ("", 28)
      }
      let item = NSTableColumn(identifier: .init(column.rawValue))
      item.title = title
      item.width = size
      item.resizingMask = column == .source || column == .voice ? .autoresizingMask : []
      if column == .characters { item.headerCell.alignment = .right }
      table.addTableColumn(item)
    }
    table.style = .fullWidth
    table.backgroundColor = .clear
    table.selectionHighlightStyle = .none
    table.allowsColumnReordering = false
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.rowHeight = 24
    table.intercellSpacing.width = 8
    table.dataSource = self
    table.delegate = self
    table.setAccessibilityLabel(String(localized: "Reading Log"))
    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.heightAnchor.constraint(equalToConstant: 360).isActive = true
    empty.textColor = .secondaryLabelColor

    let note = NSTextField(wrappingLabelWithString: String(localized: "The text of a reading is never written here. The log stays on this Mac."))
    note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    note.textColor = .secondaryLabelColor
    note.isSelectable = false
    note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let buttons = NSStackView(views: [showFile, NSView(), clear])
    let content = SettingsWindow.screen([SettingsWindow.section(String(localized: "Reading Log"), [scroll]), note, buttons])
    for view in [content, empty] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      content.topAnchor.constraint(equalTo: topAnchor),
      content.bottomAnchor.constraint(equalTo: bottomAnchor),
      content.leadingAnchor.constraint(equalTo: leadingAnchor),
      content.trailingAnchor.constraint(equalTo: trailingAnchor),
      empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
      empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
    ])
  }

  required init?(coder: NSCoder) { nil }

  func show(_ entries: [ReadingLog.Entry], hasFile: Bool) {
    showFile.isEnabled = hasFile
    clear.isEnabled = hasFile
    empty.isHidden = !entries.isEmpty
    guard entries != self.entries else { return }
    self.entries = entries
    table.reloadData()
  }

  func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard let column = tableColumn.flatMap({ Column(rawValue: $0.identifier.rawValue) }) else { return nil }
    let entry = entries[row]
    let text: String
    switch column {
    case .time: text = day.string(from: entry.date) + " " + time.string(from: entry.date)
    case .source: text = Self.title(ofSource: entry.source)
    case .voice: text = entry.voice
    case .characters: text = entry.characters.formatted()
    case .resume: return entry.resume.map { copyButton($0, row: row) }
    }
    let label = NSTextField(labelWithString: text)
    label.lineBreakMode = .byTruncatingTail
    label.toolTip = text
    if column == .time || column == .characters {
      label.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
      label.textColor = .secondaryLabelColor
    }
    if column == .characters { label.alignment = .right }
    label.translatesAutoresizingMaskIntoConstraints = false
    let cell = NSTableCellView()
    cell.addSubview(label)
    cell.textField = label
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
      label.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
      label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
    ])
    return cell
  }

  /// The file keeps English names of the sources, whatever the language of the app.
  static func title(ofSource source: String) -> String {
    switch source {
    case "Selection": String(localized: "Selection")
    case "Selection, translated by OpenAI": String(localized: "Selection, translated by OpenAI")
    default: reasons.first { source.hasSuffix(" (\($0.key))") }.map { source.dropLast($0.key.count + 2) + "(\($0.value))" } ?? source
    }
  }

  /// Why the local voice went on for a cloud one.
  private static let reasons = [
    "no key": String(localized: "no key"),
    "no access to the key": String(localized: "no access to the key"),
    "cloud too slow": String(localized: "cloud too slow"),
    "cloud failed": String(localized: "cloud failed"),
  ]

  private func copyButton(_ command: String, row: Int) -> NSButton {
    let action = String(localized: "Copy Resume Command")
    let button = NSButton(image: NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil) ?? NSImage(),
                          target: self, action: #selector(copyCommand(_:)))
    button.isBordered = false
    button.tag = row
    button.toolTip = action + "\n" + command
    button.setAccessibilityLabel(action)
    return button
  }

  @objc private func copyCommand(_ sender: NSButton) {
    guard entries.indices.contains(sender.tag), let command = entries[sender.tag].resume else { return }
    onCopy?(command)
    sender.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
  }
}

extension AppDelegate {
  func connectLogPane(_ window: SettingsWindow) {
    window.onShowLog = { [weak self, weak window] in
      if let window { self?.refreshLogPane(window) }
    }
    window.logPane.onCopy = { command in
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(command, forType: .string)
    }
    window.logPane.showFile.target = self
    window.logPane.showFile.action = #selector(showLogFile)
    window.logPane.clear.target = self
    window.logPane.clear.action = #selector(clearLog)
  }

  /// Reads the file only while its tab is open.
  func refreshLogPane(_ window: SettingsWindow) {
    guard window.page == .log else { return }
    window.logPane.show(readingLog?.entries() ?? [],
                        hasFile: readingLog.map { FileManager.default.fileExists(atPath: $0.file.path) } ?? false)
  }

  @objc private func showLogFile() {
    if let readingLog { NSWorkspace.shared.activateFileViewerSelecting([readingLog.file]) }
  }

  @objc private func clearLog() {
    guard let readingLog, confirmClearLog() else { return }
    do { try readingLog.clear() } catch { NSAlert(error: error).runModal() }
    refreshLogPane(settingsWindow)
  }

  static func askToClearLog() -> Bool {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = String(localized: "Clear the reading log?")
    alert.informativeText = String(localized: "All entries are deleted from this Mac. This cannot be undone.")
    alert.addButton(withTitle: String(localized: "Cancel"))
    alert.addButton(withTitle: String(localized: "Clear")).hasDestructiveAction = true
    return alert.runModal() == .alertSecondButtonReturn
  }
}
