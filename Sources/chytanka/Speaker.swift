import AVFoundation
import ChytankaCore

@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
  struct PlaybackFailure: LocalizedError {
    var errorDescription: String? { String(localized: "Audio playback failed.") }
  }

  enum Voice: Sendable {
    case local(identifier: String?)
    case cloud(CloudVoice)
    /// Audio made on this Mac by something other than the system synthesizer.
    case generated(@Sendable (String) async throws -> Data)
  }

  private enum Prepared: Sendable {
    case text(String)
    case audio(Data)
  }

  private let synthesizer = AVSpeechSynthesizer()
  /// The last argument marks an agent summary, whose request must never ask the user anything.
  private let audio: @Sendable (String, CloudVoice, Bool) async throws -> Data
  private let startLimit: @Sendable () async throws -> Void
  /// Whether any audio of the current reading has started.
  private(set) var hasSounded = false
  /// How many cloud sentences of the current reading were heard to the end.
  private(set) var finishedSentences = 0
  private let startPlayer: (AVAudioPlayer) -> Bool
  private let pausePlayer: (AVAudioPlayer) -> Bool
  private let pauseSpeech: (AVSpeechSynthesizer) -> Bool
  private let resumeSpeech: (AVSpeechSynthesizer) -> Bool
  private let enqueue: (AVSpeechSynthesizer, AVSpeechUtterance) -> Void
  /// Starts without pronunciations; the full dictionary arrives from `loadDictionary()`.
  private var transliterator = Transliterator(pronunciations: [:])

  private var readingTask: Task<Void, Never>?
  private(set) var activeCloudVoice: CloudVoice?
  private var cloudPlayer: AVAudioPlayer?
  private var currentUtterance: AVSpeechUtterance?
  private let speechIsSounding: (AVSpeechSynthesizer) -> Bool
  private let playerIsSounding: (AVAudioPlayer) -> Bool
  private let quietLimit: @Sendable (Duration) async throws -> Void
  private var quietTimer: Task<Void, Never>?
  /// The word the synthesizer said it was starting.
  private var spokenRange = NSRange(location: 0, length: 0)
  /// Resumed when the sentence the reading pipeline is playing ends or is stopped.
  private var playbackFinished: CheckedContinuation<Void, Error>?
  private(set) var completed = false

  func clearCompletion() {
    guard completed else { return }
    completed = false
    onActivityChange?()
  }

  var onActivityChange: (() -> Void)?
  /// Called each time a sentence or passage becomes audible.
  var onAudioStart: (() -> Void)?

  init(
    audio: @escaping @Sendable (String, CloudVoice, Bool) async throws -> Data = {
      try await CloudReader.audio(for: $0, voice: $1, quiet: $2)
    },
    // How long a summary may wait for its first cloud audio before a local voice takes it.
    startLimit: @escaping @Sendable () async throws -> Void = {
      try await Task.sleep(for: .seconds(15), clock: .suspending)
    },
    startPlayer: @escaping (AVAudioPlayer) -> Bool = { $0.play() },
    pausePlayer: @escaping (AVAudioPlayer) -> Bool = {
      // A finished player can still be waiting for its delegate callback.
      guard $0.isPlaying else { return false }
      $0.pause()
      return true
    },
    pauseSpeech: @escaping (AVSpeechSynthesizer) -> Bool = { $0.pauseSpeaking(at: .immediate) },
    resumeSpeech: @escaping (AVSpeechSynthesizer) -> Bool = { $0.continueSpeaking() },
    enqueue: @escaping (AVSpeechSynthesizer, AVSpeechUtterance) -> Void = { $0.speak($1) },
    speechIsSounding: @escaping (AVSpeechSynthesizer) -> Bool = { $0.isSpeaking },
    playerIsSounding: @escaping (AVAudioPlayer) -> Bool = { $0.isPlaying },
    quietLimit: @escaping @Sendable (Duration) async throws -> Void = {
      try await Task.sleep(for: $0, clock: .suspending)
    }
  ) {
    self.quietLimit = quietLimit
    self.speechIsSounding = speechIsSounding
    self.playerIsSounding = playerIsSounding
    self.audio = audio
    self.startLimit = startLimit
    self.startPlayer = startPlayer
    self.pausePlayer = pausePlayer
    self.pauseSpeech = pauseSpeech
    self.resumeSpeech = resumeSpeech
    self.enqueue = enqueue
    super.init()
    synthesizer.delegate = self
  }

  var isSpeaking: Bool {
    currentUtterance != nil || readingTask != nil || cloudPlayer != nil
  }

  private(set) var isPaused = false

  /// An output it waits for has gone quiet without saying so, for example after a device change.
  var isStalled: Bool {
    guard !isPaused else { return false }
    if currentUtterance != nil && !speechIsSounding(synthesizer) { return true }
    return cloudPlayer.map { !playerIsSounding($0) } ?? false
  }
  private var pausedPlayer = false
  private var pausedSpeech = false
  private var speechStarted = false
  private var waiting: [CheckedContinuation<Void, Never>] = []

  func pause() {
    guard isSpeaking, !isPaused else { return }
    isPaused = true
    if let cloudPlayer { pausedPlayer = pausePlayer(cloudPlayer) }
    if currentUtterance != nil {
      pausedSpeech = pauseSpeech(synthesizer)
      // Before didStart the synthesizer may not yet accept a pause.
      if speechStarted && !pausedSpeech { releasePause() }
    }
    watchSpeech()
    onActivityChange?()
  }

  func resume() {
    guard isPaused else { return }
    if pausedPlayer, let cloudPlayer, !startPlayer(cloudPlayer) {
      finishPlayback(cloudPlayer, success: false)
      return
    }
    if pausedSpeech, currentUtterance != nil, !resumeSpeech(synthesizer) {
      // Keep the same utterance available for another Resume or Stop.
      log.warning("Speech synthesizer declined resume. Keeping reading paused.")
      return
    }
    releasePause()
    watchSpeech()
    onActivityChange?()
  }

  private func releasePause() {
    isPaused = false
    pausedPlayer = false
    pausedSpeech = false
    let pending = waiting
    waiting.removeAll()
    for waiter in pending { waiter.resume() }
  }

  // Both producer and consumer can be waiting. Stop cancels the reading before
  // waking them, so neither can start work belonging to a discarded reading.
  private func waitForResume() async throws {
    while isPaused {
      try Task.checkCancellation()
      await withCheckedContinuation { waiting.append($0) }
    }
    try Task.checkCancellation()
  }

  /// Reads `sentences` in order, preparing the next one while the current one plays.
  func read(_ sentences: AsyncThrowingStream<String, Error>, voice: Voice, speed: ReadingSpeed,
            summary: Bool = false,
            // Takes a failed reading over before anything else reacts to its end.
            recover: ((Error) -> Bool)? = nil,
            onError: @escaping (Error) -> Void) {
    stop()
    hasSounded = false
    finishedSentences = 0
    let prepare: @Sendable (String) async throws -> Prepared
    switch voice {
    case .local:
      let transliterator = transliterator
      prepare = { .text(transliterator.transliterate(text: $0)) }
    case .generated(let generate):
      let transliterator = transliterator
      prepare = { [weak self] sentence in
        guard let self else { throw CancellationError() }
        try await self.waitForResume()
        return .audio(try await generate(transliterator.transliterate(text: sentence)))
      }
    case .cloud(let cloud):
      activeCloudVoice = cloud
      prepare = { [weak self, audio, startLimit] sentence in
        guard let self else { throw CancellationError() }
        try await self.waitForResume()
        let request: @Sendable () async throws -> Data = { try await audio(sentence, cloud, summary) }
        guard summary, await !self.hasSounded else { return .audio(try await request()) }
        return .audio(try await Self.first(of: request, within: startLimit))
      }
    }
    readingTask = Task { [weak self] in
      var failure: Error?
      var finished = false
      do {
        finished = try await ReadingPipeline.run(sentences, prepare: prepare) { @MainActor [weak self] prepared in
          try await self?.play(prepared, voice: voice, speed: speed)
        }
      } catch {
        failure = error
      }
      guard let self, !Task.isCancelled else { return }
      self.releasePause()
      self.completed = finished
      self.readingTask = nil
      self.activeCloudVoice = nil
      if let failure, recover?(failure) == true { return }
      self.onActivityChange?()
      if let failure { onError(failure) }
    }
    onActivityChange?()
  }

  struct StartTimeout: Error {}

  /// The request's answer, unless the limit passes first. The loser is cancelled and not
  /// waited for, so a request that ignores cancellation cannot hold the queue.
  private nonisolated static func first(of request: @escaping @Sendable () async throws -> Data,
                                        within limit: @escaping @Sendable () async throws -> Void) async throws -> Data {
    let (results, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
    let answer = Task {
      do {
        continuation.yield(try await request())
        continuation.finish()
      } catch { continuation.finish(throwing: error) }
    }
    let timer = Task {
      do { try await limit() } catch { return }
      continuation.finish(throwing: StartTimeout())
    }
    defer {
      answer.cancel()
      timer.cancel()
    }
    for try await data in results { return data }
    throw CancellationError()
  }

  func playCloudAudio(_ audio: Data, speed: ReadingSpeed) throws {
    guard let player = try? AVAudioPlayer(data: audio) else { throw PlaybackFailure() }
    player.delegate = self
    if speed != .normal {
      player.enableRate = true
      player.rate = speed.multiplier
    }
    guard startPlayer(player) else { throw PlaybackFailure() }
    hasSounded = true
    cloudPlayer = player
  }

  private func play(_ prepared: Prepared, voice: Voice, speed: ReadingSpeed) async throws {
    try await waitForResume()
    switch prepared {
    case .text(let text):
      guard case .local(let identifier) = voice,
            let utterance = makeUtterance(text, voice: Self.ukrainianVoice(identifier), speed: speed) else { throw PlaybackFailure() }
      try await withCheckedThrowingContinuation { continuation in
        playbackFinished = continuation
        currentUtterance = utterance
        hasSounded = true
        enqueue(synthesizer, utterance)
      }
    case .audio(let data):
      try playCloudAudio(data, speed: speed)
      try await withCheckedThrowingContinuation { continuation in
        playbackFinished = continuation
        onActivityChange?()
        onAudioStart?()
      }
      finishedSentences += 1
    }
  }

  /// Installed Ukrainian voices, best quality first (Enhanced before the compact Lesya).
  static func ukrainianVoices() -> [AVSpeechSynthesisVoice] {
    AVSpeechSynthesisVoice.speechVoices()
      .filter { $0.language == "uk-UA" }
      .sorted { $0.quality.rawValue > $1.quality.rawValue }
  }

  private static func ukrainianVoice(_ identifier: String?) -> AVSpeechSynthesisVoice? {
    let voices = ukrainianVoices()
    return voices.first { $0.identifier == identifier } ?? voices.first
  }

  static func title(of voice: AVSpeechSynthesisVoice) -> String {
    switch voice.quality {
    case .premium: return "\(voice.name) (Premium)"
    case .enhanced: return "\(voice.name) (Enhanced)"
    default: return voice.name
    }
  }

  func loadDictionary() {
    guard let url = Bundle.main.url(forResource: "cmudict", withExtension: "dict") else {
      log.error("cmudict.dict is missing from the app bundle")
      return
    }
    Task.detached(priority: .utility) {
      guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
      let pronunciations = Transliterator.parseCMUDict(text)
      await MainActor.run {
        self.transliterator = Transliterator(pronunciations: pronunciations)
        log.notice("loaded \(pronunciations.count) pronunciations")
      }
    }
  }

  func stop() {
    // Cancel first, so the pipeline sees the cancellation once its playback wait resumes.
    completed = false
    readingTask?.cancel()
    releasePause()
    readingTask = nil
    activeCloudVoice = nil
    currentUtterance = nil
    speechStarted = false
    spokenRange = NSRange(location: 0, length: 0)
    watchSpeech()
    synthesizer.stopSpeaking(at: .immediate)
    cloudPlayer?.stop()
    cloudPlayer = nil
    finishSentence(error: CancellationError())
    onActivityChange?()
  }

  /// The local voice already starts fast, so a passage without translation goes to it whole.
  func speak(_ text: String, voiceIdentifier: String?, speed: ReadingSpeed) {
    stop()
    guard let utterance = makeUtterance(transliterator.transliterate(text: text),
                                        voice: Self.ukrainianVoice(voiceIdentifier), speed: speed) else { return }
    currentUtterance = utterance
    enqueue(synthesizer, utterance)
    onActivityChange?()
  }

  private func makeUtterance(_ text: String, voice: AVSpeechSynthesisVoice?, speed: ReadingSpeed) -> AVSpeechUtterance? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let utterance = AVSpeechUtterance(string: trimmed)
    utterance.voice = voice
    utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate,
                         max(AVSpeechUtteranceMinimumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * speed.multiplier))
    return utterance
  }

  private func finishSentence(error: Error?) {
    let continuation = playbackFinished
    playbackFinished = nil
    if let error {
      continuation?.resume(throwing: error)
    } else {
      continuation?.resume()
    }
  }

  /// macOS sometimes speaks the whole text and never reports the end, and `isSpeaking` stays true.
  /// Each word restarts the wait. One word can sound for long: 40 digits took 21 s, so the limit
  /// grows with the text that is left.
  private func watchSpeech() {
    quietTimer?.cancel()
    quietTimer = nil
    guard speechStarted, !isPaused, let utterance = currentUtterance else { return }
    let length = utterance.speechString.utf16.count
    let slowness = max(1, Double(AVSpeechUtteranceDefaultSpeechRate / utterance.rate))
    let limit = Duration.seconds(Double(15 + length - spokenRange.location) * slowness)
    quietTimer = Task { [weak self, quietLimit] in
      do { try await quietLimit(limit) } catch { return }
      guard let self, !Task.isCancelled, self.currentUtterance === utterance else { return }
      log.error("Speech ended without a report")
      // Otherwise the next sentence would queue up behind this one.
      self.synthesizer.stopSpeaking(at: .immediate)
      self.endUtterance(success: NSMaxRange(self.spokenRange) >= length)
    }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange,
                                     utterance: AVSpeechUtterance) {
    Task { @MainActor [weak self, weak utterance] in
      guard let self, let utterance, self.currentUtterance === utterance else { return }
      // These calls can arrive out of order, also before didStart.
      if NSMaxRange(range) > NSMaxRange(self.spokenRange) { self.spokenRange = range }
      self.watchSpeech()
    }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
    Task { @MainActor [weak self, weak utterance] in
      guard let self, let utterance, self.currentUtterance === utterance else { return }
      self.speechStarted = true
      if self.isPaused && !self.pausedSpeech {
        self.pausedSpeech = self.pauseSpeech(self.synthesizer)
        if !self.pausedSpeech { self.releasePause(); self.onActivityChange?() }
      }
      self.watchSpeech()
      self.onAudioStart?()
    }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    finishUtterance(utterance, success: true)
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    finishUtterance(utterance, success: false)
  }

  private nonisolated func finishUtterance(_ utterance: AVSpeechUtterance, success: Bool) {
    Task { @MainActor [weak self, weak utterance] in
      guard let self, let utterance, self.currentUtterance === utterance else { return }
      self.endUtterance(success: success)
    }
  }

  private func endUtterance(success: Bool) {
    pausedSpeech = false
    speechStarted = false
    spokenRange = NSRange(location: 0, length: 0)
    if readingTask == nil {
      releasePause()
      completed = success
    }
    currentUtterance = nil
    watchSpeech()
    finishSentence(error: success ? nil : PlaybackFailure())
    onActivityChange?()
  }

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    finishPlayback(player, success: flag)
  }

  nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
    finishPlayback(player, success: false)
  }

  private nonisolated func finishPlayback(_ player: AVAudioPlayer, success: Bool) {
    Task { @MainActor [weak self, weak player] in
      guard let self, let player, self.cloudPlayer === player else { return }
      self.pausedPlayer = false
      self.cloudPlayer = nil
      self.finishSentence(error: success ? nil : PlaybackFailure())
      self.onActivityChange?()
    }
  }
}
