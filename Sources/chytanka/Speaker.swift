import AVFoundation
import ChytankaCore

@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
  private let synthesizer = AVSpeechSynthesizer()
  /// Starts without pronunciations; the full dictionary arrives from `loadDictionary()`.
  private var transliterator = Transliterator(pronunciations: [:])

  private var cloudTask: Task<Void, Never>?
  private var cloudPlayer: AVAudioPlayer?
  private var currentUtterance: AVSpeechUtterance?
  var onActivityChange: (() -> Void)?

  override init() {
    super.init()
    synthesizer.delegate = self
  }

  var isSpeaking: Bool {
    currentUtterance != nil || cloudTask != nil || cloudPlayer != nil
  }

  func speakCloud(_ text: String, voice: OpenAIVoice, speed: ReadingSpeed, onError: @escaping (Error) -> Void) {
    stop()
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    cloudTask = Task { [weak self] in
      guard let self else { return }
      do {
        let audio = try await OpenAIReader.audio(for: trimmed, voice: voice)
        try Task.checkCancellation()
        let player = try AVAudioPlayer(data: audio)
        player.delegate = self
        if speed != .normal {
          player.enableRate = true
          player.rate = speed.multiplier
        }
        guard player.play() else { throw OpenAIReader.Failure.output }
        self.cloudPlayer = player
        self.cloudTask = nil
        self.onActivityChange?()
      } catch {
        guard !Task.isCancelled else { return }
        self.cloudTask = nil
        self.onActivityChange?()
        onError(error)
      }
    }
    onActivityChange?()
  }

  /// Installed Ukrainian voices, best quality first (Enhanced before the compact Lesya).
  static func ukrainianVoices() -> [AVSpeechSynthesisVoice] {
    AVSpeechSynthesisVoice.speechVoices()
      .filter { $0.language == "uk-UA" }
      .sorted { $0.quality.rawValue > $1.quality.rawValue }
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
    currentUtterance = nil
    synthesizer.stopSpeaking(at: .immediate)
    cloudTask?.cancel()
    cloudTask = nil
    cloudPlayer?.stop()
    cloudPlayer = nil
    onActivityChange?()
  }

  func speak(_ text: String, voiceIdentifier: String?, speed: ReadingSpeed) {
    stop()
    let voices = Self.ukrainianVoices()
    let ukrainianVoice = voices.first { $0.identifier == voiceIdentifier } ?? voices.first
    enqueue(transliterator.transliterate(text: text), voice: ukrainianVoice, speed: speed)
  }

  private func enqueue(_ text: String, voice: AVSpeechSynthesisVoice?, speed: ReadingSpeed) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    let utterance = AVSpeechUtterance(string: trimmed)
    utterance.voice = voice
    utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate,
                         max(AVSpeechUtteranceMinimumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * speed.multiplier))
    currentUtterance = utterance
    synthesizer.speak(utterance)
    onActivityChange?()
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    finishUtterance(id: ObjectIdentifier(utterance))
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    finishUtterance(id: ObjectIdentifier(utterance))
  }

  private nonisolated func finishUtterance(id: ObjectIdentifier) {
    Task { @MainActor [weak self] in
      guard let self, let currentUtterance = self.currentUtterance, ObjectIdentifier(currentUtterance) == id else { return }
      self.currentUtterance = nil
      self.onActivityChange?()
    }
  }

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    finishPlayback(id: ObjectIdentifier(player))
  }

  nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
    finishPlayback(id: ObjectIdentifier(player))
  }

  private nonisolated func finishPlayback(id: ObjectIdentifier) {
    Task { @MainActor [weak self] in
      guard let self, let player = self.cloudPlayer, ObjectIdentifier(player) == id else { return }
      self.cloudPlayer = nil
      self.onActivityChange?()
    }
  }
}
