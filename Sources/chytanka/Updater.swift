import AppKit
import ChytankaCore

/// A manual metadata check only. GitHub releases can precede Homebrew availability.
@MainActor
final class Updater: NSObject {
  static let endpoint = URL(string: "https://api.github.com/repos/ihororlovskyi/chytanka/releases/latest")!

  enum State: Equatable {
    case idle, checking, current, ahead, available(String), failed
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
  private(set) var state: State = .idle
  private(set) lazy var item: NSMenuItem = {
    let item = NSMenuItem(title: String(localized: "Check for Updates…"), action: #selector(show), keyEquivalent: "")
    item.target = self
    return item
  }()

  init(installed: String? = Version.short(in: Bundle.main.infoDictionary),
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
       }) {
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

  private func latest(comparedTo current: String) async throws -> State {
    let (data, response) = try await fetch(Self.endpoint)
    guard let http = response as? HTTPURLResponse, http.url == Self.endpoint,
          http.statusCode == 200 else { throw URLError(.badServerResponse) }
    let release = try JSONDecoder().decode(Release.self, from: data)
    guard !release.draft, !release.prerelease, let version = Self.number(release.tag_name)
    else { throw URLError(.cannotParseResponse) }
    if Version.isNewer(version, than: current) { return .available(release.tag_name) }
    return Version.isNewer(current, than: version) ? .ahead : .current
  }

  @objc private func show() {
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
    render()
    Task {
      if let current = installed.flatMap(Self.number) {
        do { state = try await latest(comparedTo: current) }
        catch { state = .failed }
      } else {
        state = .failed
      }
      render()
    }
  }

  @objc private func viewRelease() {
    guard case .available(let tag) = state else { return }
    // Never open a URL supplied by the response.
    open(URL(string: "https://github.com/ihororlovskyi/chytanka/releases/tag/")!.appendingPathComponent(tag))
  }

  private let message = NSTextField(wrappingLabelWithString: "")
  private let details = NSTextField(wrappingLabelWithString: "")
  private(set) lazy var releaseButton = NSButton(title: String(localized: "View Release on GitHub"),
                                                 target: self, action: #selector(viewRelease))
  private(set) lazy var retry = NSButton(title: String(localized: "Check Again"), target: self, action: #selector(check))

  // A modeless panel keeps the status menu and playback controls available.
  private(set) lazy var panel: NSPanel = {
    let window = UpdatePanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
    window.title = String(localized: "Chytanka Updates")
    window.isReleasedWhenClosed = false
    window.hidesOnDeactivate = false
    window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    message.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
    let buttons = NSStackView(views: [retry, releaseButton])
    let stack = NSStackView(views: [message, details, buttons])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 14
    stack.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 22, right: 24)
    for field in [message, details] {
      field.widthAnchor.constraint(equalToConstant: 380).isActive = true
      field.preferredMaxLayoutWidth = 380
    }
    window.contentView = stack
    window.setContentSize(stack.fittingSize)
    window.center()
    return window
  }()

  private func render() {
    let window = panel
    retry.isEnabled = state != .checking
    releaseButton.isHidden = true
    item.title = String(localized: "Check for Updates…")
    details.stringValue = installed.flatMap(Self.number).map {
      String(format: String(localized: "Installed version: v%@"), $0)
    } ?? String(localized: "The installed version is unavailable.")
    switch state {
    case .idle: return
    case .checking:
      message.stringValue = String(localized: "Checking GitHub for updates…")
    case .current:
      message.stringValue = String(localized: "Chytanka is up to date.")
    case .ahead:
      message.stringValue = String(localized: "This version is newer than the latest stable release.")
    case .available(let tag):
      let version = tag.hasPrefix("v") ? tag : "v" + tag
      item.title = String(format: String(localized: "Update to %@…"), version)
      message.stringValue = String(format: String(localized: "Chytanka %@ is available."), version)
      details.stringValue += "\n" + String(localized: "Homebrew may not have this release yet. Nothing will be installed here.")
      releaseButton.isHidden = false
    case .failed:
      message.stringValue = String(localized: "Could not verify the latest stable release. Try again later.")
    }
    if let content = window.contentView { window.setContentSize(content.fittingSize) }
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
