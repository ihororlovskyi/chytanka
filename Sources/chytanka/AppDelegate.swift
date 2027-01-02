import AppKit
import Carbon.HIToolbox
import ChytankaCore
import OSLog
import ServiceManagement

let log = Logger(subsystem: "com.ihororlovskyi.chytanka", category: "app")

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
  private let voicePreference: VoicePreference
  private let translationPreference: TranslationPreference
  let sessionVoices: SessionVoices
  /// The voice whose sample is playing on the Voices tab.
  var sampleVoice: String?
  /// Sessions that ended while their summaries still wait. Their voices are freed after that.
  private var endedSessions: Set<String> = []
  /// Set at launch, so that a test never writes to the log of the user.
  var readingLog: ReadingLog?
  /// Tests answer here instead of in a dialog.
  var confirmClearLog: () -> Bool = AppDelegate.askToClearLog
  var confirmCloudPool: @MainActor (CloudProvider) -> Bool = { AppDelegate.askForCloudPool($0) }
  /// An empty key removes the stored one. Tests put a stand-in here instead of Keychain.
  var storeKey: (String, CloudProvider) throws -> Void = { try CloudReader.storeKey($0, for: $1) }
  /// Set by Control-Escape, cleared once the first sound of that reading is logged.
  private var readRequestedAt: ContinuousClock.Instant?
  private var readRoute = ""
  private let pauseItem = NSMenuItem(title: String(localized: "Pause"), action: nil, keyEquivalent: "\u{1b}")
  private let icons = StatusIcons()
  let iconView = StatusIconView()
  private let stopItem = NSMenuItem(title: String(localized: "Stop"), action: nil, keyEquivalent: "\u{1b}")

  private let voicesMenu = NSMenu()
  private let enabledItem = NSMenuItem(title: String(localized: "Enabled"), action: nil, keyEquivalent: "")
  /// The rows that need the app switched on, and the separator after them.
  private var workingRows: [NSMenuItem] = []

  private lazy var aboutTitle = String(localized: "About Chytanka")
  private lazy var about = NSMenuItem(title: aboutTitle, action: #selector(showAbout), keyEquivalent: "")
  private let versionLabel = AboutVersionLabel(labelWithString: "")
  private var statusItem: NSStatusItem?
  private(set) lazy var statusMenu = makeMenu()
  private let confirmation = StopConfirmation()
  let feedback: Speaker // Local prompts don't count as selection playback.
  private var selectionInFlight = false
  private var selectionCancelled = false
  private var hotKey: HotKey?
  private lazy var chord = ReadingChord { [weak self] in self?.toggleReading() }
  private(set) lazy var escape = EscapeMonitor { [weak self] in self?.pauseOrResume() }
  private var menuIsOpen = false
  /// The last Escape handled by the menu, which can report one press twice.
  private var menuEscape: TimeInterval?
  let summaries: AgentSummaries
  private var summaryAvailable = false
  private var readingSummary: SummaryAgent?
  private var readingNumber = 0
  /// Why the summary being read is stopped. Nil when it ends by itself.
  private var stopReason: String?
  /// Why the summary being read got the local voice instead of the cloud one.
  private var localReason: String?
  /// A reading of generated speech, logged once at its end: only then is it known whether it sounded and in which voices.
  private var unlogged: (text: String, source: String, voice: String, resume: String?, start: Date)?
  /// A selection that waits for the key of a cloud provider, outside the player, so summaries go on.
  private var waitingSelection: (text: String, id: Int, hasKey: Bool)? {
    // Stop, the icon and the Escape monitor follow every way in and out of the wait.
    didSet { refreshReadingIcon() }
  }
  private var selectionRequests = 0
  private var report: ((Error) -> Void)?
  /// Counts accepted summaries, for the log.
  private var summaryCount = 0
  /// The keys of OpenAI and of Gemini.
  let keys: CloudKey, geminiKeys: CloudKey
  private let note: (String) -> Void
  /// Accepted summaries, in arrival order, waiting for the one player.
  private var waitingSummaries: [(agent: SummaryAgent, number: Int, text: String, session: String, resume: String?)] = []
  /// Pause was chosen. It also holds the queue when the paused item ends by itself.
  private var pauseRequested = false
  private var nextSummaryScheduled = false
  /// Runs after each summary, so that two in a row do not sound like one.
  private var gap: Task<Void, Never>?
  private let summaryGap: @Sendable () async throws -> Void
  private var watchdog: Task<Void, Never>?
  /// Manual reading was quiet at the last look, with nothing reported since.
  private var wasQuiet = false
  private let stallTimer: @Sendable () async throws -> Void
  private let confirmationAudio: @MainActor (String, CloudVoice) async throws -> Data
  private let speaker: Speaker
  let settingsDefaults: UserDefaults
  private weak var readingButton: NSButton?
  private let updater: Updater
  private let canReadSelection: @MainActor () -> Bool
  private let selectedText: @MainActor () async -> String?
  var holos = HolosWorker()

  init(speaker: Speaker? = nil, feedback: Speaker? = nil, updater: Updater? = nil,
       settingsDefaults: UserDefaults = .standard,
       canReadSelection: @escaping @MainActor () -> Bool = { SelectionReader.isTrusted(prompt: false) },
       selectedText: @escaping @MainActor () async -> String? = { await SelectionReader.selectedText() },
       // Longer than any summary takes to read. The suspending clock does not count sleep.
       stallTimer: @escaping @Sendable () async throws -> Void = {
         try await Task.sleep(for: .seconds(180), clock: .suspending)
       },
       summaryGap: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(1)) },
       confirmationAudio: @escaping @MainActor (String, CloudVoice) async throws -> Data = {
         // The key is already in memory after a cloud reading. A Stop never asks for it.
         try await CloudReader.audio(for: $0, voice: $1, quiet: true)
       },
       keys: CloudKey? = nil, geminiKeys: CloudKey? = nil,
       // Agent, number and outcome only: never the text.
       note: @escaping (String) -> Void = { log.notice("\($0, privacy: .public)") },
       report: ((Error) -> Void)? = nil) {
    self.report = report
    self.keys = keys ?? OpenAIReader.key
    self.geminiKeys = geminiKeys ?? GeminiReader.key
    self.note = note
    self.stallTimer = stallTimer
    self.summaryGap = summaryGap
    self.confirmationAudio = confirmationAudio
    self.canReadSelection = canReadSelection
    self.selectedText = selectedText
    voicePreference = VoicePreference(in: settingsDefaults)
    summaries = AgentSummaries(defaults: settingsDefaults)
    self.updater = updater ?? Updater()
    self.speaker = speaker ?? Speaker()
    self.feedback = feedback ?? Speaker()
    self.settingsDefaults = settingsDefaults
    translationPreference = TranslationPreference(in: settingsDefaults)
    sessionVoices = SessionVoices(in: settingsDefaults)
    super.init()
    self.speaker.onActivityChange = { [weak self] in self?.playbackChanged() }
    self.feedback.onActivityChange = { [weak self] in self?.playbackChanged() }
    self.keys.onChange = { [weak self] in self?.showKeyAccess() }
    self.geminiKeys.onChange = { [weak self] in self?.showKeyAccess() }
  }

  /// Never shown, because the app has no menu bar of its own. Without it Command-V does nothing in the fields of the keys.
  static func editMenu() -> NSMenu {
    let edit = NSMenu(title: "Edit")
    for (title, action, key) in [
      ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
      ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a"),
    ] { edit.addItem(withTitle: title, action: action, keyEquivalent: key) }
    let item = NSMenuItem(), main = NSMenu()
    item.submenu = edit
    main.addItem(item)
    return main
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.mainMenu = Self.editMenu()
    readingLog = ReadingLog()
    ReadingSpeed.migrate(in: .standard, preferMarin: voicePreference.cloudVoice == .openAI(.marin))
    if let previous = voicePreference.migrateToSharedVoice() {
      applyVoice(VoiceChoice(agent: nil, identifier: previous.identifier), upgrading: true)
    }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusBar.system.thickness + 2)
    statusItem = item
    bindReadingButton(item.button)
    if let button = item.button {
      button.target = self
      button.action = #selector(statusClicked(_:))
      button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }
    speaker.onAudioStart = { [weak self] in self?.logFirstAudio() }
    configurePlayback(home: FileManager.default.homeDirectoryForCurrentUser)
    refreshReadingIcon()
    speaker.loadDictionary()
    registerHotKey()
    // Quietly, so that Settings can already say when the key of a cloud voice needs access.
    for provider in CloudProvider.allCases where uses(provider) { checkKey(of: provider) }

    let trusted = SelectionReader.isTrusted(prompt: true)
    if !trusted {
      // The grant is given in System Settings, so look again whenever the user changes the app.
      NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(grantMayBeThere),
                                                        name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }
    log.notice("launched, accessibility trusted: \(trusted)")
  }

  private func registerHotKey() {
    hotKey = nil
    defer { watchChord() }
    guard summaries.appIsEnabled else { return }
    hotKey = HotKey(keyCode: UInt32(kVK_Escape), modifiers: UInt32(controlKey)) { [weak self] in
      self?.toggleReading()
    }
    if hotKey == nil {
      NSLog("chytanka: failed to register the Control-Escape hot key")
    }
  }

  /// Does nothing without the Accessibility grant, so it is repeated once the grant may be there.
  private func watchChord() { chord.isActive = statusItem != nil && !menuIsOpen && summaries.appIsEnabled }

  @objc private func grantMayBeThere() {
    guard SelectionReader.isTrusted(prompt: false) else { return }
    NSWorkspace.shared.notificationCenter.removeObserver(self, name: NSWorkspace.didActivateApplicationNotification, object: nil)
    watchChord()
    // A reading that began before the grant watches Escape in our own windows only.
    if escape.isActive {
      escape.isActive = false
      escape.isActive = true
    }
  }

  private func configurePlayback(home: URL) {
    do {
      try summaries.listen(home: home, unread: { [weak self] agent in
        self?.note("summary \(agent.argument) not read: its label must appear once and start the last paragraph")
      }, ended: { [weak self] session in
        self?.endSession(session)
      }, play: { [weak self] agent, text, hash, session in
        self?.readSummary(agent, text, session: hash, resume: session?.resumeCommand(for: agent))
      })
      summaryAvailable = true
    } catch {
      log.error("Agent summary listener unavailable")
    }
  }

  private func makeMenu() -> NSMenu {
    let menu = NSMenu()
    // Stop follows the playback, also while the menu is open.
    menu.autoenablesItems = false
    menu.delegate = self

    if let version = AboutInfo.version(in: Bundle.main.infoDictionary ?? [:]).map({ "v" + $0 }) {
      versionLabel.stringValue = version
      versionLabel.font = menu.font ?? .menuFont(ofSize: 0)
      versionLabel.setAccessibilityElement(false)
      versionLabel.sizeToFit()
      about.setAccessibilityLabel(aboutTitle + ", " + version)
    }
    about.target = self
    menu.addItem(about)
    menu.addItem(.separator())
    enabledItem.target = self
    enabledItem.action = #selector(toggleEnabled)
    menu.addItem(enabledItem)
    menu.addItem(.separator())

    let read = menu.addItem(withTitle: String(localized: "Read Selection"), action: #selector(toggleReading), keyEquivalent: "\u{1b}")
    read.keyEquivalentModifierMask = .control
    read.target = self
    pauseItem.keyEquivalentModifierMask = []
    pauseItem.target = self
    pauseItem.action = #selector(togglePause)
    menu.addItem(pauseItem)
    // Stop takes the place of Pause while Option is held, so the menu keeps its rows.
    stopItem.keyEquivalentModifierMask = .option
    stopItem.isAlternate = true
    stopItem.target = self
    stopItem.action = #selector(stopFromMenu)
    menu.addItem(stopItem)
    let voices = menu.addItem(withTitle: String(localized: "Voices"), action: nil, keyEquivalent: "")
    voicesMenu.autoenablesItems = false
    voicesMenu.delegate = self
    voices.submenu = voicesMenu
    let end = NSMenuItem.separator()
    menu.addItem(end)
    workingRows = [read, pauseItem, stopItem, voices, end]

    let settings = menu.addItem(withTitle: String(localized: "Settings…"), action: #selector(showSettings), keyEquivalent: ",")
    settings.target = self
    menu.addItem(updater.item)

    menu.addItem(.separator())

    menu.addItem(NSMenuItem(title: String(localized: "Quit Chytanka"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    showEnabled()
    return menu
  }

  /// Filled each time it opens, so new voices and a choice made in Settings show up.
  func menuNeedsUpdate(_ menu: NSMenu) {
    if menu === voicesMenu { fillVoices(menu) }
  }

  func menuWillOpen(_ menu: NSMenu) {
    guard menu !== voicesMenu else { return }
    // An open menu handles both shortcuts itself. Without this one press could act twice.
    menuIsOpen = true
    hotKey = nil
    watchChord()
    refreshReadingIcon()
    // Playback and update state can change while the menu is tracking.
    NotificationCenter.default.addObserver(self, selector: #selector(scheduleVersionLayout(_:)),
                                           name: NSMenu.didChangeItemNotification, object: menu)
    scheduleVersionLayout(nil)
  }

  @objc private func scheduleVersionLayout(_ notification: Notification?) {
    // AppKit creates or resizes the popup after updating the items.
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
    versionLabel.textColor = about.isHighlighted ? .selectedMenuItemTextColor : AboutVersionLabel.hintColor
    if versionLabel.superview !== content { content.addSubview(versionLabel) }
  }

  func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
    versionLabel.textColor = item === about ? .selectedMenuItemTextColor : AboutVersionLabel.hintColor
  }

  func menuDidClose(_ menu: NSMenu) {
    guard menu !== voicesMenu else { return }
    NotificationCenter.default.removeObserver(self, name: NSMenu.didChangeItemNotification, object: menu)
    versionLabel.removeFromSuperview()
    menuIsOpen = false
    if statusItem != nil { registerHotKey() }
    // AppKit may close the menu on Escape without choosing Pause.
    if isReading || isHeld, let event = NSApp.currentEvent, EscapeMonitor.matches(event) { escapeInMenu(event) }
    refreshReadingIcon()
  }

  private(set) lazy var aboutWindow: AboutWindow = {
    let window = AboutWindow(name: "Chytanka", info: Bundle.main.infoDictionary ?? [:])
    window.showUpdates = { [weak self] in self?.updater.show() }
    updater.onChange = { [weak self, weak window] in window?.offer(self?.updater.availableVersion) }
    return window
  }()

  @objc private func showAbout() {
    aboutWindow.offer(updater.availableVersion)
    // LSUIElement apps are not active by default; without this the window opens behind others.
    NSApp.activate(ignoringOtherApps: true)
    aboutWindow.makeKeyAndOrderFront(nil)
  }

  private var settingsBuilt = false
  private(set) lazy var settingsWindow: SettingsWindow = {
    let window = SettingsWindow()
    settingsBuilt = true
    window.delegate = self
    @MainActor func connect(_ control: NSControl, _ action: Selector) {
      control.target = self
      control.action = action
    }
    connect(window.speed, #selector(selectReadingSpeed))
    connect(window.translation, #selector(toggleTranslation))
    connect(window.enabled, #selector(toggleEnabled))
    connect(window.login, #selector(toggleLaunchAtLogin))
    connect(window.summaries, #selector(toggleAllSummaries))
    for controls in window.keys.values {
      // Return in a field saves too.
      connect(controls.field, #selector(saveTypedKeys))
      connect(controls.allow, #selector(allowKeyAccess(_:)))
    }
    connect(window.saveKeys, #selector(saveTypedKeys))
    connect(window.removeKey, #selector(removeStoredKey(_:)))
    connect(window.sessionVoices, #selector(toggleSessionVoices))
    connect(window.reviews, #selector(toggleReviews))
    for controls in window.agents.values {
      connect(controls.read, #selector(toggleSummaries(_:)))
      connect(controls.manage, #selector(manageHook(_:)))
    }
    connectVoicesPane(window)
    connectLogPane(window)
    refreshSettings(window)
    return window
  }()

  @objc private func showSettings() {
    if !settingsWindow.isVisible { settingsWindow.show(.general) }
    refreshSettings(settingsWindow)
    NSApp.activate(ignoringOtherApps: true)
    settingsWindow.makeKeyAndOrderFront(nil)
  }

  // A sample has its Stop button only here, and summaries wait for it.
  func windowWillClose(_ notification: Notification) {
    guard let window = notification.object as? SettingsWindow else { return }
    window.discardKeys()
    if sampleVoice != nil { feedback.stop() }
  }

  // A voice downloaded in System Settings shows up when the user comes back.
  func windowDidBecomeKey(_ notification: Notification) {
    if let window = notification.object as? SettingsWindow { refreshSettings(window) }
  }

  func refreshSettings(_ window: SettingsWindow) {
    window.select(ReadingSpeed.current(in: settingsDefaults))
    window.translation.state = translationPreference.isEnabled ? .on : .off
    window.enabled.state = summaries.appIsEnabled ? .on : .off
    refreshLoginItem(window)
    window.voiceUnavailable.isHidden = defaultVoice != nil || HolosVoice(identifier: voicePreference.identifier) == nil
    let locked = lockedProvider
    for provider in CloudProvider.allCases { window.show(keys(of: provider).access, of: provider) }
    window.show(keyAccess: locked.map { keys(of: $0).access } ?? .unknown, provider: locked ?? .openAI)
    window.summaries.state = summaries.isEnabled ? .on : .off
    window.show(summariesAvailable: summaryAvailable)
    window.show(connectionsAvailable: summaries.isEnabled)
    window.sessionVoices.state = sessionVoices.isEnabled ? .on : .off
    window.sessionVoices.isEnabled = summaries.isEnabled
    window.reviews.state = summaries[.review] ? .on : .off
    window.reviews.isEnabled = summaryAvailable && summaries.isEnabled
    refreshVoicesPane(window)
    refreshLogPane(window)
    let random = usesRandomVoices
    for (agent, controls) in window.agents {
      controls.read.state = summaries[agent] ? .on : .off
      controls.read.isEnabled = summaryAvailable && summaries.isEnabled
      rebuildVoices(controls.voice, for: agent)
      // The saved choice stays and works again once each session no longer has its own voice.
      controls.voice.isEnabled = !random && summaries.isEnabled
    }
  }

  /// Without a ready voice in the pool each agent is read with its own voice.
  private var usesRandomVoices: Bool { sessionVoices.isEnabled && !readyVoices.isEmpty }

  func keys(of provider: CloudProvider) -> CloudKey { provider == .gemini ? geminiKeys : keys }

  /// Whether text can go to this provider with the settings as they are now.
  private func uses(_ provider: CloudProvider) -> Bool {
    voicePreference.cloudVoice?.provider == provider || provider == .openAI && translationPreference.isEnabled
      || poolUses(provider) || !usesRandomVoices && SummaryAgent.allCases.contains {
        CloudVoice(identifier: voicePreference.effectiveIdentifier(for: $0))?.provider == provider
      }
  }

  /// A provider in use whose key cannot be read. Settings shows one at a time.
  private var lockedProvider: CloudProvider? {
    let used = CloudProvider.allCases.filter(uses)
    // The one with a button first.
    return used.first { keys(of: $0).access == .denied } ?? used.first { keys(of: $0).access == .missing }
  }

  /// Reads the key quietly, only to know whether it can be used.
  func checkKey(of provider: CloudProvider) {
    let keys = keys(of: provider)
    if keys.access == .unknown { Task { _ = try? await keys.value(interactive: false) } }
  }

  private func showKeyAccess() {
    guard settingsBuilt else { return }
    refreshSettings(settingsWindow)
  }

  /// The one click that may bring the Keychain dialog up. It sends nothing anywhere.
  @objc private func allowKeyAccess(_ sender: NSButton) {
    let keys = keys(of: CloudProvider.allCases[sender.tag])
    Task { _ = try? await keys.value(interactive: true) }
  }

  @objc private func togglePause() {
    if let event = NSApp.currentEvent, EscapeMonitor.matches(event) { escapeInMenu(event) } else { pauseOrResume() }
  }

  private func escapeInMenu(_ event: NSEvent) {
    guard event.timestamp != menuEscape else { return }
    menuEscape = event.timestamp
    pauseOrResume()
  }

  private func pauseOrResume() {
    // A selection still being copied or waiting for its key has no position to return to.
    guard canPause else { silence(); return }
    if speaker.isPaused || isHeld {
      pauseRequested = false
      speaker.resume()
      playNextSummary()
    } else {
      pauseRequested = speaker.isSpeaking || isBetweenSummaries
      speaker.pause()
    }
    refreshReadingIcon()
  }

  @objc private func selectReadingSpeed() {
    let speed = settingsWindow.selectedSpeed
    speed.save(in: settingsDefaults)
    settingsWindow.select(speed)
  }

  private var canPause: Bool { speaker.isSpeaking || isHeld || isBetweenSummaries }

  private var isReading: Bool {
    // A selection still waiting for its key can be stopped like one being read.
    speaker.isSpeaking || (selectionInFlight && !selectionCancelled) || waitingSelection != nil || isBetweenSummaries
  }

  @objc private func statusClicked(_ button: NSStatusBarButton) {
    statusMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
  }

  @objc private func stopFromMenu() {
    // Option-Escape stops silently, like Control-Escape. Only a chosen Stop row is confirmed aloud.
    if let event = NSApp.currentEvent, event.type == .keyDown, event.keyCode == UInt16(kVK_Escape) { silence(); return }
    // During an agent summary Stop means silence. Only your own reading is confirmed aloud.
    // Nothing was heard of a selection that still waits for its key, so there is nothing to confirm.
    if readingSummary != nil || isHeld || isBetweenSummaries || (waitingSelection != nil && !speaker.isSpeaking) { silence(); return }
    let active = isReading
    // The confirmation would need another voice.
    if HolosVoice(identifier: voicePreference.identifier) != nil { silence(); return }
    let voice = voicePreference.identifier
    let cloud = speaker.activeCloudVoice ?? (selectionInFlight ? voicePreference.cloudVoice : nil)
    silence()
    guard active else { return }
    // Gemini needs more than a second for any phrase, so it could only be paid for and thrown away.
    confirmation.start(useCloud: cloud?.provider == .openAI) { [confirmationAudio] phrase in
      guard let cloud else { throw OpenAIReader.Failure.unavailable }
      return try await confirmationAudio(phrase, cloud)
    } play: { [weak self] audio in
      try self?.feedback.playCloudAudio(audio, speed: .normal)
      // The player reports nothing when it starts, and summaries may be waiting for it.
      self?.playbackChanged()
    } local: { [weak self] phrase in
      self?.feedback.speak(phrase, voiceIdentifier: cloud == nil ? voice : nil, speed: .normal)
    }
  }

  @objc private func toggleReading() {
    if isReading || isHeld {
      silence()
    } else {
      readSelection()
    }
  }

  func bindReadingButton(_ button: NSButton?) {
    readingButton = button
    if let button { iconView.pin(to: button) }
    refreshReadingIcon()
  }

  /// Quitting ends the reading, so that its line reaches the log.
  func applicationWillTerminate(_ notification: Notification) { speaker.stop() }

  private func playbackChanged() {
    if !speaker.isSpeaking {
      logReading()
      endSummary()
    }
    if sampleVoice != nil, !feedback.isSpeaking {
      sampleVoice = nil
      refreshVoicesPane(settingsWindow)
    }
    refreshReadingIcon()
    // Deferred: this is called from inside the player, also while it is being restarted.
    guard !nextSummaryScheduled else { return }
    nextSummaryScheduled = true
    Task { @MainActor [weak self] in
      self?.nextSummaryScheduled = false
      self?.playNextSummary(progressed: true)
    }
  }

  @objc private func toggleEnabled() {
    summaries.appIsEnabled.toggle()
    if !summaries.appIsEnabled {
      dropWaiting("off")
      if readingSummary != nil { stopReason = "off" }
      silence()
      holos.shutDown()
    }
    // An open menu registers the shortcut when it closes.
    if statusItem != nil && !menuIsOpen { registerHotKey() }
    showEnabled()
    if settingsBuilt { refreshSettings(settingsWindow) }
  }

  private func showEnabled() {
    enabledItem.state = summaries.appIsEnabled ? .on : .off
    for item in workingRows { item.isHidden = !summaries.appIsEnabled }
    refreshReadingIcon()
  }

  private func refreshReadingIcon() {
    let busy = isReading || isHeld
    let paused = speaker.isPaused || isHeld
    stopItem.isEnabled = busy
    pauseItem.isEnabled = canPause
    pauseItem.title = paused ? String(localized: "Resume") : String(localized: "Pause")
    // Only a running copy watches the keyboard, and only while there is something to pause or stop.
    escape.isActive = statusItem != nil && busy && !menuIsOpen
    guard let button = readingButton else { return }
    iconView.show(paused ? .paused : (busy ? .reading : .idle), icons)
    // Gray while the app is off: #919191 on white, #6c6c6c on black.
    iconView.alphaValue = summaries.appIsEnabled ? 1 : 0.43
    let status = paused ? String(localized: "Paused") : String(localized: "Chytanka is reading")
    button.setAccessibilityLabel(!summaries.appIsEnabled ? String(localized: "Chytanka is off") : busy ? status : "Chytanka")
    button.toolTip = String(localized: "Open Chytanka menu")
  }

  /// Every accepted summary is read once, in arrival order, one after another.
  func readSummary(_ agent: SummaryAgent, _ text: String, session: String = "", resume: String? = nil) {
    guard summaries.isReading(agent) else { return }
    summaryCount += 1
    // A session can be resumed under the same id.
    endedSessions.remove(session)
    waitingSummaries.append((agent, summaryCount, text, session, resume))
    playNextSummary()
  }

  func endSession(_ session: String) {
    endedSessions.insert(session)
    freeEndedSessions()
  }

  private func freeEndedSessions() {
    for session in endedSessions where !waitingSummaries.contains(where: { $0.session == session }) {
      sessionVoices.end(session)
      endedSessions.remove(session)
    }
  }

  /// A sample needs a quiet player.
  var canPlaySample: Bool {
    summaries.appIsEnabled && !speaker.isSpeaking && !selectionInFlight && !confirmation.isPending
  }

  /// Paused between two items: nothing sounds and the queue waits for Resume.
  private var isHeld: Bool { pauseRequested && !speaker.isSpeaking && !waitingSummaries.isEmpty }

  /// The short silence before the next summary. Stop, Escape and Pause work as during reading.
  private var isBetweenSummaries: Bool { gap != nil && !speaker.isSpeaking && !waitingSummaries.isEmpty }

  /// Manual reading and spoken status messages come first.
  private var isPlayerBusy: Bool {
    speaker.isSpeaking || selectionInFlight || feedback.isSpeaking || confirmation.isPending
  }

  private func playNextSummary(progressed: Bool = false) {
    // A selection that got its key goes before the next summary, once the current one ended.
    if let selection = waitingSelection, selection.hasKey, !isPlayerBusy {
      waitingSelection = nil
      pauseRequested = false
      speakSelection(selection.text)
    }
    if !speaker.isSpeaking && waitingSummaries.isEmpty { pauseRequested = false }
    // An item that cannot start leaves the player free, so the loop goes on to the next one.
    while gap == nil && !pauseRequested && !isPlayerBusy && !waitingSummaries.isEmpty {
      let next = waitingSummaries.removeFirst()
      note(Self.line(next.agent, next.number, "start"))
      startSummary(next.agent, next.number, next.text, session: next.session, resume: next.resume)
      freeEndedSessions()
      // Set after the start, which first stops the player and reports that.
      if speaker.isSpeaking {
        readingSummary = next.agent
        readingNumber = next.number
      } else {
        note(Self.line(next.agent, next.number, "end skipped"))
      }
    }
    refreshReadingIcon()
    watchPlayback(restart: progressed)
  }

  /// The voice and speed are the ones chosen when the item starts.
  private func startSummary(_ agent: SummaryAgent, _ number: Int, _ text: String, session: String, resume: String?) {
    speaker.clearCompletion()
    let speed = ReadingSpeed.current(in: settingsDefaults)
    // A cloud voice without its key stays with the session, and Lesya reads for it as after any cloud failure.
    let own = sessionVoices.isEnabled ? sessionVoices.voice(for: session, among: readyVoices, keeps: keepsVoice) : nil
    if let voice = HolosVoice(identifier: own ?? voicePreference.effectiveIdentifier(for: agent)) {
      readHolos(text, voice: voice) { _ in log.error("Agent summary playback failed") }
      recordAtEnd(text, source: agent.name, voice: voice.identifier, resume: resume)
      return
    }
    let voice = own.map { id in CloudVoice(identifier: id).map { .cloud($0) } ?? .local(id) }
      ?? voicePreference.summaryVoice(for: agent, localVoices: { Speaker.ukrainianVoices().map(\.identifier) })
    switch voice {
    case .cloud(let cloud):
      // Gemini limits requests per minute, and several agents can finish at once: one summary, one request.
      let sentences = cloud.provider == .gemini ? Self.whole(text) : SentenceSplitter.stream(text)
      speaker.read(sentences, voice: .cloud(cloud), speed: speed, summary: true,
                   recover: { [weak self] error in self?.readLocally(agent, number, text, after: error) ?? false }) { _ in
        log.error("Agent summary playback failed")
      }
      recordAtEnd(text, source: agent.name, voice: cloud.identifier, resume: resume)
    case .local(let identifier):
      record(text, source: agent.name, voice: identifier, resume: resume)
      speaker.speak(text, voiceIdentifier: identifier, speed: speed)
    case .unavailable:
      return
    }
  }

  private static func whole(_ text: String) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { continuation in
      continuation.yield(text)
      continuation.finish()
    }
  }

  /// The cloud could not read this summary to the end: the local voice reads what was not heard
  /// yet, once. The saved voice choice stays as it is. Sentences heard to the end are not repeated.
  private func readLocally(_ agent: SummaryAgent, _ number: Int, _ text: String, after error: Error) -> Bool {
    guard readingSummary == agent, readingNumber == number else { return false }
    let rest = SentenceSplitter.split(text).dropFirst(speaker.finishedSentences).joined(separator: " ")
    guard !rest.isEmpty else { return false }
    let reason: String
    switch error {
    case OpenAIReader.Failure.noKey, GeminiReader.Failure.noKey: reason = "no key"
    case OpenAIReader.Failure.keyDenied, GeminiReader.Failure.keyDenied: reason = "no access to the key"
    case is Speaker.StartTimeout: reason = "cloud too slow"
    default: reason = "cloud failed"
    }
    let heard = speaker.hasSounded
    var entry = unlogged
    // Restarting the player reports an end that is not the end of this summary.
    readingSummary = nil
    unlogged = nil
    speaker.speak(rest, voiceIdentifier: nil, speed: ReadingSpeed.current(in: settingsDefaults))
    readingSummary = agent
    guard speaker.isSpeaking else {
      if heard { unlogged = entry }
      logReading()
      endSummary()
      return false
    }
    localReason = reason
    let local = Self.voiceTitle(nil)
    entry?.source = "\(agent.name) (\(reason))"
    if heard { entry?.voice += ", " + local } else { entry?.voice = local }
    unlogged = entry
    // Paused while the request was on its way: the local reading waits too.
    if pauseRequested { speaker.pause() }
    return true
  }

  /// The name of a voice where no group title stands above it. Without an identifier the first local voice reads.
  private static func voiceTitle(_ identifier: String?) -> String {
    if let cloud = CloudVoice(identifier: identifier) { return "\(cloud.provider.name) · \(cloud.name) (AI)" }
    if let holos = HolosVoice(identifier: identifier) { return holos.name }
    let voices = Speaker.ukrainianVoices()
    return (voices.first { $0.identifier == identifier } ?? voices.first).map(Speaker.title)
      ?? String(localized: "No Ukrainian voice installed")
  }

  private func record(_ text: String, source: String, voice: String?, resume: String? = nil) {
    record(text, source: source, voiceTitle: Self.voiceTitle(voice), resume: resume)
  }

  /// Called right after the reading starts: the start first reports the end of the previous one.
  private func recordAtEnd(_ text: String, source: String, voice: String?, resume: String? = nil) {
    unlogged = (text, source, Self.voiceTitle(voice), resume, Date())
  }

  /// A reading stopped before its first sound leaves no line.
  private func logReading() {
    guard let entry = unlogged else { return }
    unlogged = nil
    guard speaker.hasSounded || localReason != nil else { return }
    record(entry.text, source: entry.source, voiceTitle: entry.voice, resume: entry.resume, at: entry.start)
  }

  private func record(_ text: String, source: String, voiceTitle: String, resume: String?, at date: Date = Date()) {
    do { try readingLog?.append(source: source, voice: voiceTitle, characters: text.count, resume: resume, at: date) }
    catch { log.error("reading log: \(error.localizedDescription, privacy: .public)") }
    if settingsBuilt { refreshLogPane(settingsWindow) }
  }

  private static func line(_ agent: SummaryAgent, _ number: Int, _ outcome: String) -> String {
    "summary \(number) \(agent.argument) \(outcome)"
  }

  private func endSummary() {
    defer { stopReason = nil }
    guard let agent = readingSummary else { return }
    readingSummary = nil
    let outcome = stopReason ?? (speaker.completed ? "finished" : "failed")
    note(Self.line(agent, readingNumber, "end " + outcome + (localReason.map { " (local voice: \($0))" } ?? "")))
    localReason = nil
    startGap()
  }

  private func startGap() {
    gap?.cancel()
    gap = Task { [weak self, summaryGap] in
      do { try await summaryGap() } catch { return }
      guard let self, !Task.isCancelled else { return }
      self.gap = nil
      self.playNextSummary()
    }
  }

  private func dropWaiting(_ reason: String, where matches: (SummaryAgent) -> Bool = { _ in true }) {
    for item in waitingSummaries where matches(item.agent) { note(Self.line(item.agent, item.number, "end " + reason)) }
    waitingSummaries.removeAll { matches($0.agent) }
    freeEndedSessions()
  }

  /// Frees the queue when a voice never reports that it finished, for example after an audio
  /// device change. Manual reading is stopped only when it has gone quiet, never while it sounds.
  private func watchPlayback(restart: Bool) {
    let stuckSummary = readingSummary != nil && speaker.isSpeaking && !speaker.isPaused
    // A spoken message and manual reading matter here only while summaries wait for them.
    let stuckOther = !waitingSummaries.isEmpty
      && (feedback.isSpeaking || readingSummary == nil && speaker.isSpeaking && !speaker.isPaused)
    if restart || !(stuckSummary || stuckOther) {
      watchdog?.cancel()
      watchdog = nil
      wasQuiet = false
    }
    guard watchdog == nil, stuckSummary || stuckOther else { return }
    watchdog = Task { [weak self, stallTimer] in
      do { try await stallTimer() } catch { return }
      guard let self, !Task.isCancelled else { return }
      self.watchdog = nil
      if self.readingSummary == nil && self.feedback.isSpeaking {
        self.feedback.stop()
      } else if self.readingSummary != nil || self.speaker.isStalled && self.wasQuiet {
        if self.readingSummary != nil { self.stopReason = "stalled" }
        self.speaker.stop()
      } else {
        // Look again later. One quiet look can fall between a sentence that just ended and
        // the report of it, which is still on its way.
        self.wasQuiet = self.speaker.isStalled
        self.watchPlayback(restart: false)
        return
      }
      log.error("Playback did not finish, moving on")
    }
  }

  /// Every voice that reads on this Mac and costs nothing.
  var localVoices: [String] {
    var voices = Speaker.ukrainianVoices().map(\.identifier)
    voices += holos.paths.voices.map(\.identifier)
    return voices
  }

  @objc private func toggleSessionVoices() {
    sessionVoices.isEnabled = settingsWindow.sessionVoices.state == .on
    checkCloudPoolKey()
    freeUnusedHolos()
    refreshSettings(settingsWindow)
  }

  private func setSummaries(_ agent: SummaryAgent, enabled: Bool) {
    summaries[agent] = enabled
    guard !enabled else { return }
    dropWaiting("off") { $0 == agent }
    if readingSummary == agent {
      stopReason = "off"
      stopReading()
    }
    playNextSummary()
  }

  @objc private func toggleAllSummaries() {
    summaries.isEnabled = settingsWindow.summaries.state == .on
    if !summaries.isEnabled {
      // Reading a selection goes on. Only summaries stop.
      dropWaiting("off")
      if readingSummary != nil {
        stopReason = "off"
        stopReading()
      }
      playNextSummary()
    }
    refreshSettings(settingsWindow)
  }

  @objc private func toggleSummaries(_ sender: NSButton) {
    guard let agent = SummaryAgent(rawValue: UInt8(sender.tag)) else { return }
    defer { refreshSettings(settingsWindow) }
    let enable = !summaries[agent]
    guard agent != .pi || !enable || allowsCloudVoice(for: agent) else { return }
    setSummaries(agent, enabled: enable)
  }

  /// True at once for a local voice. The user may change the voice while the question is open.
  private func allowsCloudVoice(for agent: SummaryAgent) -> Bool {
    guard let voice = CloudVoice(identifier: voicePreference.effectiveIdentifier(for: agent)) else { return true }
    return confirmCloudVoice(voice, agent: agent, upgrading: false)
      && voicePreference.effectiveIdentifier(for: agent) == voice.identifier
  }

  @objc private func toggleReviews() {
    defer { refreshSettings(settingsWindow) }
    let enable = !summaries[.review]
    guard !enable || allowsCloudVoice(for: .review) else { return }
    setSummaries(.review, enabled: enable)
  }

  private static func piCloudNotice(_ provider: CloudProvider) -> String {
    String(format: String(localized: "Even if Pi runs locally with Ollama, Chytanka sends the summary to %@ for speech and uses API credits. Choose Lesya for local speech."), provider.name)
  }
  private static let piInstructions = String(localized: "Start a new Pi session or run /reload in Pi.")
  private static let claudeInstructions = String(localized: "Restart Claude Code. When both readers are on, put Chytanka first and Lesya last in separate paragraphs.")

  @objc private func manageHook(_ sender: NSButton) {
    defer { refreshSettings(settingsWindow) }
    guard let agent = SummaryAgent(rawValue: UInt8(sender.tag)),
          let adapter = Bundle.main.url(forResource: "agent-stop", withExtension: "py") else { return }
    let home = FileManager.default.homeDirectoryForCurrentUser
    NSApp.activate(ignoringOtherApps: true)
    do {
      let plan = try AgentHook(agent: agent, home: home, adapter: adapter)
      let action = plan.connected ? String(localized: "Disconnect") : String(localized: "Connect")
      let preview = NSAlert()
      preview.messageText = "\(action) \(agent.name)?"
      var details = [plan.file.path + (agent == .pi ? " → before_agent_start / agent_settled / session_shutdown" : " → hooks.Stop")]
      if agent == .pi {
        details.append(String(localized: "Pi loads this TypeScript extension in every session. It calls Chytanka’s local Python adapter."))
        details.append(Self.piInstructions)
      }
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
      if let end = plan.endCommand {
        details.append("hooks.SessionEnd\n" + (plan.connected ? "− " : "+ ") + end)
      }
      if let backup = plan.backup {
        details.append(String(localized: "Backup before saving") + "\n" + backup.path)
      } else {
        details.append(String(localized: "This will create a new file."))
      }
      if !plan.connected {
        details.append(String(localized: "At each prompt the agent receives the current speech settings. Only a separate paragraph starting with ♆ is read (up to 600 characters)."))
        if agent == .codex {
          details.append(String(localized: "Review the commands in /hooks before enabling Codex CLI summaries."))
        } else if agent == .claude {
          details.append(Self.claudeInstructions)
        }
        if let provider = CloudVoice(identifier: voicePreference.effectiveIdentifier(for: agent))?.provider {
          details.append(agent == .pi ? Self.piCloudNotice(provider) :
            String(format: String(localized: "With a cloud voice selected, enabled summaries are sent to %@ and use API credits."), provider.name))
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
        instructions.append(String(localized: "Connected. Now check Read Summaries for this agent."))
        if agent == .claude { instructions.append(Self.claudeInstructions) }
        if agent == .codex {
          instructions.append(String(localized: "Restart Codex CLI and review the commands in /hooks."))
        }
      } else if agent == .pi {
        instructions.append(String(localized: "Disconnected."))
      } else {
        instructions.append(String(localized: "Disconnected. Restart the agent to reload its hooks."))
      }
      if agent == .pi { instructions.append(Self.piInstructions) }
      result.informativeText = instructions.joined(separator: "\n")
      result.runModal()
    } catch {
      let alert = NSAlert()
      alert.messageText = String(localized: "Hook settings could not be saved")
      if case AgentHook.Failure.conflict = error {
        alert.informativeText = String(localized: "A custom or duplicate reader needs review. No hook was changed.")
      } else if agent == .pi {
        alert.informativeText = String(localized: "Check the Pi extension folder and its permissions, then try again.")
      } else {
        alert.informativeText = String(localized: "Check the JSON file, permissions and concurrent edits, then try again.")
      }
      alert.runModal()
    }
  }

  private func readSelection() {
    // Let the copying of the selection finish even after Stop.
    guard !selectionInFlight, summaries.appIsEnabled else { return }
    waitingSelection = nil
    confirmation.cancel()
    feedback.stop()
    speaker.clearCompletion()
    guard canReadSelection() else {
      log.error("read requested without accessibility permission")
      showAccessibilityAlert()
      return
    }
    watchChord()
    selectionInFlight = true
    selectionCancelled = false
    readRequestedAt = .now
    refreshReadingIcon()
    Task { @MainActor in
      defer {
        selectionInFlight = false
        playbackChanged()
      }
      let text = await selectedText()
      guard !selectionCancelled else { return }
      guard let text else {
        readRequestedAt = nil
        log.notice("no selected text found")
        NSSound.beep()
        return
      }
      speakSelection(LineWrap.joined(text))
    }
  }

  private func speakSelection(_ text: String) {
    let speed = ReadingSpeed.current(in: settingsDefaults)
    // Stays on this Mac, so an English selection is not sent for translation either.
    if let voice = HolosVoice(identifier: voicePreference.identifier) {
      readRoute = "local HolosTTS, \(text.count) characters"
      readHolos(text, voice: voice) { [weak self] error in
        self?.readRequestedAt = nil
        self?.showHolosError(error)
      }
      recordAtEnd(text, source: "Selection", voice: voice.identifier)
      return
    }
    let cloudVoice = voicePreference.cloudVoice
    let translate = SelectionLanguage.needsTranslation(text, enabled: translationPreference.isEnabled)
    readRoute = "\(translate ? "translated" : "original") \(cloudVoice?.name ?? "local"), \(text.count) characters"
    log.notice("reading: \(self.readRoute, privacy: .public)")
    guard translate || cloudVoice != nil else {
      record(text, source: "Selection", voice: voicePreference.identifier)
      speaker.speak(text, voiceIdentifier: voicePreference.identifier, speed: speed)
      return
    }
    guard OpenAIReader.fitsLimit(text) else {
      selectionInFlight = false
      refreshReadingIcon()
      readRequestedAt = nil
      showCloudError(CloudReader.tooLong(translate ? .openAI : cloudVoice?.provider ?? .openAI))
      return
    }
    // Translation alone never brings the Keychain dialog up: only a cloud voice may.
    // With both keys missing the selection comes back here after the first one.
    if let provider = [translate ? .openAI : nil, cloudVoice?.provider].compactMap({ $0 }).first(where: { !keys(of: $0).isReady }) {
      askForKey(of: provider, text, interactive: cloudVoice?.provider == provider)
      return
    }
    let sentences = translate ? OpenAIReader.translation(of: text) : SentenceSplitter.stream(text)
    let voice: Speaker.Voice = cloudVoice.map { .cloud($0) } ?? .local(identifier: voicePreference.identifier)
    speaker.read(sentences, voice: voice, speed: speed) { [weak self] error in
      self?.readRequestedAt = nil
      self?.showCloudError(error)
    }
    recordAtEnd(text, source: translate ? "Selection, translated by OpenAI" : "Selection", voice: voicePreference.identifier)
  }

  private func askForKey(of provider: CloudProvider, _ text: String, interactive: Bool) {
    selectionRequests += 1
    let id = selectionRequests
    waitingSelection = (text, id, false)
    Task { @MainActor in
      do { _ = try await keys(of: provider).value(interactive: interactive) }
      catch {
        guard waitingSelection?.id == id else { return }
        waitingSelection = nil
        readRequestedAt = nil
        showCloudError(error)
        return
      }
      guard waitingSelection?.id == id else { return }
      waitingSelection?.hasKey = true
      playNextSummary()
    }
  }

  /// Frees the model once neither the shared voice nor any agent or session uses it.
  func freeUnusedHolos() {
    let inUse = sessionVoices.isEnabled && pooledVoices.contains { HolosVoice(identifier: $0) != nil } || ([nil] + SummaryAgent.allCases).contains {
      HolosVoice(identifier: voicePreference.effectiveIdentifier(for: $0)) != nil
    }
    if !inUse && !speaker.isSpeaking && sampleVoice == nil { holos.shutDown() }
  }

  private func readHolos(_ text: String, voice: HolosVoice, onError: @escaping (Error) -> Void) {
    let worker = holos
    speaker.read(SentenceSplitter.stream(text), voice: .generated { try await worker.audio($0, voice: voice) },
                 speed: ReadingSpeed.current(in: settingsDefaults), onError: onError)
  }

  func showHolosError(_ error: Error) {
    if let report { report(error); return }
    Self.afterThisJob {
      NSApp.activate(ignoringOtherApps: true)
      let alert = NSAlert()
      alert.messageText = String(localized: "Reading unavailable")
      alert.informativeText = error.localizedDescription
      alert.runModal()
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
    defer { settingsWindow.translation.state = translationPreference.isEnabled ? .on : .off }
    if translationPreference.isEnabled {
      translationPreference.isEnabled = false
      return
    }
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = String(localized: "Translate English selections with OpenAI?")
    alert.informativeText = String(localized: "When this is on, Chytanka sends each selection it recognizes as English to OpenAI, using your API key and credits, and reads the Ukrainian translation sentence by sentence. Ukrainian and mixed text is read as is and is not sent for translation. Turn this off at any time in Settings.")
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

  /// Stop and Control-Escape mean silence: waiting summaries are dropped too.
  private func silence() {
    waitingSelection = nil
    dropWaiting("stopped")
    pauseRequested = false
    stopReading()
  }

  /// Stops only what is playing now. The queue goes on.
  private func stopReading() {
    if readingSummary != nil && stopReason == nil { stopReason = "stopped" }
    confirmation.cancel()
    feedback.stop()
    if selectionInFlight { selectionCancelled = true }
    readRequestedAt = nil
    speaker.stop()
    refreshReadingIcon()
  }

  private struct VoiceChoice {
    let agent: SummaryAgent?
    let identifier: String?
  }

  private func rebuildVoices(_ popup: NSPopUpButton, for agent: SummaryAgent) {
    guard let menu = popup.menu else { return }
    fillVoices(menu, for: agent, showsChoice: true)
    popup.select(menu.items.first { $0.state == .on })
    popup.synchronizeTitleAndSelectedItem()
  }

  /// The default voice that the lists mark. Nil while the chosen one is gone: no other voice stands in for it there.
  var defaultVoice: String? {
    let selected = voicePreference.identifier
    if CloudVoice(identifier: selected) != nil { return selected }
    if let voice = HolosVoice(identifier: selected) { return holos.paths.voices.contains(voice) ? selected : nil }
    let voices = Speaker.ukrainianVoices()
    return (voices.first { $0.identifier == selected } ?? voices.first)?.identifier
  }

  /// Voices are grouped by provider and then by category. A closed pop-up button can show only an item of its own
  /// list, so `showsChoice` puts the chosen voice there too.
  private func fillVoices(_ menu: NSMenu, for agent: SummaryAgent? = nil, showsChoice: Bool = false) {
    menu.removeAllItems()
    let voices = Speaker.ukrainianVoices()
    let selected: String?
    if let agent { selected = voicePreference.overrideIdentifier(for: agent) }
    else { selected = voicePreference.identifier }
    let local = voices.first { $0.identifier == selected }
    let cloud = CloudVoice(identifier: selected)
    func add(_ title: String, _ id: String?, checked: Bool, to menu: NSMenu = menu) {
      let item = menu.addItem(withTitle: title, action: #selector(selectVoice(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = VoiceChoice(agent: agent, identifier: id)
      item.state = checked ? .on : .off
    }
    var isOther = cloud != nil
    let isReady = holos.paths.problem == nil
    let personal = isReady ? holos.paths.personalVoices : [], presets = isReady ? holos.paths.presetVoices : []
    isOther = isOther || (personal + presets).contains { $0.identifier == selected }
    // It is not replaced, so the list must not show Lesya as chosen.
    let isGone = !isOther && HolosVoice(identifier: selected) != nil
    if agent != nil {
      add(String(localized: "Use Default Voice"), nil, checked: selected == nil)
      if selected != nil && local == nil && !isOther {
        let missing = menu.addItem(withTitle: String(localized: "Selected voice unavailable"), action: nil, keyEquivalent: "")
        missing.state = .on
      }
      menu.addItem(.separator())
    } else if isGone {
      let missing = menu.addItem(withTitle: String(localized: "Selected voice unavailable"), action: nil, keyEquivalent: "")
      missing.state = .on
      menu.addItem(.separator())
    }
    let chosen = agent == nil ? defaultVoice : local?.identifier ?? (isOther ? selected : nil)
    if showsChoice, let chosen {
      add(Self.voiceTitle(chosen), chosen, checked: true)
      menu.addItem(.separator())
    }
    func addGroup(_ title: String, _ voices: [(name: String, identifier: String)], to parent: NSMenu = menu) {
      let item = parent.addItem(withTitle: title, action: nil, keyEquivalent: "")
      let submenu = NSMenu()
      for voice in voices { add(voice.name, voice.identifier, checked: voice.identifier == chosen, to: submenu) }
      item.submenu = submenu
      item.state = voices.contains { $0.identifier == chosen } ? .on : .off
    }
    if voices.isEmpty {
      menu.addItem(withTitle: String(localized: "No Ukrainian voice installed"), action: nil, keyEquivalent: "").isEnabled = false
    } else {
      addGroup("Apple (TTS)", voices.map { (Speaker.title(of: $0), $0.identifier) })
    }
    for (title, group) in [(String(localized: "Holosy (only on this Mac)"), personal), (String(localized: "HolosTTS (only on this Mac)"), presets)]
    where !group.isEmpty {
      addGroup(title, group.map { ($0.name, $0.identifier) })
    }
    addGroup("\(CloudProvider.openAI.name) (AI)", CloudProvider.openAI.voices.map { ($0.name, $0.identifier) })
    let gemini = menu.addItem(withTitle: "\(CloudProvider.gemini.name) (AI)", action: nil, keyEquivalent: "")
    let categories = NSMenu()
    for category in GeminiVoice.categories {
      addGroup(category.name, category.voices.map { ($0.name, $0.identifier) }, to: categories)
    }
    gemini.submenu = categories
    gemini.state = cloud?.provider == .gemini ? .on : .off
  }

  @objc private func selectVoice(_ sender: NSMenuItem) {
    // A declined choice must not stay visible in the pop-up button.
    defer { if settingsBuilt { refreshSettings(settingsWindow) } }
    if let choice = sender.representedObject as? VoiceChoice { choose(choice) }
  }

  /// The star in Settings makes the same choice as the Voices menu.
  func selectDefaultVoice(_ identifier: String) {
    defer { refreshSettings(settingsWindow) }
    choose(VoiceChoice(agent: nil, identifier: identifier))
  }

  private func choose(_ choice: VoiceChoice) {
    if let voice = HolosVoice(identifier: choice.identifier), let problem = holos.paths.problem(for: voice) {
      showHolosError(HolosWorker.Failure.unavailable(problem))
      return
    }
    applyVoice(choice)
    freeUnusedHolos()
  }

  private func applyVoice(_ choice: VoiceChoice, upgrading: Bool = false) {
    let changed = voicePreference.select(choice.identifier, for: choice.agent) { voice in
      confirmCloudVoice(voice, agent: choice.agent, upgrading: upgrading)
    }
    guard changed else { return }
    if let provider = CloudVoice(identifier: choice.identifier)?.provider { checkKey(of: provider) }
    // A summary ends in the voice it started with, and the next one takes the new voice.
    // Only a selection read by the shared voice stops.
    if choice.agent == nil, readingSummary == nil, speaker.activeCloudVoice != nil || selectionInFlight {
      stopReading()
    }
  }

  private func confirmCloudVoice(_ voice: CloudVoice, agent: SummaryAgent?, upgrading: Bool) -> Bool {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    var details = [String]()
    if upgrading {
      details.append(String(localized: "The default voice now covers selections and agent summaries. Chytanka has selected a local default for safety."))
    }
    if let agent {
      alert.messageText = String(format: String(localized: "Use %@ %@ for %@ summaries?"), voice.provider.name, voice.name, agent.name)
      if agent == .pi {
        details.append(Self.piCloudNotice(voice.provider))
      } else {
        details.append(String(format: String(localized: "When enabled, %@ summaries will automatically be sent to %@ and use API credits."), agent.name, voice.provider.name))
      }
    } else {
      alert.messageText = String(format: String(localized: "Use %@ %@ as the default voice?"), voice.provider.name, voice.name)
      details.append(String(format: String(localized: "Selected text will be sent to %@ and use API credits."), voice.provider.name))
      for source in SummaryAgent.allCases where voicePreference.overrideIdentifier(for: source) == nil {
        details.append(String(format: String(localized: "When enabled, %@ summaries will automatically be sent to %@ and use API credits."), source.name, voice.provider.name))
      }
    }
    if let notice = Self.dataNotice(voice.provider) { details.append(notice) }
    if agent == nil, voice.provider == .openAI {
      details.append(String(localized: "Choosing Stop while OpenAI reads your selection also sends the fixed confirmation “Зупиняюся.” to OpenAI and uses API credits."))
    }
    alert.informativeText = details.joined(separator: "\n\n")
    alert.addButton(withTitle: upgrading ? String(localized: "Keep Local Voice") : String(localized: "Cancel"))
    alert.addButton(withTitle: Self.useTitle(voice.provider))
    return alert.runModal() == .alertSecondButtonReturn
  }

  static func useTitle(_ provider: CloudProvider) -> String { String(format: String(localized: "Use %@"), provider.name) }

  /// What the user should know about the provider besides the price.
  static func dataNotice(_ provider: CloudProvider) -> String? {
    guard provider == .gemini else { return nil }
    return String(localized: "Without billing in Google AI Studio, Google may use the text to improve its products, and people may read it. Turn billing on for the project of your key before you send anything private. Chytanka does not limit the cost.")
  }

  /// Stops what needs the removed key, and nothing of the other provider.
  func stopUsing(_ provider: CloudProvider) {
    // A selection still being copied would be read by Lesya in place of the voice that is going away.
    // One that turns out to need only the translation says itself that the key is missing.
    let selection = selectionInFlight && voicePreference.cloudVoice?.provider == provider
    if speaker.activeCloudVoice?.provider == provider || selection { stopReading() }
    // Without a sample the player of short messages holds the spoken Stop, which only OpenAI makes.
    if (sampleVoice.map { CloudVoice(identifier: $0)?.provider == provider } ?? (provider == .openAI)) {
      confirmation.cancel()
      feedback.stop()
    }
  }

  /// Saves every key typed on the API tab. A key that Keychain refuses stays in its field.
  @objc private func saveTypedKeys() {
    var failure: Error?
    for (provider, key) in settingsWindow.typedKeys {
      do {
        try storeKey(key, provider)
        settingsWindow.keys[provider]?.field.stringValue = ""
        keys(of: provider).replace(with: key)
      } catch { failure = error }
    }
    refreshSettings(settingsWindow)
    settingsWindow.showKeys(error: failure)
  }

  @objc private func removeStoredKey(_ sender: NSPopUpButton) {
    let provider = CloudProvider.allCases[sender.selectedTag()]
    do {
      try storeKey("", provider)
      keys(of: provider).replace(with: nil)
      stopUsing(provider)
      voicePreference.clearCloudSelection(of: provider, local: Speaker.ukrainianVoices().first?.identifier)
      dropFromPool(provider)
      settingsWindow.showKeys(error: nil)
    } catch {
      settingsWindow.showKeys(error: error)
    }
    refreshSettings(settingsWindow)
  }

  func showCloudError(_ error: Error) {
    if let report { report(error); return }
    Self.afterThisJob {
      NSApp.activate(ignoringOtherApps: true)
      let alert = NSAlert()
      alert.messageText = error is Speaker.PlaybackFailure
        ? String(localized: "Reading unavailable") : String(format: String(localized: "%@ reading unavailable"), CloudReader.provider(of: error).name)
      alert.informativeText = error.localizedDescription
      alert.addButton(withTitle: String(localized: "OK"))
      alert.runModal()
    }
  }

  /// A modal alert opened from a main-actor task would hold the main queue, and with it
  /// every agent summary, until it is closed. Opened from the run loop, it does not.
  private static func afterThisJob(_ body: @escaping @MainActor @Sendable () -> Void) {
    RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated(body) }
  }

  private func refreshLoginItem(_ window: SettingsWindow) {
    let status = SMAppService.mainApp.status
    window.login.allowsMixedState = status == .requiresApproval
    window.login.state = status == .enabled ? .on : (status == .requiresApproval ? .mixed : .off)
    window.loginLabel.stringValue = status == .requiresApproval
      ? String(localized: "Launch at Login - Approval Required") : String(localized: "Launch at Login")
    window.login.setAccessibilityLabel(window.loginLabel.stringValue)
  }

  @objc private func toggleLaunchAtLogin() {
    defer { refreshLoginItem(settingsWindow) }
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
  }
}

// Keep the whole native About row clickable, including the version text.
private final class AboutVersionLabel: NSTextField {
  // A second vibrancy pass can make tertiary text disappear on dark menus.
  override var allowsVibrancy: Bool { false }
  static let hintColor = NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      ? NSColor.white.withAlphaComponent(0.3)
      : NSColor.black.withAlphaComponent(0.35)
  }


  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
