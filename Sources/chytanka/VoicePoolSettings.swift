import AppKit
import ChytankaCore

/// The random pool, its Voices tab and the samples.
extension AppDelegate {
  private static let holosTitle = "HolosTTS"
  /// One sentence, so that a cloud sample is one request.
  static let sample = "Це Читанка, перевірки пройшли, збірка готова."

  private var voicePool: VoicePool { VoicePool(in: settingsDefaults) }

  /// The voices of an untouched pool. HolosTTS voices join by choice, like those of the cloud.
  private var firstVoices: [String] { Speaker.ukrainianVoices().map(\.identifier) }

  /// Every voice of the pool, also one whose key cannot be used now.
  var pooledVoices: [String] {
    voicePool.voices(among: localVoices + CloudVoice.allCases.map(\.identifier), local: firstVoices)
  }

  /// A session keeps its HolosTTS voice even when the package or the profile is gone: it stays silent,
  /// and its summaries never move to another voice, least of all to a cloud.
  func keepsVoice(_ identifier: String) -> Bool {
    pooledVoices.contains(identifier) || HolosVoice(identifier: identifier) != nil && voicePool.holds(identifier)
  }

  /// The voices a new session may get. A cloud voice needs its key in memory: a summary never asks for it.
  var readyVoices: [String] { pooledVoices.filter { CloudVoice(identifier: $0).map { keys(of: $0.provider).isReady } ?? true } }

  func poolUses(_ provider: CloudProvider) -> Bool {
    sessionVoices.isEnabled && pooledVoices.contains { CloudVoice(identifier: $0)?.provider == provider }
  }

  func connectVoicesPane(_ window: SettingsWindow) {
    window.onShowVoices = { [weak self] in
      for provider in CloudProvider.allCases { self?.checkKey(of: provider) }
    }
    window.voicesPane.onInclude = { [weak self] in self?.setPooled($0, included: $1) }
    window.voicesPane.onPlay = { [weak self] in self?.toggleSample($0) }
    window.voicesPane.onSetup = { [weak self] in
      guard let provider = Self.provider(titled: $0) else { Self.showHolosFolder(); return }
      if self?.keys(of: provider).access == .denied { self?.allowKey(of: provider) } else { self?.setKey(of: provider) }
    }
  }

  func refreshVoicesPane(_ window: SettingsWindow) {
    let pooled = Set(pooledVoices)
    func row(_ identifier: String, _ name: String, category: String? = nil, ready: Bool = true) -> VoiceRow {
      VoiceRow(identifier: identifier, name: name, category: category, included: pooled.contains(identifier),
               isReady: ready, isPlaying: sampleVoice == identifier)
    }
    var groups = [VoiceGroup(title: "Apple", voices: Speaker.ukrainianVoices().map { row($0.identifier, Speaker.title(of: $0)) })]
    if groups[0].voices.isEmpty { groups[0].note = String(localized: "No Ukrainian voice installed") }
    for provider in CloudProvider.allCases {
      let access = keys(of: provider).access
      groups.append(VoiceGroup(
        title: provider.name,
        status: access == .missing ? String(localized: "Not configured")
          : access == .denied ? String(localized: "Needs access to the key") : nil,
        note: String(format: String(localized: "A sample sends one fixed sentence to %@ and uses API credits."), provider.name),
        setup: access == .denied ? String(localized: "Allow Access…") : Self.keyTitle(provider),
        voices: provider.voices.map { row($0.identifier, $0.name, category: $0.category, ready: access != .missing) }))
    }
    var holosGroup = VoiceGroup(title: Self.holosTitle, voices: holos.paths.voices.map { row($0.identifier, $0.name) })
    if let problem = holos.paths.problem {
      let isInstalled = holos.paths.isInstalled
      holosGroup.status = isInstalled ? String(localized: "Not ready") : String(localized: "Not configured")
      holosGroup.note = isInstalled ? HolosWorker.Failure.unavailable(problem).localizedDescription
        : String(localized: "Optional voices that work without the internet. Put a compatible package into the Chytanka folder: holos with the model and holos-runtime with its Python.")
      holosGroup.setup = String(localized: "Show Folder")
    }
    groups.append(holosGroup)
    let hint = !sessionVoices.isEnabled
      ? String(localized: "Checked voices take part in Random Voice for Each Session, which is off. Turn it on in Agents.")
      : readyVoices.isEmpty
        ? String(localized: "No checked voice is ready, so each agent is read with its own voice.")
        : String(localized: "Each agent session gets one of the checked voices and keeps it until it ends.")
    window.voicesPane.show(groups, hint: hint)
  }

  func setPooled(_ identifiers: [String], included: Bool) {
    defer { refreshSettings(settingsWindow) }
    if included {
      let pooled = Set(pooledVoices.compactMap { CloudVoice(identifier: $0)?.provider })
      let new = Set(identifiers.compactMap { CloudVoice(identifier: $0)?.provider }).subtracting(pooled)
      // The consent is for one provider and says nothing about the other.
      guard new.allSatisfy({ confirmCloudPool($0) }) else { return }
    }
    let first = firstVoices
    for identifier in identifiers { voicePool.set(identifier, included: included, local: first) }
    freeUnusedHolos()
    checkCloudPoolKey()
  }

  /// Reads the key quietly once the pool needs it: without it in memory no cloud voice is picked.
  func checkCloudPoolKey() {
    for provider in CloudProvider.allCases where poolUses(provider) { checkKey(of: provider) }
  }

  /// Opens the nearest folder that exists. Chytanka creates and downloads nothing there.
  private static func showHolosFolder() {
    let folder = URL(fileURLWithPath: HolosPaths.folder)
    let exists = FileManager.default.fileExists(atPath: folder.path)
    NSWorkspace.shared.open(exists ? folder : folder.deletingLastPathComponent())
  }

  /// The key is gone, and its voices with it.
  func dropFromPool(_ provider: CloudProvider) {
    voicePool.remove { CloudVoice(identifier: $0)?.provider == provider }
  }

  private static func provider(titled title: String) -> CloudProvider? { CloudProvider.allCases.first { $0.name == title } }

  static func askForCloudPool(_ provider: CloudProvider) -> Bool {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = String(format: String(localized: "Include %@ voices in random selection?"), provider.name)
    alert.informativeText = [String(format: String(localized: "While Random Voice for Each Session is on, summaries of any agent, also of Pi with a local model, can be sent to %1$@ and use API credits. This covers every %1$@ voice you check."), provider.name),
                             dataNotice(provider)].compactMap { $0 }.joined(separator: "\n\n")
    alert.addButton(withTitle: String(localized: "Cancel"))
    alert.addButton(withTitle: useTitle(provider))
    return alert.runModal() == .alertSecondButtonReturn
  }

  /// Plays a fixed sentence in the player of the spoken messages: summaries wait for it, and it
  /// never starts over something that is being read.
  func toggleSample(_ identifier: String) {
    defer { refreshVoicesPane(settingsWindow) }
    let wasPlaying = sampleVoice == identifier
    guard wasPlaying || canPlaySample else { NSSound.beep(); return }
    feedback.stop()
    sampleVoice = nil
    guard !wasPlaying else { return }
    let speed = ReadingSpeed.current(in: settingsDefaults)
    func failed(_ show: @escaping (Error) -> Void) -> (Error) -> Void {
      { [weak self] error in
        self?.sampleVoice = nil
        show(error)
      }
    }
    if let cloud = CloudVoice(identifier: identifier) {
      feedback.read(SentenceSplitter.stream(Self.sample), voice: .cloud(cloud), speed: speed,
                    onError: failed { [weak self] in self?.showCloudError($0) })
    } else {
      if let voice = HolosVoice(identifier: identifier) {
        let worker = holos
        feedback.read(SentenceSplitter.stream(Self.sample), voice: .generated { try await worker.audio($0, voice: voice) },
                      speed: speed, onError: failed { [weak self] in self?.showHolosError($0) })
        sampleVoice = identifier
        return
      }
      feedback.speak(Self.sample, voiceIdentifier: identifier, speed: speed)
    }
    // Set after the start, which first stops the player and reports that.
    if feedback.isSpeaking { sampleVoice = identifier }
  }
}
