import AppKit
import ChytankaCore

/// The random pool, its Voices tab and the samples.
extension AppDelegate {
  /// One sentence, so that a cloud sample is one request.
  static let sample = "Це Читанка, перевірки пройшли, збірка готова."

  private var voicePool: VoicePool { VoicePool(in: settingsDefaults) }

  /// Every voice of the pool, also one that cannot be used now.
  var pooledVoices: [String] {
    let local = localVoices
    return voicePool.voices(among: local + OpenAIVoice.allCases.map(\.identifier), local: local)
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
    window.voicesPane.onSetup = { [weak self] _ in
      if self?.keys.access == .denied { self?.allowKeyAccess() } else { self?.setOpenAIKey() }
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
#if CHYTANKA_HOLOS
    if let paths = holos.paths, paths.missing == nil {
      groups.append(VoiceGroup(title: "HolosTTS",
                               voices: (paths.personalVoices + paths.presetVoices).map { row($0.identifier, $0.name) }))
    }
#endif
    let hint = !sessionVoices.isEnabled
      ? String(localized: "Checked voices take part in Random Voice for Each Session, which is off. Turn it on in General → Agents & Voices.")
      : readyVoices.isEmpty
        ? String(localized: "No checked voice is ready, so each agent is read with its own voice.")
        : String(localized: "Each agent session gets one of the checked voices and keeps it until it ends.")
    window.voicesPane.show(groups, hint: hint)
  }

  func setPooled(_ identifier: String, included: Bool) {
    defer { refreshSettings(settingsWindow) }
    if included, OpenAIVoice(identifier: identifier) != nil,
       !pooledVoices.contains(where: { OpenAIVoice(identifier: $0) != nil }) {
      guard confirmCloudPool() else { return }
    }
    voicePool.set(identifier, included: included, local: localVoices)
#if CHYTANKA_HOLOS
    freeUnusedHolos()
#endif
    checkCloudPoolKey()
  }

  /// Reads the key quietly once the pool needs it: without it in memory no cloud voice is picked.
  func checkCloudPoolKey() {
    if poolUsesCloud, keys.access == .unknown { Task { _ = try? await keys.value(interactive: false) } }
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
#if CHYTANKA_HOLOS
      if let voice = HolosVoice(identifier: identifier) {
        let worker = holos
        feedback.read(SentenceSplitter.stream(Self.sample), voice: .generated { try await worker.audio($0, voice: voice) },
                      speed: speed, onError: failed { [weak self] in self?.showHolosError($0) })
        sampleVoice = identifier
        return
      }
#endif
      feedback.speak(Self.sample, voiceIdentifier: identifier, speed: speed)
    }
    // Set after the start, which first stops the player and reports that.
    if feedback.isSpeaking { sampleVoice = identifier }
  }
}
