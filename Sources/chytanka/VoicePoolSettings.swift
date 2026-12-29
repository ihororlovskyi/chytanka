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
    voicePool.voices(among: localVoices + OpenAIVoice.allCases.map(\.identifier), local: firstVoices)
  }

  /// A session keeps its HolosTTS voice even when the package or the profile is gone: it stays silent,
  /// and its summaries never move to another voice, least of all to a cloud.
  func keepsVoice(_ identifier: String) -> Bool {
    pooledVoices.contains(identifier) || HolosVoice(identifier: identifier) != nil && voicePool.holds(identifier)
  }

  /// The voices a new session may get. A cloud voice needs its key in memory: a summary never asks for it.
  var readyVoices: [String] { pooledVoices.filter { OpenAIVoice(identifier: $0) == nil || keys.isReady } }

  var poolUsesCloud: Bool {
    sessionVoices.isEnabled && pooledVoices.contains { OpenAIVoice(identifier: $0) != nil }
  }

  func connectVoicesPane(_ window: SettingsWindow) {
    window.onShowVoices = { [weak self] in
      guard let self, self.keys.access == .unknown else { return }
      // Quietly, only to tell whether the key is there.
      Task { _ = try? await self.keys.value(interactive: false) }
    }
    window.voicesPane.onInclude = { [weak self] in self?.setPooled($0, included: $1) }
    window.voicesPane.onPlay = { [weak self] in self?.toggleSample($0) }
    window.voicesPane.onSetup = { [weak self] in
      if $0 == Self.holosTitle { Self.showHolosFolder() }
      else if self?.keys.access == .denied { self?.allowKeyAccess() }
      else { self?.setOpenAIKey() }
    }
  }

  func refreshVoicesPane(_ window: SettingsWindow) {
    let pooled = Set(pooledVoices)
    func row(_ identifier: String, _ name: String, ready: Bool = true) -> VoiceRow {
      VoiceRow(identifier: identifier, name: name, included: pooled.contains(identifier),
               isReady: ready, isPlaying: sampleVoice == identifier)
    }
    var groups = [VoiceGroup(title: "Apple", voices: Speaker.ukrainianVoices().map { row($0.identifier, Speaker.title(of: $0)) })]
    if groups[0].voices.isEmpty { groups[0].note = String(localized: "No Ukrainian voice installed") }
    let configured = keys.access != .missing
    groups.append(VoiceGroup(
      title: "OpenAI",
      status: configured ? (keys.access == .denied ? String(localized: "Needs access to the key") : nil)
        : String(localized: "Not configured"),
      note: String(localized: "A sample sends one fixed sentence to OpenAI and uses API credits."),
      setup: keys.access == .denied ? String(localized: "Allow Access…") : String(localized: "Set or Remove OpenAI API Key…"),
      voices: OpenAIVoice.allCases.map { row($0.identifier, $0.name, ready: configured) }))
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
      ? String(localized: "Checked voices take part in Random Voice for Each Session, which is off. Turn it on in General → Agents & Voices.")
      : readyVoices.isEmpty
        ? String(localized: "No checked voice is ready, so each agent is read with its own voice.")
        : String(localized: "Each agent session gets one of the checked voices and keeps it until it ends.")
    window.voicesPane.show(groups, hint: hint)
  }

  func setPooled(_ identifiers: [String], included: Bool) {
    defer { refreshSettings(settingsWindow) }
    func isCloud(_ identifier: String) -> Bool { OpenAIVoice(identifier: identifier) != nil }
    if included, identifiers.contains(where: isCloud), !pooledVoices.contains(where: isCloud) {
      guard confirmCloudPool() else { return }
    }
    let first = firstVoices
    for identifier in identifiers { voicePool.set(identifier, included: included, local: first) }
    freeUnusedHolos()
    checkCloudPoolKey()
  }

  /// Reads the key quietly once the pool needs it: without it in memory no cloud voice is picked.
  func checkCloudPoolKey() {
    if poolUsesCloud, keys.access == .unknown { Task { _ = try? await keys.value(interactive: false) } }
  }

  /// Opens the nearest folder that exists. Chytanka creates and downloads nothing there.
  private static func showHolosFolder() {
    let folder = URL(fileURLWithPath: HolosPaths.folder)
    let exists = FileManager.default.fileExists(atPath: folder.path)
    NSWorkspace.shared.open(exists ? folder : folder.deletingLastPathComponent())
  }

  /// The key is gone, and its voices with it.
  func dropCloudVoicesFromPool() {
    voicePool.remove { OpenAIVoice(identifier: $0) != nil }
  }

  static func askForCloudPool() -> Bool {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = String(localized: "Include OpenAI voices in random selection?")
    alert.informativeText = String(localized: "While Random Voice for Each Session is on, summaries of any agent, also of Pi with a local model, can be sent to OpenAI and use API credits. This covers every OpenAI voice you check.")
    alert.addButton(withTitle: String(localized: "Cancel"))
    alert.addButton(withTitle: String(localized: "Use OpenAI"))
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
    if let cloud = OpenAIVoice(identifier: identifier) {
      feedback.read(SentenceSplitter.stream(Self.sample), voice: .cloud(cloud), speed: speed,
                    onError: failed { [weak self] in self?.showOpenAIError($0) })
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
