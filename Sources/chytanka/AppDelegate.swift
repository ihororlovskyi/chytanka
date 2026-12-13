import AppKit
import Carbon.HIToolbox
import ChytankaCore
import OSLog
import ServiceManagement

let log = Logger(subsystem: "com.ihororlovskyi.chytanka", category: "app")

@MainActor
private func statusIcon(_ name: String, fallback: String) -> NSImage? {
  guard let url = Bundle.main.url(forResource: name, withExtension: "svg"),
        let image = NSImage(contentsOf: url) else {
    return NSImage(systemSymbolName: fallback, accessibilityDescription: nil)
  }
  image.size = NSSize(width: 15, height: 15)
  image.isTemplate = true
  return image
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private var isDevelopmentBuild: Bool { Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true }

  private let voicePreference = VoicePreference(in: .standard)
  private let translationPreference = TranslationPreference(in: .standard)
  private let translationMenuItem = NSMenuItem(title: String(localized: "Translate English Selections"), action: nil, keyEquivalent: "")
  /// Set by Control-Escape, cleared once the first sound of that reading is logged.
  private var readRequestedAt: ContinuousClock.Instant?
  private var readRoute = ""
  private static let repositoryURL = URL(string: "https://github.com/ihororlovskyi/chytanka")!

  private var statusItem: NSStatusItem?
  private lazy var statusMenu = makeMenu()
  private var hovering = false
  private let feedback = Speaker() // Local prompts don't count as selection playback.
  private var selectionInFlight = false
  private var selectionCancelled = false
  private let idleIcon = statusIcon("Tryzub", fallback: "text.bubble")
  private let playIcon = statusIcon("Play", fallback: "play")
  private let stopIcon = statusIcon("Stop", fallback: "stop")
  private var hotKey: HotKey?
  private let voiceMenu = NSMenu()
  private let loginItemMenuItem = NSMenuItem(title: String(localized: "Launch at Login"), action: nil, keyEquivalent: "")
  private let speaker = Speaker()
  private let updater = Updater()
  private let updateMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

  func applicationDidFinishLaunching(_ notification: Notification) {
    ReadingSpeed.migrate(in: .standard, preferMarin: voicePreference.cloudVoice == .marin)
    let item = NSStatusBar.system.statusItem(withLength: NSStatusBar.system.thickness + 2)
    statusItem = item
    if let button = item.button {
      button.target = self
      button.action = #selector(statusClicked(_:))
      button.sendAction(on: [.leftMouseUp, .rightMouseUp])
      button.addTrackingArea(NSTrackingArea(rect: .zero,
        options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self, userInfo: nil))
    }
    speaker.onActivityChange = { [weak self] in self?.refreshReadingIcon() }
    speaker.onAudioStart = { [weak self] in self?.logFirstAudio() }
    refreshReadingIcon()
    speaker.loadDictionary()
    updater.onChange = { [weak self] in self?.refreshUpdateItem() }
    if !isDevelopmentBuild { updater.start() }

    hotKey = HotKey(keyCode: UInt32(kVK_Escape), modifiers: UInt32(controlKey)) { [weak self] in
      self?.toggleReading()
    }
    if hotKey == nil {
      NSLog("chytanka: failed to register the Control-Escape hot key")
    }

    let trusted = SelectionReader.isTrusted(prompt: true)
    log.notice("launched, accessibility trusted: \(trusted)")
  }

  private func makeMenu() -> NSMenu {
    let menu = NSMenu()

    let read = NSMenuItem(title: String(localized: "Read Selection"), action: #selector(explainShortcut), keyEquivalent: "\u{1b}")
    read.keyEquivalentModifierMask = .control
    read.target = self
    menu.addItem(read)

    let stop = NSMenuItem(title: String(localized: "Stop"), action: #selector(stopReading), keyEquivalent: "")
    stop.target = self
    menu.addItem(stop)

    menu.addItem(.separator())

    let voice = NSMenuItem(title: String(localized: "Voice"), action: nil, keyEquivalent: "")
    voice.submenu = voiceMenu
    menu.addItem(voice)
    menu.addItem(makeSpeedMenu())

    translationMenuItem.target = self
    translationMenuItem.action = #selector(toggleTranslation)
    menu.addItem(translationMenuItem)

    menu.delegate = self

    menu.addItem(.separator())

    updateMenuItem.target = self
    updateMenuItem.action = #selector(installUpdate)
    updateMenuItem.isHidden = true
    menu.addItem(updateMenuItem)

    loginItemMenuItem.target = self
    loginItemMenuItem.action = #selector(toggleLaunchAtLogin)
    if !isDevelopmentBuild { menu.addItem(loginItemMenuItem) }

    let aboutTitle = isDevelopmentBuild ? String(localized: "About Chytanka - Dev") : String(localized: "About Chytanka")
    let about = NSMenuItem(title: aboutTitle, action: #selector(showAbout), keyEquivalent: "")
    about.target = self
    menu.addItem(about)

    menu.addItem(.separator())

    menu.addItem(NSMenuItem(title: String(localized: "Quit Chytanka"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    return menu
  }

  private func makeSpeedMenu() -> NSMenuItem {
    let root = NSMenuItem(title: String(localized: "Reading Speed"), action: nil, keyEquivalent: "")
    let menu = NSMenu()
    root.submenu = menu
    let selected = ReadingSpeed.current(in: .standard)

    for speed in ReadingSpeed.allCases {
      let title = speed == .normal
        ? String(localized: "100% (Normal)")
        : speed.rawValue.formatted(.number) + "%"
      let item = NSMenuItem(title: title, action: #selector(selectReadingSpeed(_:)), keyEquivalent: "")
      item.target = self
      item.tag = speed.rawValue
      item.state = speed == selected ? .on : .off
      menu.addItem(item)
    }
    return root
  }

  @objc private func selectReadingSpeed(_ item: NSMenuItem) {
    guard let speed = ReadingSpeed(rawValue: item.tag) else { return }
    speed.save(in: .standard)
    for sibling in item.menu?.items ?? [] {
      sibling.state = sibling === item ? .on : .off
    }
  }

  private var isReading: Bool {
    speaker.isSpeaking || (selectionInFlight && !selectionCancelled)
  }

  @objc private func mouseEntered(_ event: NSEvent) {
    hovering = true
    refreshReadingIcon()
  }

  @objc private func mouseExited(_ event: NSEvent) {
    hovering = false
    refreshReadingIcon()
  }

  @objc private func statusClicked(_ button: NSStatusBarButton) {
    let event = NSApp.currentEvent
    if !isReading || event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
      statusMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
      if let window = button.window {
        hovering = button.bounds.contains(button.convert(window.mouseLocationOutsideOfEventStream, from: nil))
      }
      refreshReadingIcon()
      return
    }

    stopReading()
    feedback.speak("Зупиняюсь.", voiceIdentifier: voicePreference.identifier, speed: .normal)
  }

  @objc private func explainShortcut() {
    if isReading { stopReading() }
    feedback.speak("Виділіть текст і натисніть Контрол плюс Ескейп.",
                   voiceIdentifier: voicePreference.identifier, speed: .normal)
  }

  private func toggleReading() {
    if isReading {
      stopReading()
    } else {
      readSelection()
    }
  }

  private func refreshReadingIcon() {
    guard let button = statusItem?.button else { return }
    let busy = isReading
    button.image = busy ? (hovering ? stopIcon : playIcon) : idleIcon
    button.setAccessibilityLabel(busy ? String(localized: "Chytanka is reading") : "Chytanka")
    button.toolTip = busy ? String(localized: "Stop · Right-click for menu")
                          : String(localized: "Open Chytanka menu")
  }

  private func readSelection() {
    // Let the clipboard fallback finish restoring the clipboard even after Stop.
    guard !selectionInFlight else { return }
    feedback.stop()
    guard SelectionReader.isTrusted(prompt: false) else {
      log.error("read requested without accessibility permission")
      showAccessibilityAlert()
      return
    }
    selectionInFlight = true
    selectionCancelled = false
    readRequestedAt = .now
    refreshReadingIcon()
    Task { @MainActor in
      defer {
        selectionInFlight = false
        refreshReadingIcon()
      }
      let text = await SelectionReader.selectedText()
      guard !selectionCancelled else { return }
      guard let text else {
        readRequestedAt = nil
        log.notice("no selected text found")
        NSSound.beep()
        return
      }
      speakSelection(text)
    }
  }

  private func speakSelection(_ text: String) {
    let speed = ReadingSpeed.current(in: .standard)
    let cloudVoice = voicePreference.cloudVoice
    let translate = SelectionLanguage.needsTranslation(text, enabled: translationPreference.isEnabled)
    readRoute = "\(translate ? "translated" : "original") \(cloudVoice?.rawValue ?? "local"), \(text.count) characters"
    log.notice("reading: \(self.readRoute, privacy: .public)")
    guard translate || cloudVoice != nil else {
      speaker.speak(text, voiceIdentifier: voicePreference.identifier, speed: speed)
      return
    }
    guard OpenAIReader.fitsLimit(text) else {
      readRequestedAt = nil
      showOpenAIError(OpenAIReader.Failure.tooLong)
      return
    }
    let sentences = translate ? OpenAIReader.translation(of: text) : SentenceSplitter.stream(text)
    let voice: Speaker.Voice = cloudVoice.map { .cloud($0) } ?? .local(identifier: voicePreference.identifier)
    speaker.read(sentences, voice: voice, speed: speed) { [weak self] error in
      self?.readRequestedAt = nil
      self?.showOpenAIError(error)
    }
  }

  private func logFirstAudio() {
    guard let start = readRequestedAt else { return }
    readRequestedAt = nil
    let elapsed = start.duration(to: .now).components
    let milliseconds = elapsed.seconds * 1_000 + elapsed.attoseconds / 1_000_000_000_000_000
    log.notice("first audio \(milliseconds, privacy: .public) ms after Control-Escape (\(self.readRoute, privacy: .public))")
  }

  @objc private func toggleTranslation() {
    if translationPreference.isEnabled {
      translationPreference.isEnabled = false
      return
    }
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = String(localized: "Translate English selections with OpenAI?")
    alert.informativeText = String(localized: "When this is on, Chytanka sends each selection it recognizes as English to OpenAI, using your API key and credits, and reads the Ukrainian translation sentence by sentence. Ukrainian and mixed text is read as is and is not sent for translation. Turn this off at any time in the menu.")
    alert.addButton(withTitle: String(localized: "Turn On Translation"))
    alert.addButton(withTitle: String(localized: "Cancel"))
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    translationPreference.isEnabled = true
  }

  private func showAccessibilityAlert() {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = String(localized: "Chytanka needs Accessibility permission")
    alert.informativeText = String(localized: "Without it the app cannot see the selected text. Turn on Chytanka in System Settings → Privacy & Security → Accessibility. If it is already on, remove it with the “−” button and add the app again.")
    alert.addButton(withTitle: String(localized: "Open Settings"))
    alert.addButton(withTitle: String(localized: "Cancel"))
    if alert.runModal() == .alertFirstButtonReturn,
       let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
      NSWorkspace.shared.open(url)
    }
  }

  @objc private func stopReading() {
    feedback.stop()
    if selectionInFlight { selectionCancelled = true }
    readRequestedAt = nil
    speaker.stop()
    refreshReadingIcon()
  }

  // Rebuilt on every open, so a voice downloaded in System Settings shows up without a restart.
  func menuNeedsUpdate(_ menu: NSMenu) {
    voiceMenu.removeAllItems()
    let voices = Speaker.ukrainianVoices()
    let selected = voicePreference.identifier
    let selectedCloud = OpenAIVoice(identifier: selected)
    let active = voices.first { $0.identifier == selected } ?? voices.first
    for voice in voices {
      let item = NSMenuItem(title: Speaker.title(of: voice), action: #selector(selectVoice(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = voice.identifier
      item.state = selectedCloud == nil && voice.identifier == active?.identifier ? .on : .off
      voiceMenu.addItem(item)
    }
    if voices.isEmpty {
      let none = NSMenuItem(title: String(localized: "No Ukrainian voice installed"), action: nil, keyEquivalent: "")
      none.isEnabled = false
      voiceMenu.addItem(none)
    }

    voiceMenu.addItem(.separator())
    for voice in OpenAIVoice.allCases {
      let cloud = NSMenuItem(title: "OpenAI · \(voice.name) (AI)", action: #selector(selectVoice(_:)), keyEquivalent: "")
      cloud.target = self
      cloud.representedObject = voice.identifier
      cloud.state = selectedCloud == voice ? .on : .off
      voiceMenu.addItem(cloud)
    }
    let setup = NSMenuItem(title: String(localized: "Set or Remove OpenAI API Key…"), action: #selector(setOpenAIKey), keyEquivalent: "")
    setup.target = self
    voiceMenu.addItem(setup)

    translationMenuItem.state = translationPreference.isEnabled ? .on : .off
    refreshLoginItem()
  }

  @objc private func selectVoice(_ sender: NSMenuItem) {
    guard let identifier = sender.representedObject as? String else { return }
    if let voice = OpenAIVoice(identifier: identifier), voicePreference.identifier != identifier {
      NSApp.activate(ignoringOtherApps: true)
      let alert = NSAlert()
      alert.messageText = String(format: String(localized: "Use OpenAI %@?"), voice.name)
      alert.informativeText = String(localized: "When you read a selection with this AI voice, the selected text is sent to OpenAI and uses API credits. No microphone is used. You can switch back to a local voice at any time.")
      alert.addButton(withTitle: String(localized: "Use OpenAI"))
      alert.addButton(withTitle: String(localized: "Cancel"))
      guard alert.runModal() == .alertFirstButtonReturn else { return }
    }
    voicePreference.identifier = identifier
  }

  @objc private func setOpenAIKey() {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = String(localized: "OpenAI API Key")
    alert.informativeText = String(localized: "Paste a project API key. It is stored in this Mac’s Keychain. Use Remove Key to disconnect.")
    let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
    alert.accessoryView = field
    alert.window.initialFirstResponder = field
    alert.addButton(withTitle: String(localized: "Save"))
    alert.addButton(withTitle: String(localized: "Cancel"))
    alert.addButton(withTitle: String(localized: "Remove Key"))
    let choice = alert.runModal()
    let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    field.stringValue = ""
    do {
      if choice == .alertFirstButtonReturn, !key.isEmpty {
        try OpenAIReader.storeKey(key)
      } else if choice == .alertThirdButtonReturn {
        try OpenAIReader.storeKey("")
        if voicePreference.cloudVoice != nil {
          speaker.stop()
          voicePreference.clearCloudSelection()
        }
      }
    } catch {
      showOpenAIError(error)
    }
  }

  private func showOpenAIError(_ error: Error) {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = String(localized: "OpenAI reading unavailable")
    alert.informativeText = error.localizedDescription
    alert.addButton(withTitle: String(localized: "OK"))
    alert.runModal()
  }

  private func refreshUpdateItem() {
    guard let version = updater.availableVersion else {
      updateMenuItem.isHidden = true
      return
    }
    updateMenuItem.title = String(format: String(localized: "Download and Install %@"), version)
    updateMenuItem.isHidden = false
  }

  @objc private func installUpdate() {
    updater.install()
  }

  private func refreshLoginItem() {
    switch SMAppService.mainApp.status {
    case .enabled:
      loginItemMenuItem.title = String(localized: "Launch at Login")
      loginItemMenuItem.state = .on
    case .requiresApproval:
      loginItemMenuItem.title = String(localized: "Launch at Login - Approval Required")
      loginItemMenuItem.state = .mixed
    default:
      loginItemMenuItem.title = String(localized: "Launch at Login")
      loginItemMenuItem.state = .off
    }
  }

  @objc private func toggleLaunchAtLogin() {
    let service = SMAppService.mainApp
    // Registered but unapproved: only System Settings can approve it.
    if service.status == .requiresApproval {
      SMAppService.openSystemSettingsLoginItems()
      return
    }
    do {
      if service.status == .enabled {
        try service.unregister()
      } else {
        try service.register()
      }
    } catch {
      log.error("login item change failed: \(error.localizedDescription, privacy: .public)")
      NSApp.activate(ignoringOtherApps: true)
      let alert = NSAlert()
      alert.messageText = String(localized: "Could not change the login item")
      alert.informativeText = error.localizedDescription + "\n\n" + String(localized: "Registration usually fails when the app runs from outside /Applications. Move Chytanka.app to /Applications and try again.")
      alert.alertStyle = .warning
      alert.runModal()
    }
    refreshLoginItem()
  }

  @objc private func showAbout() {
    // LSUIElement apps are not active by default; without this the panel opens behind other windows.
    NSApp.activate(ignoringOtherApps: true)
    let font = NSFont.systemFont(ofSize: 11)
    let credits = NSMutableAttributedString(string: String(localized: "Pronunciations: CMU Pronouncing Dictionary") + "\n", attributes: [.font: font])
    credits.append(NSAttributedString(string: "GitHub", attributes: [.font: font, .link: Self.repositoryURL]))
    NSApplication.shared.orderFrontStandardAboutPanel(options: [.applicationName: isDevelopmentBuild ? "Chytanka - Dev" : "Chytanka", .credits: credits])
  }
}
