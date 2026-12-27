import AppKit
import ChytankaCore

/// A manual metadata check only. GitHub releases can precede Homebrew availability.
@MainActor
final class Updater: NSObject {
  static let endpoint = URL(string: "https://api.github.com/repos/ihororlovskyi/chytanka/releases/latest")!

  enum Failure: Error, Equatable {
    case offline, limited, response, version
  }

  enum State: Equatable {
    case idle, checking, current, ahead, available(String), failed(Failure)
  }

  private struct Release: Decodable {
    let tag_name: String
    let draft: Bool
    let prerelease: Bool
  }

  private let installed: String?
  private let fetch: @MainActor (URL) async throws -> (Data, URLResponse)
  private let open: (URL) -> Void
  private let present: @MainActor (NSPanel) -> Void
  private let method: UpdateMethod
  private let prepare: @MainActor (String) async -> Bool
  private let bringTerminalForward: @MainActor () -> Void
  /// The command already sent to a terminal. It is not sent again until the next check.
  private var sent: (command: String, ready: Bool, attempt: Int)?
  private var attempts = 0
  private(set) var state: State = .idle {
    didSet { onChange?() }
  }
  /// Lets an open About window follow the result of a manual check.
  var onChange: (() -> Void)?
  var availableVersion: String? {
    guard case .available(let tag) = state else { return nil }
    return tag.hasPrefix("v") ? tag : "v" + tag
  }
  private(set) lazy var item: NSMenuItem = {
    let item = NSMenuItem(title: String(localized: "Check for Updates…"), action: #selector(show), keyEquivalent: "")
    item.target = self
    return item
  }()

  init(installed: String? = AboutInfo.version(in: Bundle.main.infoDictionary ?? [:]),
       fetch: @escaping @MainActor (URL) async throws -> (Data, URLResponse) = { url in
         let config = URLSessionConfiguration.ephemeral
         config.urlCredentialStorage = nil
         config.httpCookieStorage = nil
         config.requestCachePolicy = .reloadIgnoringLocalCacheData
         config.timeoutIntervalForResource = 15
         let session = URLSession(configuration: config)
         defer { session.finishTasksAndInvalidate() }
         return try await session.data(from: url)
       }, open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
       present: @escaping @MainActor (NSPanel) -> Void = {
         NSApp.activate(ignoringOtherApps: true)
         $0.makeKeyAndOrderFront(nil)
       },
       method: UpdateMethod = .detect(bundlePath: Bundle.main.bundlePath),
       prepare: @escaping @MainActor (String) async -> Bool = { await TerminalLauncher.prepare($0) },
       bringTerminalForward: @escaping @MainActor () -> Void = { TerminalLauncher.open() }) {
    self.bringTerminalForward = bringTerminalForward
    self.method = method
    self.prepare = prepare
    self.installed = installed
    self.fetch = fetch
    self.open = open
    self.present = present
    super.init()
  }

  private static func number(_ tag: String) -> String? {
    let number = tag.hasPrefix("v") ? tag.dropFirst() : tag[...]
    let parts = number.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3, parts.allSatisfy({ part in
      guard let value = Int(part) else { return false }
      return value >= 0 && String(value) == part
    }) else { return nil }
    return String(number)
  }

  /// A release tag is a plain version. The installed one can also be a release candidate.
  private static func installedVersion(_ version: String) -> String? {
    let parts = version.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
    guard let number = parts.first.flatMap({ number(String($0)) }) else { return nil }
    if parts.count == 1 { return number }
    return Version.candidate(String(parts[1])) == nil ? nil : number + "-" + parts[1]
  }

  private func latest(comparedTo current: String) async throws -> State {
    let (data, response): (Data, URLResponse)
    do { (data, response) = try await fetch(Self.endpoint) } catch { throw Failure.offline }
    guard let http = response as? HTTPURLResponse, http.url == Self.endpoint else { throw Failure.response }
    // GitHub answers 403 or 429 when this network address has used up its requests.
    if [403, 429].contains(http.statusCode) { throw Failure.limited }
    guard http.statusCode == 200, let release = try? JSONDecoder().decode(Release.self, from: data),
          !release.draft, !release.prerelease, let version = Self.number(release.tag_name)
    else { throw Failure.response }
    if Version.isNewer(version, than: current) { return .available(release.tag_name) }
    return Version.isNewer(current, than: version) ? .ahead : .current
  }

  @objc func show() {
    if case .available = state {
      render()
    } else {
      check()
    }
    present(panel)
  }

  @objc private func check() {
    guard state != .checking else { return }
    state = .checking
    sent = nil
    copyRow.isHidden = true
    render()
    Task {
      if let current = installed.flatMap(Self.installedVersion) {
        do { state = try await latest(comparedTo: current) }
        catch { state = .failed(error as? Failure ?? .response) }
      } else {
        state = .failed(.version)
      }
      render()
    }
  }

  @objc private func viewRelease() {
    guard case .available(let tag) = state else { return }
    // Never open a URL supplied by the response.
    open(URL(string: "https://github.com/ihororlovskyi/chytanka/releases/tag/")!.appendingPathComponent(tag))
  }

  /// Only places the command at the prompt. The user starts it with Return.
  @objc private func runInTerminal() {
    guard case .available = state, let command = method.command else { return }
    if let sent, sent.command == command {
      // A second window with the same command could be run twice.
      if sent.ready { bringTerminalForward() }
      return
    }
    attempts += 1
    let attempt = attempts
    sent = (command, false, attempt)
    runButton.isEnabled = false
    Task {
      let prepared = await prepare(command)
      // A newer check has taken over: this result says nothing about its attempt.
      guard sent?.attempt == attempt, case .available = state else { return }
      sent = (command, prepared, attempt)
      runButton.isEnabled = true
      copyRow.isHidden = prepared
      hint.stringValue = prepared
        ? String(localized: "The command is ready in the terminal. Press Return there to run it.")
        : String(localized: "Copy the command, paste it in the terminal and press Return.")
      hint.isHidden = false
      fit()
    }
  }

  @objc private func copyCommand() {
    guard let command = method.command else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(command, forType: .string)
  }

  // Activates the running terminal; it never carries the command.
  @objc private func openTerminal() { bringTerminalForward() }

  private(set) lazy var checkButton = button("Check for Updates", #selector(check))
  private(set) lazy var releaseButton = button("View Release on GitHub", #selector(viewRelease))
  private(set) lazy var runButton = button("Run in Terminal", #selector(runInTerminal))
  private(set) lazy var copyRow = NSStackView(views: [button("Copy Command", #selector(copyCommand)),
                                                      button("Open Terminal", #selector(openTerminal))])
  private let version = NSTextField(labelWithString: "")
  private let permission = Updater.text(String(localized: "Allow Accessibility again after updating."))
  private(set) lazy var command = Updater.text("", width: 416)
  /// The gray plate behind the command.
  private(set) lazy var plate: NSBox = {
    let box = NSBox()
    box.boxType = .custom
    box.cornerRadius = 8
    box.borderWidth = 0
    box.fillColor = NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(white: 1, alpha: 0.06) : NSColor(white: 0, alpha: 0.055)
    }
    box.contentViewMargins = .zero
    let content = NSView()
    box.contentView = content
    command.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(command)
    NSLayoutConstraint.activate([
      command.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
      command.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
      command.topAnchor.constraint(equalTo: content.topAnchor, constant: 11),
      command.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -11),
    ])
    return box
  }()
  private(set) lazy var hint = Updater.text("")
  private(set) lazy var status = Updater.text("")
  private(set) lazy var details = Updater.text("")

  // No key equivalent: a default button would turn blue.
  private func button(_ title: String.LocalizationValue, _ action: Selector) -> NSButton {
    NSButton(title: String(localized: title), target: self, action: action)
  }

  private static func text(_ string: String, width: CGFloat = 440) -> NSTextField {
    let field = NSTextField(wrappingLabelWithString: string)
    field.alignment = .center
    field.textColor = .secondaryLabelColor
    field.isSelectable = false
    field.widthAnchor.constraint(equalToConstant: width).isActive = true
    field.preferredMaxLayoutWidth = width
    return field
  }

  // A modeless panel keeps the status menu and playback controls available.
  private(set) lazy var panel: NSPanel = {
    let window = UpdatePanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
    window.title = String(localized: "Check for Updates")
    window.isReleasedWhenClosed = false
    window.hidesOnDeactivate = false
    window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

    let icon = NSImageView(image: NSApp.applicationIconImage)
    icon.imageScaling = .scaleProportionallyUpOrDown
    icon.setAccessibilityElement(false)
    let name = NSTextField(labelWithString: "Chytanka")
    name.font = .boldSystemFont(ofSize: 18)
    version.textColor = .secondaryLabelColor
    command.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    command.textColor = .labelColor
    command.isSelectable = true
    status.font = .boldSystemFont(ofSize: 14)
    let line = NSBox()
    line.boxType = .separator
    let stack = NSStackView(views: [icon, name, version, permission, plate,
                                    NSStackView(views: [releaseButton, checkButton, runButton]),
                                    hint, copyRow, line, status, details])
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 12
    stack.setCustomSpacing(4, after: name)
    stack.setCustomSpacing(16, after: version)
    stack.setCustomSpacing(4, after: status)
    stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 22, right: 24)
    NSLayoutConstraint.activate([
      icon.widthAnchor.constraint(equalToConstant: 80), icon.heightAnchor.constraint(equalToConstant: 80),
      line.widthAnchor.constraint(equalToConstant: 440),
    ])
    window.contentView = stack
    window.setContentSize(stack.fittingSize)
    window.center()
    return window
  }()

  private func fit() {
    guard let content = panel.contentView else { return }
    let top = panel.frame.maxY
    panel.setContentSize(content.fittingSize)
    if panel.isVisible { panel.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX, y: top)) }
  }

  private func render() {
    _ = panel
    checkButton.isEnabled = state != .checking
    let release = availableVersion
    // All three buttons keep their places. Two work only when there is a new version.
    permission.isHidden = release == nil
    releaseButton.isEnabled = release != nil
    runButton.isEnabled = release != nil && method.command != nil
    command.stringValue = method.command ?? ""
    command.isHidden = release == nil || method.command == nil
    plate.isHidden = command.isHidden
    if release == nil { copyRow.isHidden = true }
    hint.isHidden = copyRow.isHidden
    if release != nil, method.command == nil {
      hint.stringValue = String(localized: "Chytanka cannot tell how this copy was installed, so it suggests no command.")
      hint.isHidden = false
    }
    version.stringValue = installed.flatMap(Self.installedVersion).map {
      String(format: String(localized: "Installed version: v%@"), $0)
    } ?? String(localized: "The installed version is unavailable.")
    status.textColor = .labelColor
    switch state {
    case .idle: return
    case .checking:
      status.stringValue = String(localized: "Checking")
      details.stringValue = String(localized: "Checking GitHub for updates…")
    case .current:
      status.stringValue = String(localized: "Up to date")
      details.stringValue = String(localized: "Chytanka is up to date.")
    case .ahead:
      status.stringValue = String(localized: "Up to date")
      details.stringValue = String(localized: "This version is newer than the latest stable release.")
    case .available:
      status.stringValue = String(localized: "Available")
      details.stringValue = String(format: String(localized: "Chytanka %@ is ready to install."), release ?? "")
      if method == .homebrew {
        details.stringValue += " " + String(localized: "Homebrew may get it a little later.")
      }
    case .failed(let failure):
      status.stringValue = String(localized: "Update Failed")
      status.textColor = .systemRed
      switch failure {
      case .offline: details.stringValue = String(localized: "Couldn’t reach GitHub. Check your internet connection.")
      case .limited: details.stringValue = String(localized: "GitHub is limiting requests from this network. Try again later.")
      case .response: details.stringValue = String(localized: "GitHub sent an unexpected answer. Try again later.")
      case .version: details.stringValue = String(localized: "Chytanka could not read its own version. Reinstall the app.")
      }
    }
    fit()
    NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
      .announcement: status.stringValue + ". " + details.stringValue,
      .priority: NSAccessibilityPriorityLevel.medium.rawValue,
    ])
  }
}

private final class UpdatePanel: NSPanel {
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.isChytankaCloseShortcut {
      performClose(nil)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  override func cancelOperation(_ sender: Any?) {
    performClose(sender)
  }
}
