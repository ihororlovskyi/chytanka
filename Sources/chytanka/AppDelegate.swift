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

  private lazy var aboutTitle = isDevelopmentBuild ? String(localized: "About Chytanka - Dev") : String(localized: "About Chytanka")
  private lazy var about = NSMenuItem(title: aboutTitle, action: #selector(showAbout), keyEquivalent: "")
  private let versionLabel = AboutVersionLabel(labelWithString: "")
  private var statusItem: NSStatusItem?
  private lazy var statusMenu = makeMenu()
  private let confirmation = StopConfirmation()
  private let feedback = Speaker() // Local prompts don't count as selection playback.
  private var selectionInFlight = false
  private var selectionCancelled = false
  private let idleIcon = statusIcon("Tryzub", fallback: "text.bubble")
  private let playIcon = statusIcon("Play", fallback: "play")
  private var hotKey: HotKey?
  private let voiceMenu = NSMenu()
  private let summaryMenu = NSMenu()
  private let summaries = AgentSummaries(defaults: .standard)
  private var summaryAvailable = false
  private var readingSummary: SummaryAgent?
  private let loginItemMenuItem = NSMenuItem(title: String(localized: "Launch at Login"), action: nil, keyEquivalent: "")
  private let speaker = Speaker()
  private let updater = Updater()
  private let updateMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

  func applicationDidFinishLaunching(_ notification: Notification) {
    ReadingSpeed.migrate(in: .standard, preferMarin: voicePreference.cloudVoice == .marin)
    if let previous = voicePreference.migrateToSharedVoice() {
      applyVoice(VoiceChoice(agent: nil, identifier: previous.identifier), upgrading: true)
    }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusBar.system.thickness + 2)
    statusItem = item
    if let button = item.button {
      button.target = self
      button.action = #selector(statusClicked(_:))
      button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }
    speaker.onAudioStart = { [weak self] in self?.logFirstAudio() }
    configurePlayback(home: FileManager.default.homeDirectoryForCurrentUser)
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

  private func configurePlayback(home: URL) {
    speaker.onActivityChange = { [weak self] in
      guard let self else { return }
      if !self.speaker.isSpeaking { self.readingSummary = nil }
      self.refreshReadingIcon()
    }
    do {
      try summaries.listen(home: home, development: isDevelopmentBuild) { [weak self] agent, text in
        self?.readSummary(agent, text)
      }
      summaryAvailable = true
    } catch {
      log.error("Agent summary listener unavailable")
    }
  }

  private func makeMenu() -> NSMenu {
    let menu = NSMenu()

    let read = NSMenuItem(title: String(localized: "Read Selection"), action: #selector(explainShortcut), keyEquivalent: "\u{1b}")
    read.keyEquivalentModifierMask = .control
    read.target = self
    menu.addItem(read)

    let stop = NSMenuItem(title: String(localized: "Stop"), action: #selector(stopFromMenu), keyEquivalent: "")
    stop.target = self
    menu.addItem(stop)

    menu.addItem(.separator())

    let voice = NSMenuItem(title: String(localized: "Voice"), action: nil, keyEquivalent: "")
    voice.submenu = voiceMenu
    menu.addItem(voice)
    let summary = NSMenuItem(title: String(localized: "Agent Summaries"), action: nil, keyEquivalent: "")
    summary.submenu = summaryMenu
    menu.addItem(summary)

    menu.delegate = self

    menu.addItem(.separator())

    updateMenuItem.target = self
    updateMenuItem.action = #selector(installUpdate)
    updateMenuItem.isHidden = true
    menu.addItem(updateMenuItem)

    menu.addItem(makeSpeedMenu())
    translationMenuItem.target = self
    translationMenuItem.action = #selector(toggleTranslation)
    menu.addItem(translationMenuItem)

    loginItemMenuItem.target = self
    loginItemMenuItem.action = #selector(toggleLaunchAtLogin)
    if !isDevelopmentBuild { menu.addItem(loginItemMenuItem) }

    if let version = Version.about(in: Bundle.main.infoDictionary) {
      versionLabel.stringValue = version
      versionLabel.font = menu.font ?? .menuFont(ofSize: 0)
      versionLabel.setAccessibilityElement(false)
      versionLabel.sizeToFit()
      about.setAccessibilityLabel(aboutTitle + ", " + version)
    }
    about.target = self
    menu.addItem(about)

    menu.addItem(.separator())

    menu.addItem(NSMenuItem(title: String(localized: "Quit Chytanka"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    return menu
  }

  func menuWillOpen(_ menu: NSMenu) {
    // AppKit creates the popup window after this callback.
    RunLoop.main.perform(inModes: [.eventTracking]) { [weak self] in
      MainActor.assumeIsolated { self?.positionVersion() }
    }
  }

  private func positionVersion() {
    let frame = about.accessibilityFrame()
    guard !versionLabel.stringValue.isEmpty, !frame.isEmpty,
          let window = NSApp.windows.first(where: {
            $0.isVisible && $0.level == .popUpMenu && $0.frame.contains(frame)
          }), let content = window.contentView else { return }
    let row = content.convert(window.convertFromScreen(frame), from: nil)
    // Include NSTextField's own inset in the native shortcut margin.
    versionLabel.setFrameOrigin(NSPoint(x: row.maxX - 12.5 - versionLabel.frame.width,
                                        y: floor(row.midY - versionLabel.frame.height / 2)))
    versionLabel.textColor = about.isHighlighted ? .selectedMenuItemTextColor : .tertiaryLabelColor
    content.addSubview(versionLabel)
  }

  func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
    versionLabel.textColor = item === about ? .selectedMenuItemTextColor : .tertiaryLabelColor
  }

  func menuDidClose(_ menu: NSMenu) {
    versionLabel.removeFromSuperview()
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

  @objc private func statusClicked(_ button: NSStatusBarButton) {
    statusMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
  }

  @objc private func stopFromMenu() {
    let active = isReading
    let voice = voicePreference.effectiveIdentifier(for: readingSummary)
    let cloud = speaker.activeCloudVoice ?? (selectionInFlight ? voicePreference.cloudVoice : nil)
    stopReading()
    guard active else { return }
    confirmation.start(useCloud: cloud != nil) { phrase in
      guard let cloud else { throw OpenAIReader.Failure.unavailable }
      return try await OpenAIReader.audio(for: phrase, voice: cloud)
    } play: { [weak self] audio in
      try self?.feedback.playCloudAudio(audio, speed: .normal)
    } local: { [weak self] phrase in
      self?.feedback.speak(phrase, voiceIdentifier: cloud == nil ? voice : nil, speed: .normal)
    }
  }

  @objc private func explainShortcut() {
    stopReading()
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
    button.image = busy ? playIcon : idleIcon
    button.setAccessibilityLabel(busy ? String(localized: "Chytanka is reading") : "Chytanka")
    button.toolTip = String(localized: "Open Chytanka menu")
  }

  private func readSummary(_ agent: SummaryAgent, _ text: String) {
    guard !isReading, !selectionInFlight, !feedback.isSpeaking else { return }
    confirmation.cancel()
    let speed = ReadingSpeed.current(in: .standard)
    switch voicePreference.summaryVoice(for: agent, localVoices: { Speaker.ukrainianVoices().map(\.identifier) }) {
    case .cloud(let cloud):
      speaker.read(SentenceSplitter.stream(text), voice: .cloud(cloud), speed: speed) { _ in
        log.error("Agent summary playback failed")
      }
    case .local(let identifier):
      speaker.speak(text, voiceIdentifier: identifier, speed: speed)
    case .unavailable:
      return
    }
    readingSummary = speaker.isSpeaking ? agent : nil
  }

  private func setSummaries(_ agent: SummaryAgent, enabled: Bool) {
    summaries[agent] = enabled
    if !enabled && readingSummary == agent { stopReading() }
  }

  @objc private func toggleSummaries(_ item: NSMenuItem) {
    guard let agent = item.representedObject as? SummaryAgent else { return }
    setSummaries(agent, enabled: !summaries[agent])
  }

  private static let claudeInstructions = String(localized: "Restart Claude Code. When both readers are on, put Chytanka first and Lesya last in separate paragraphs.")

  @objc private func manageHook(_ item: NSMenuItem) {
    guard let agent = item.representedObject as? SummaryAgent,
          let adapter = Bundle.main.url(forResource: "agent-stop", withExtension: "py") else { return }
    let home = FileManager.default.homeDirectoryForCurrentUser
    NSApp.activate(ignoringOtherApps: true)
    do {
      let plan = try AgentHook(agent: agent, home: home, adapter: adapter)
      let action = plan.connected ? String(localized: "Disconnect") : String(localized: "Connect")
      let preview = NSAlert()
      preview.messageText = "\(action) \(agent.name)?"
      var details = [plan.file.path + " → hooks.Stop"]
      if plan.restoresLesya {
        details.append(String(localized: "Restore the previous Lesya command. Its own speech setting will apply."))
      } else if plan.parallel {
        details.append(String(localized: "Lesya stays unchanged. Chytanka uses a separate Stop command."))
      }
      if let before = plan.before { details.append("− " + before) }
      if let after = plan.after { details.append("+ " + after) }
      if let prompt = plan.promptCommand {
        details.append("hooks.UserPromptSubmit\n" + (plan.connected ? "− " : "+ ") + prompt)
      }
      if let backup = plan.backup {
        details.append(String(localized: "Backup before saving") + "\n" + backup.path)
      } else {
        details.append(String(localized: "This will create a new file."))
      }
      if !plan.connected {
        details.append(String(localized: "At each prompt the agent receives the current speech settings. Only a separate paragraph starting with Підсумок для Читанки: is read (up to 600 characters)."))
        if agent == .codex {
          details.append(String(localized: "Review both commands in /hooks before enabling Codex CLI summaries."))
        } else {
          details.append(Self.claudeInstructions)
        }
        if OpenAIVoice(identifier: voicePreference.effectiveIdentifier(for: agent)) != nil {
          details.append(String(localized: "With an OpenAI voice selected, enabled summaries are sent to OpenAI and use API credits."))
        }
      }
      preview.informativeText = details.joined(separator: "\n\n")
      preview.addButton(withTitle: String(localized: "Cancel"))
      preview.addButton(withTitle: action)
      guard preview.runModal() == .alertSecondButtonReturn else { return }
      try plan.apply()
      if plan.connected { setSummaries(agent, enabled: false) }
      let result = NSAlert()
      result.messageText = agent.name
      var instructions = [String]()
      if !plan.connected {
        instructions.append(String(localized: "Connected. Enable reading separately in Agent Summaries."))
        if agent == .claude { instructions.append(Self.claudeInstructions) }
        if agent == .codex {
          instructions.append(String(localized: "Restart Codex CLI and review both commands in /hooks."))
        }
      } else {
        instructions.append(String(localized: "Disconnected. Restart the agent to reload its hooks."))
      }
      result.informativeText = instructions.joined(separator: "\n")
      result.runModal()
    } catch {
      let alert = NSAlert()
      alert.messageText = String(localized: "Hook settings could not be saved")
      if case AgentHook.Failure.conflict = error {
        alert.informativeText = String(localized: "A custom or duplicate reader needs review. No hook was changed.")
      } else {
        alert.informativeText = String(localized: "Check the JSON file, permissions and concurrent edits, then try again.")
      }
      alert.runModal()
    }
  }

  private func readSelection() {
    // Let the clipboard fallback finish restoring the clipboard even after Stop.
    guard !selectionInFlight else { return }
    confirmation.cancel()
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

  private func stopReading() {
    confirmation.cancel()
    feedback.stop()
    if selectionInFlight { selectionCancelled = true }
    readRequestedAt = nil
    speaker.stop()
    refreshReadingIcon()
  }

  // Rebuilt on every open, so a voice downloaded in System Settings shows up without a restart.
  func menuNeedsUpdate(_ menu: NSMenu) {
    translationMenuItem.state = translationPreference.isEnabled ? .on : .off
    refreshLoginItem()
    rebuildVoices(voiceMenu)
    summaryMenu.removeAllItems()
    for agent in SummaryAgent.allCases {
      let title = agent == .claude ? String(localized: "Read Claude Code Summaries") : String(localized: "Read Codex CLI Summaries")
      let toggle = summaryMenu.addItem(withTitle: title, action: summaryAvailable ? #selector(toggleSummaries(_:)) : nil,
                                       keyEquivalent: "")
      toggle.target = self
      toggle.representedObject = agent
      toggle.state = summaries[agent] ? .on : .off
      let voice = summaryMenu.addItem(withTitle: agent.name + " · " + String(localized: "Voice"),
                                      action: nil, keyEquivalent: "")
      let choices = NSMenu()
      rebuildVoices(choices, for: agent)
      voice.submenu = choices
      let manage = summaryMenu.addItem(withTitle: agent.name + " · " + String(localized: "Manage Connection…"),
                                       action: #selector(manageHook(_:)), keyEquivalent: "")
      manage.target = self
      manage.representedObject = agent
      if agent == .claude { summaryMenu.addItem(.separator()) }
    }
    if !summaryAvailable {
      summaryMenu.addItem(withTitle: String(localized: "Summary playback unavailable"), action: nil, keyEquivalent: "")
    }
  }

  private struct VoiceChoice {
    let agent: SummaryAgent?
    let identifier: String?
  }

  private func rebuildVoices(_ menu: NSMenu, for agent: SummaryAgent? = nil) {
    menu.removeAllItems()
    let voices = Speaker.ukrainianVoices()
    let selected: String?
    if let agent { selected = voicePreference.overrideIdentifier(for: agent) }
    else { selected = voicePreference.identifier }
    let local = voices.first { $0.identifier == selected }
    let cloud = OpenAIVoice(identifier: selected)
    func add(_ title: String, _ id: String?, checked: Bool) {
      let item = menu.addItem(withTitle: title, action: #selector(selectVoice(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = VoiceChoice(agent: agent, identifier: id)
      item.state = checked ? .on : .off
    }
    if agent != nil {
      add(String(localized: "Use default voice"), nil, checked: selected == nil)
      if selected != nil && local == nil && cloud == nil {
        let missing = menu.addItem(withTitle: String(localized: "Selected voice unavailable"), action: nil, keyEquivalent: "")
        missing.state = .on
      }
      menu.addItem(.separator())
    }
    let active = local ?? (agent == nil && cloud == nil ? voices.first : nil)
    for voice in voices {
      add(Speaker.title(of: voice), voice.identifier, checked: voice.identifier == active?.identifier)
    }
    if voices.isEmpty {
      menu.addItem(withTitle: String(localized: "No Ukrainian voice installed"), action: nil, keyEquivalent: "")
    }
    menu.addItem(.separator())
    for voice in OpenAIVoice.allCases {
      add("OpenAI · \(voice.name) (AI)", voice.identifier, checked: cloud == voice)
    }
    if agent == nil {
      let setup = menu.addItem(withTitle: String(localized: "Set or Remove OpenAI API Key…"),
                               action: #selector(setOpenAIKey), keyEquivalent: "")
      setup.target = self
    }
  }

  @objc private func selectVoice(_ sender: NSMenuItem) {
    guard let choice = sender.representedObject as? VoiceChoice else { return }
    applyVoice(choice)
  }

  private func applyVoice(_ choice: VoiceChoice, upgrading: Bool = false) {
    let changed = voicePreference.select(choice.identifier, for: choice.agent) { voice in
      confirmCloudVoice(voice, agent: choice.agent, upgrading: upgrading)
    }
    guard changed else { return }
    // Do not interrupt manual playback or another agent when changing an override.
    let affected = choice.agent == nil
      ? readingSummary.flatMap { voicePreference.overrideIdentifier(for: $0) } == nil
      : readingSummary == choice.agent
    if affected && (speaker.activeCloudVoice != nil || selectionInFlight) { stopReading() }
  }

  private func confirmCloudVoice(_ voice: OpenAIVoice, agent: SummaryAgent?, upgrading: Bool) -> Bool {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    var details = [String]()
    if upgrading {
      details.append(String(localized: "The default voice now covers selections and agent summaries. Chytanka has selected a local default for safety."))
    }
    if let agent {
      alert.messageText = String(format: String(localized: "Use OpenAI %@ for %@ summaries?"), voice.name, agent.name)
      details.append(String(format: String(localized: "When enabled, %@ summaries will automatically be sent to OpenAI and use API credits."), agent.name))
    } else {
      alert.messageText = String(format: String(localized: "Use OpenAI %@ as the default voice?"), voice.name)
      details.append(String(localized: "Selected text will be sent to OpenAI and use API credits."))
      for source in SummaryAgent.allCases where voicePreference.overrideIdentifier(for: source) == nil {
        details.append(String(format: String(localized: "When enabled, %@ summaries will automatically be sent to OpenAI and use API credits."), source.name))
      }
    }
    details.append(String(localized: "Choosing Stop during OpenAI playback also sends the fixed confirmation “Зупиняюся.” to OpenAI and uses API credits."))
    alert.informativeText = details.joined(separator: "\n\n")
    alert.addButton(withTitle: upgrading ? String(localized: "Keep Local Voice") : String(localized: "Cancel"))
    alert.addButton(withTitle: String(localized: "Use OpenAI"))
    return alert.runModal() == .alertSecondButtonReturn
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
        if speaker.activeCloudVoice != nil || selectionInFlight { stopReading() }
        confirmation.cancel()
        feedback.stop()
        voicePreference.clearCloudSelection()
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
    let bundle = Bundle.main
    let options = AboutPanel.options(
      name: isDevelopmentBuild ? "Chytanka - Dev" : "Chytanka",
      info: bundle.infoDictionary ?? [:],
      locale: Locale(identifier: bundle.preferredLocalizations.first ?? "en"),
      repository: Self.repositoryURL,
      credit: String(localized: "Pronunciations: CMU Pronouncing Dictionary")
    )
    NSApplication.shared.orderFrontStandardAboutPanel(options: options)
  }
}

// Keep the whole native About row clickable, including the version text.
private final class AboutVersionLabel: NSTextField {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
