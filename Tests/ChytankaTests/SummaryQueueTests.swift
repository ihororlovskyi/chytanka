import AppKit
import AVFoundation
import ChytankaCore
import Darwin
import XCTest
@testable import chytanka

/// Agent summaries play one after another. Nothing here sounds or goes to the network: the
/// players never start, and each one ends only when the test says so.
final class SummaryQueueTests: XCTestCase {
  private final class Texts: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func add(_ text: String) { lock.lock(); values.append(text); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return values }
  }

  /// Stands for Keychain. An interactive read can be held, like an open password dialog.
  private final class Keychain: @unchecked Sendable {
    private let gate = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var answer: CloudKey.Read = .denied
    private var held = false
    private var quiet = 0, asked = 0
    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    var reads: Int { locked { quiet + asked } }
    var interactiveReads: Int { locked { asked } }
    func answerAlways(_ value: CloudKey.Read) { locked { answer = value } }
    func holdInteractive() { locked { held = true } }
    func releaseInteractive() { gate.signal() }
    func read(_ interactive: Bool) -> CloudKey.Read {
      let wait = locked {
        if interactive { asked += 1 } else { quiet += 1 }
        return interactive && held
      }
      if wait { gate.wait() }
      return locked { answer }
    }
  }

  /// What the fake cloud does for a text before it answers with silence.
  private final class Cloud: @unchecked Sendable {
    private let lock = NSLock()
    private var behavior: @Sendable (String) async throws -> Data? = { _ in nil }
    func set(_ value: @escaping @Sendable (String) async throws -> Data?) { lock.lock(); behavior = value; lock.unlock() }
    var current: @Sendable (String) async throws -> Data? { lock.lock(); defer { lock.unlock() }; return behavior }
  }

  private actor Gate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false
    func wait() async {
      if !isOpen { await withCheckedContinuation { waiting.append($0) } }
    }
    func open() {
      isOpen = true
      waiting.forEach { $0.resume() }
      waiting = []
    }
  }

  /// Stands for the sleep of the stall timer.
  private actor Timer {
    private var waiting: [Int: CheckedContinuation<Void, Error>] = [:]
    private var next = 0
    func sleep() async throws {
      next += 1
      let id = next
      try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
          if Task.isCancelled { continuation.resume(throwing: CancellationError()) }
          else { waiting[id] = continuation }
        }
      } onCancel: {
        Task { await self.cancel(id) }
      }
    }
    private func cancel(_ id: Int) { waiting.removeValue(forKey: id)?.resume(throwing: CancellationError()) }
    var count: Int { waiting.count }
    func fire() {
      let all = waiting.values
      waiting = [:]
      for continuation in all { continuation.resume() }
    }
  }

  @MainActor
  private final class Rig {
    let spoken = Texts()
    let timer = Timer()
    let keychain = Keychain()
    let cloud = Cloud()
    let startTimer = Timer()
    private(set) var key: CloudKey!
    private(set) var notes: [String] = []
    var selected = "Вручну."
    private(set) var errors: [String] = []
    private(set) var players: [AVAudioPlayer] = []
    private(set) var finished = 0
    private(set) var manual: [(AVSpeechSynthesizer, AVSpeechUtterance)] = []
    private(set) var messages: [(AVSpeechSynthesizer, AVSpeechUtterance)] = []
    private(set) var resumed = 0
    var sounding = true
    private var manualPlaying = false
    var confirm: @MainActor () async throws -> Data = { throw CancellationError() }
    private(set) var overlapped = false
    private(set) var speaker: Speaker!
    private(set) var feedback: Speaker!
    private(set) var app: AppDelegate!
    let button = NSButton()
    let defaults: UserDefaults
    let suite = UUID().uuidString

    /// With `locked`, cloud audio needs the key first, as the real reader does.
    init(locked: Bool = false, gap: Timer? = nil) throws {
      _ = NSApplication.shared
      defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
      let spoken = spoken, timer = timer, keychain = keychain, cloud = cloud, startTimer = startTimer
      let key = CloudKey(read: { keychain.read($0) })
      self.key = key
      speaker = Speaker(
        audio: { text, _, summary in
          if locked {
            _ = try await key.value(interactive: !summary)
            try Task.checkCancellation()
          }
          spoken.add(text)
          if let data = try await cloud.current(text) { return data }
          return OpenAIReader.wave(Data(repeating: 0, count: 2400))
        },
        startLimit: { try await startTimer.sleep() },
        startPlayer: { [unowned self] player in
          if !players.contains(where: { $0 === player }) {
            if players.count > finished || manualPlaying { overlapped = true }
            players.append(player)
          }
          return true
        },
        pausePlayer: { _ in true },
        pauseSpeech: { _ in true },
        resumeSpeech: { [unowned self] _ in resumed += 1; return true },
        enqueue: { [unowned self] in
          if players.count > finished { overlapped = true }
          manualPlaying = true
          manual.append(($0, $1))
        },
        speechIsSounding: { [unowned self] _ in sounding })
      feedback = Speaker(startPlayer: { _ in true }, enqueue: { [unowned self] in messages.append(($0, $1)) })
      app = AppDelegate(speaker: speaker, feedback: feedback, settingsDefaults: defaults,
                        canReadSelection: { true }, selectedText: { [unowned self] in selected },
                        stallTimer: { try await timer.sleep() },
                        summaryGap: { try await gap?.sleep() },
                        confirmationAudio: { [unowned self] _, _ in try await confirm() },
                        keys: key, note: { [unowned self] in notes.append($0) },
                        report: { [unowned self] in errors.append($0.localizedDescription) })
      // Summaries go through the injected audio, so no system voice is needed.
      for agent in SummaryAgent.allCases {
        _ = VoicePreference(in: defaults).select(OpenAIVoice.marin.identifier, for: agent) { _ in true }
        app.summaries[agent] = true
      }
      app.summaries.isEnabled = true
      app.bindReadingButton(button)
    }

    func close() {
      speaker.stop()
      feedback.stop()
      defaults.removePersistentDomain(forName: suite)
    }

    func press(_ title: String) {
      let menu = app.statusMenu
      menu.performActionForItem(at: menu.indexOfItem(withTitle: title))
    }

    func wait(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async throws {
      let limit = ContinuousClock.now + .seconds(5)
      while !condition() && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(2)) }
      XCTAssertTrue(condition(), file: file, line: line)
    }

    /// Lets everything already scheduled run, for checks that nothing else starts.
    func settle() async throws {
      for _ in 0..<10 { try await Task.sleep(for: .milliseconds(5)) }
    }

    /// Ends the playing summary the way AVFoundation reports it.
    func finish(success: Bool = true) {
      let player = players[finished]
      finished += 1
      speaker.audioPlayerDidFinishPlaying(player, successfully: success)
    }

    /// Counts a player that was stopped, so that the next one is not taken as an overlap.
    func stopped() { finished = players.count }

    func finishManual() {
      manualPlaying = false
      let last = manual[manual.count - 1]
      speaker.speechSynthesizer(last.0, didFinish: last.1)
    }
  }

  private static let burst: [(SummaryAgent, String)] = [
    (.claude, "Клод перший."), (.codex, "Кодекс другий."), (.pi, "Пі третій."), (.claude, "Клод перший."),
  ]

  @MainActor
  func testSimultaneousSummariesPlayInOrderWithoutOverlap() async throws {
    let rig = try Rig()
    defer { rig.close() }
    for (agent, text) in Self.burst { rig.app.readSummary(agent, text) }
    for number in 1...4 {
      try await rig.wait { rig.players.count == number }
      try await rig.settle()
      // The next one waits for this one to really finish.
      XCTAssertEqual(rig.players.count, number)
      XCTAssertTrue(rig.speaker.isSpeaking)
      rig.finish()
    }
    try await rig.wait { !rig.speaker.isSpeaking }
    try await rig.settle()
    XCTAssertEqual(rig.spoken.all, Self.burst.map(\.1))
    XCTAssertEqual(rig.players.count, 4)
    XCTAssertFalse(rig.overlapped)
    XCTAssertEqual(rig.button.accessibilityLabel(), "Chytanka")
  }

  /// Between two summaries nothing sounds, but Stop, Escape and Pause still work.
  @MainActor
  func testAShortSilenceSeparatesSummaries() async throws {
    for way in ["Wait", "Stop", "Escape", "Pause"] {
      let gap = Timer()
      let rig = try Rig(gap: gap)
      defer { rig.close() }
      func gapStarts() async throws {
        let limit = ContinuousClock.now + .seconds(5)
        while await gap.count == 0 && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(2)) }
        try await rig.settle()
        let count = await gap.count
        XCTAssertEqual(count, 1, way)
      }
      rig.app.readSummary(.claude, "Перший.")
      try await rig.wait { rig.players.count == 1 }
      rig.app.readSummary(.codex, "Другий.")
      rig.finish()
      try await gapStarts()
      XCTAssertEqual(rig.players.count, 1, way)
      XCTAssertEqual(rig.button.accessibilityLabel(), "Chytanka is reading", way)
      XCTAssertEqual(rig.app.statusMenu.item(withTitle: "Stop")?.isEnabled, true, way)
      switch way {
      case "Escape": rig.app.escape.action()
      case "Wait": break
      default: rig.press(way)
      }
      await gap.fire()
      if way == "Pause" || way == "Escape" {
        try await rig.settle()
        XCTAssertEqual(rig.players.count, 1)
        XCTAssertEqual(rig.button.accessibilityLabel(), "Paused")
        if way == "Escape" { rig.app.escape.action() } else { rig.press("Resume") }
      }
      if way != "Stop" {
        try await rig.wait { rig.players.count == 2 }
        XCTAssertEqual(rig.spoken.all, ["Перший.", "Другий."], way)
        // A summary that arrives just after the last one ended waits too.
        rig.finish()
        try await gapStarts()
        rig.app.readSummary(.pi, "Третій.")
        try await rig.settle()
        XCTAssertEqual(rig.players.count, 2, way)
        await gap.fire()
        try await rig.wait { rig.players.count == 3 }
      } else {
        try await rig.settle()
        XCTAssertEqual(rig.players.count, 1, way)
        XCTAssertEqual(rig.button.accessibilityLabel(), "Chytanka", way)
        XCTAssertTrue(rig.messages.isEmpty, "no spoken confirmation")
      }
      XCTAssertFalse(rig.overlapped, way)
    }
  }

  @MainActor
  func testPauseHoldsTheItemAndTheQueue() async throws {
    let rig = try Rig()
    defer { rig.close() }
    rig.app.readSummary(.claude, "Перший.")
    try await rig.wait { rig.players.count == 1 }
    rig.press("Pause")
    rig.app.readSummary(.codex, "Другий.")
    rig.app.readSummary(.pi, "Третій.")
    try await rig.settle()
    XCTAssertTrue(rig.speaker.isPaused)
    XCTAssertEqual(rig.players.count, 1)
    rig.press("Resume")
    XCTAssertTrue(rig.speaker.isSpeaking && !rig.speaker.isPaused)
    XCTAssertEqual(rig.players.count, 1, "the same item goes on")
    for number in 2...3 {
      rig.finish()
      try await rig.wait { rig.players.count == number }
    }
    XCTAssertEqual(rig.spoken.all, ["Перший.", "Другий.", "Третій."])
    XCTAssertFalse(rig.overlapped)
  }

  /// The same item goes on, and the summaries that wait are kept.
  @MainActor
  func testEscapePausesAndResumesWithoutLosingTheQueue() async throws {
    let rig = try Rig()
    defer { rig.close() }
    rig.app.readSummary(.claude, "Перший.")
    rig.app.readSummary(.codex, "Другий.")
    try await rig.wait { rig.players.count == 1 }
    for _ in 1...2 {
      rig.app.escape.action()
      try await rig.settle()
      XCTAssertTrue(rig.speaker.isPaused)
      XCTAssertEqual(rig.button.accessibilityLabel(), "Paused")
      rig.app.escape.action()
      XCTAssertTrue(rig.speaker.isSpeaking && !rig.speaker.isPaused)
      XCTAssertEqual(rig.players.count, 1)
    }
    rig.finish()
    try await rig.wait { rig.players.count == 2 }
    XCTAssertEqual(rig.spoken.all, ["Перший.", "Другий."])
    XCTAssertFalse(rig.notes.contains { $0.hasSuffix("end stopped") })
  }

  @MainActor
  func testItemThatEndsWhilePausedHoldsTheQueue() async throws {
    let rig = try Rig()
    defer { rig.close() }
    rig.app.readSummary(.claude, "Перший.")
    rig.app.readSummary(.codex, "Другий.")
    try await rig.wait { rig.players.count == 1 }
    rig.press("Pause")
    rig.finish()
    try await rig.wait { !rig.speaker.isSpeaking }
    try await rig.settle()
    XCTAssertEqual(rig.players.count, 1)
    XCTAssertEqual(rig.button.accessibilityLabel(), "Paused")
    XCTAssertEqual(rig.app.statusMenu.item(withTitle: "Stop")?.isEnabled, true)
    rig.press("Resume")
    try await rig.wait { rig.players.count == 2 }
    XCTAssertEqual(rig.spoken.all, ["Перший.", "Другий."])
  }

  /// The rest that the local voice takes over waits for Resume too.
  @MainActor
  func testItemThatFailsWhilePausedGoesOnLocallyAfterResume() async throws {
    let rig = try Rig()
    defer { rig.close() }
    rig.app.readSummary(.claude, "Перший.")
    rig.app.readSummary(.codex, "Другий.")
    try await rig.wait { rig.players.count == 1 }
    rig.press("Pause")
    rig.finish(success: false)
    try await rig.wait { rig.manual.count == 1 }
    try await rig.settle()
    XCTAssertTrue(rig.speaker.isPaused)
    XCTAssertEqual(rig.button.accessibilityLabel(), "Paused")
    XCTAssertEqual(rig.players.count, 1)
    rig.press("Resume")
    XCTAssertFalse(rig.speaker.isPaused)
    rig.finishManual()
    try await rig.wait { rig.players.count == 2 }
    XCTAssertEqual(rig.spoken.all, ["Перший.", "Другий."])
  }

  @MainActor
  func testFailureOfTheMiddleItemDoesNotStopTheQueue() async throws {
    let rig = try Rig()
    defer { rig.close() }
    for (agent, text) in Self.burst.prefix(3) { rig.app.readSummary(agent, text) }
    for number in 1...3 {
      try await rig.wait { rig.players.count == number }
      rig.finish(success: number != 2)
      // The item that failed is read by the local voice before the next one starts.
      if number == 2 {
        try await rig.wait { rig.manual.count == 1 }
        rig.finishManual()
      }
    }
    try await rig.wait { !rig.speaker.isSpeaking }
    XCTAssertEqual(rig.spoken.all, Self.burst.prefix(3).map(\.1))
  }

  @MainActor
  func testAnItemThatCannotStartIsPassed() async throws {
    let rig = try Rig()
    defer { rig.close() }
    // A chosen voice that is gone is never replaced, so this agent stays silent.
    _ = VoicePreference(in: rig.defaults).select("missing.voice", for: .codex) { _ in true }
    rig.app.readSummary(.claude, "Перший.")
    rig.app.readSummary(.codex, "Без голосу.")
    rig.app.readSummary(.pi, "Третій.")
    try await rig.wait { rig.players.count == 1 }
    rig.finish()
    try await rig.wait { rig.players.count == 2 }
    XCTAssertEqual(rig.spoken.all, ["Перший.", "Третій."])
  }

  @MainActor
  func testStopAndControlEscapeMeanSilence() async throws {
    for title in ["Stop", "Read Selection"] {
      let rig = try Rig()
      defer { rig.close() }
      for (agent, text) in Self.burst { rig.app.readSummary(agent, text) }
      try await rig.wait { rig.players.count == 1 }
      // Read Selection is the Control-Escape toggle.
      rig.press(title)
      rig.stopped()
      try await rig.settle()
      XCTAssertFalse(rig.speaker.isSpeaking)
      XCTAssertEqual(rig.players.count, 1, title)
      // Events after Stop are accepted again, after the spoken confirmation.
      rig.app.readSummary(.pi, "Новий.")
      try await rig.settle()
      XCTAssertTrue(rig.messages.isEmpty, "no spoken confirmation")
      try await rig.wait { rig.players.count == 2 }
      XCTAssertEqual(rig.spoken.all.last, "Новий.")
    }
  }

  /// Stop from the menu and Control-Escape, with the stopped player reporting late.
  @MainActor
  func testAfterStopNothingStartsByItselfAndLateCallbacksAreIgnored() async throws {
    for way in ["Stop", "Read Selection"] {
      let rig = try Rig()
      defer { rig.close() }
      for (agent, text) in Self.burst { rig.app.readSummary(agent, text) }
      try await rig.wait { rig.players.count == 1 }
      let old = rig.players[0]
      rig.press(way)
      XCTAssertFalse(rig.speaker.isSpeaking, way)
      rig.stopped()
      for success in [true, false] {
        rig.speaker.audioPlayerDidFinishPlaying(old, successfully: success)
        rig.speaker.audioPlayerDecodeErrorDidOccur(old, error: nil)
      }
      await rig.timer.fire()
      try await rig.settle()
      XCTAssertEqual(rig.players.count, 1, way)
      XCTAssertTrue(rig.messages.isEmpty, way)
      // The next event plays normally, and a callback of the old item does not end it.
      rig.app.readSummary(.pi, "Після зупинки.")
      try await rig.wait { rig.players.count == 2 }
      rig.speaker.audioPlayerDidFinishPlaying(old, successfully: true)
      try await rig.settle()
      XCTAssertTrue(rig.speaker.isSpeaking, way)
      XCTAssertEqual(rig.spoken.all, ["Клод перший.", "Після зупинки."], way)
    }
  }

  @MainActor
  func testSwitchingSummariesOffNeverInterruptsManualReading() async throws {
    let rig = try Rig()
    defer { rig.close() }
    let window = rig.app.settingsWindow
    func flip() {
      window.summaries.state = window.summaries.state == .on ? .off : .on
      _ = window.summaries.sendAction(window.summaries.action, to: window.summaries.target)
    }
    rig.press("Read Selection")
    try await rig.wait { rig.manual.count == 1 }
    rig.app.readSummary(.claude, "Чекає.")
    flip()
    XCTAssertTrue(rig.speaker.isSpeaking && !rig.speaker.isPaused)
    rig.app.readSummary(.codex, "Вимкнено.")
    flip()
    XCTAssertTrue(rig.speaker.isSpeaking)
    XCTAssertEqual(rig.manual.count, 1)
    rig.finishManual()
    try await rig.settle()
    XCTAssertFalse(rig.speaker.isSpeaking)
    XCTAssertEqual(rig.players.count, 0, "nothing blocked or cleared comes back")
  }

  @MainActor
  func testSwitchingSummariesOffClearsTheQueue() async throws {
    let rig = try Rig()
    defer { rig.close() }
    let window = rig.app.settingsWindow
    func flip() {
      window.summaries.state = window.summaries.state == .on ? .off : .on
      _ = window.summaries.sendAction(window.summaries.action, to: window.summaries.target)
    }
    for (agent, text) in Self.burst { rig.app.readSummary(agent, text) }
    try await rig.wait { rig.players.count == 1 }
    flip()
    rig.stopped()
    XCTAssertFalse(rig.speaker.isSpeaking)
    rig.app.readSummary(.pi, "Вимкнено.")
    flip()
    try await rig.settle()
    XCTAssertEqual(rig.players.count, 1, "nothing old comes back")
    rig.app.readSummary(.pi, "Знову.")
    try await rig.wait { rig.players.count == 2 }
    XCTAssertEqual(rig.spoken.all, ["Клод перший.", "Знову."])
  }

  @MainActor
  func testOneAgentOffKeepsTheOthersInOrder() async throws {
    let rig = try Rig()
    defer { rig.close() }
    let window = rig.app.settingsWindow
    for (agent, text) in Self.burst { rig.app.readSummary(agent, text) }
    rig.app.readSummary(.codex, "Кодекс п’ятий.")
    try await rig.wait { rig.players.count == 1 }
    let claude = try XCTUnwrap(window.agents[.claude])
    claude.read.isEnabled = true
    claude.read.performClick(nil)
    rig.stopped()
    for number in 2...4 {
      try await rig.wait { rig.players.count == number }
      rig.finish()
    }
    try await rig.wait { !rig.speaker.isSpeaking }
    try await rig.settle()
    XCTAssertEqual(rig.spoken.all, ["Клод перший.", "Кодекс другий.", "Пі третій.", "Кодекс п’ятий."])
    XCTAssertEqual(rig.players.count, 4)
  }

  @MainActor
  func testChangingTheVoiceNeverCutsASummary() async throws {
    let rig = try Rig()
    defer { rig.close() }
    rig.app.readSummary(.claude, "Перший.")
    rig.app.readSummary(.codex, "Другий.")
    try await rig.wait { rig.players.count == 1 }
    let popup = try XCTUnwrap(rig.app.settingsWindow.agents[.claude]?.voice)
    let menu = try XCTUnwrap(popup.menu)
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "Use Default Voice"))
    XCTAssertNil(VoicePreference(in: rig.defaults).overrideIdentifier(for: .claude))
    try await rig.settle()
    XCTAssertTrue(rig.speaker.isSpeaking)
    XCTAssertEqual(rig.players.count, 1, "the first summary goes on")
    rig.finish()
    try await rig.wait { rig.players.count == 2 }
    XCTAssertEqual(rig.spoken.all, ["Перший.", "Другий."])
    XCTAssertFalse(rig.notes.contains { $0.contains("stopped") }, "\(rig.notes)")
  }

  @MainActor
  func testManualReadingIsNeverInterrupted() async throws {
    let rig = try Rig()
    defer { rig.close() }
    rig.press("Read Selection")
    // Already while the selection is being fetched.
    rig.app.readSummary(.claude, "Перший.")
    try await rig.wait { rig.manual.count == 1 }
    rig.app.readSummary(.codex, "Другий.")
    try await rig.settle()
    XCTAssertEqual(rig.players.count, 0)
    rig.finishManual()
    try await rig.wait { rig.players.count == 1 }
    rig.finish()
    try await rig.wait { rig.players.count == 2 }
    XCTAssertEqual(rig.spoken.all, ["Перший.", "Другий."])
    XCTAssertFalse(rig.overlapped)
  }

  @MainActor
  func testStopDuringManualReadingClearsWaitingSummaries() async throws {
    let rig = try Rig()
    defer { rig.close() }
    rig.press("Read Selection")
    try await rig.wait { rig.manual.count == 1 }
    rig.app.readSummary(.claude, "Перший.")
    rig.press("Stop")
    try await rig.settle()
    rig.stopped()
    for message in rig.messages { rig.feedback.speechSynthesizer(message.0, didFinish: message.1) }
    try await rig.settle()
    XCTAssertFalse(rig.speaker.isSpeaking)
    XCTAssertEqual(rig.players.count, 0)
  }

  @MainActor
  func testAVoiceThatNeverFinishesDoesNotBlockTheQueue() async throws {
    let rig = try Rig()
    defer { rig.close() }
    rig.app.readSummary(.claude, "Завис.")
    rig.app.readSummary(.codex, "Другий.")
    try await rig.wait { rig.players.count == 1 }
    func armed() async throws {
      let limit = ContinuousClock.now + .seconds(5)
      while await rig.timer.count != 1 && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(2)) }
      try await rig.settle()
      let count = await rig.timer.count
      XCTAssertEqual(count, 1)
    }
    try await armed()
    // Paused time does not count.
    rig.press("Pause")
    try await rig.settle()
    let paused = await rig.timer.count
    XCTAssertEqual(paused, 0)
    rig.press("Resume")
    try await armed()
    await rig.timer.fire()
    rig.stopped()
    try await rig.wait { rig.players.count == 2 }
    XCTAssertEqual(rig.spoken.all, ["Завис.", "Другий."])
  }

  @MainActor
  private func armed(_ rig: Rig) async throws {
    let limit = ContinuousClock.now + .seconds(5)
    while await rig.timer.count == 0 && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(2)) }
    try await rig.settle()
    let count = await rig.timer.count
    XCTAssertEqual(count, 1)
  }

  @MainActor
  func testASpokenConfirmationThatNeverFinishesDoesNotBlockTheQueue() async throws {
    // The local message, and the cloud one that arrives while a summary already waits.
    for cloud in [false, true] {
      let rig = try Rig()
      defer { rig.close() }
      var arrived = false
      if cloud {
        _ = VoicePreference(in: rig.defaults).select(OpenAIVoice.marin.identifier, for: nil) { _ in true }
        rig.keychain.answerAlways(.key("fake"))
        rig.confirm = {
          while !arrived { try await Task.sleep(for: .milliseconds(2)) }
          return OpenAIReader.wave(Data(repeating: 0, count: 2400))
        }
      }
      rig.press("Read Selection")
      try await rig.wait { rig.speaker.isSpeaking }
      rig.press("Stop")
      rig.stopped()
      if !cloud { try await rig.wait { rig.messages.count == 1 } }
      rig.app.readSummary(.codex, "Другий.")
      arrived = true
      try await armed(rig)
      let before = rig.spoken.all
      XCTAssertFalse(before.contains("Другий."))
      await rig.timer.fire()
      try await rig.wait { rig.spoken.all.last == "Другий." }
    }
  }

  @MainActor
  func testQuietManualReadingDoesNotBlockTheQueue() async throws {
    let rig = try Rig()
    defer { rig.close() }
    rig.press("Read Selection")
    try await rig.wait { rig.manual.count == 1 }
    rig.app.readSummary(.claude, "Перший.")
    try await armed(rig)
    // However long it takes, a reading that still sounds is not cut off.
    await rig.timer.fire()
    try await armed(rig)
    XCTAssertTrue(rig.speaker.isSpeaking)
    XCTAssertEqual(rig.players.count, 0)
    // Quiet at one look only: the report of a finished sentence may still be on its way.
    rig.sounding = false
    await rig.timer.fire()
    try await armed(rig)
    XCTAssertTrue(rig.speaker.isSpeaking)
    XCTAssertEqual(rig.players.count, 0)
    await rig.timer.fire()
    try await rig.wait { rig.spoken.all == ["Перший."] }
  }

  @MainActor
  private func openSettings(_ rig: Rig) -> SettingsWindow {
    let window = rig.app.settingsWindow
    window.show(keyAccess: rig.key.access, provider: .openAI)
    return window
  }

  @MainActor
  private func localTexts(_ rig: Rig) -> [String] { rig.manual.map(\.1.speechString) }

  /// Every item is read exactly once and in order: by the cloud, or by the local voice.
  @MainActor
  func testWithoutTheKeyTheLocalVoiceReadsEveryItemInOrder() async throws {
    for answer in [CloudKey.Read.denied, .missing] {
      let rig = try Rig(locked: true)
      defer { rig.close() }
      rig.keychain.answerAlways(answer)
      let saved = SummaryAgent.allCases.map { VoicePreference(in: rig.defaults).overrideIdentifier(for: $0) }
      for (agent, text) in Self.burst { rig.app.readSummary(agent, text) }
      for number in 1...4 {
        try await rig.wait { rig.manual.count == number }
        try await rig.settle()
        XCTAssertEqual(rig.manual.count, number)
        rig.finishManual()
      }
      try await rig.wait { !rig.speaker.isSpeaking }
      XCTAssertEqual(localTexts(rig), Self.burst.map(\.1))
      XCTAssertEqual(rig.players.count, 0)
      XCTAssertEqual(rig.keychain.interactiveReads, 0, "a summary never asks")
      XCTAssertFalse(rig.overlapped)
      XCTAssertEqual(SummaryAgent.allCases.map { VoicePreference(in: rig.defaults).overrideIdentifier(for: $0) }, saved)
      let reason: String
      if case .missing = answer { reason = "no key" } else { reason = "no access to the key" }
      XCTAssertEqual(Array(rig.notes.prefix(2)),
                     ["summary 1 claude start", "summary 1 claude end finished (local voice: \(reason))"])
      XCTAssertEqual(rig.notes.count, 8, "one line at the start and one at the end")
    }
  }

  /// One line per summary, whichever voices read it.
  @MainActor
  func testASummaryIsLoggedOnceWithTheVoicesThatReadIt() async throws {
    let local = Speaker.title(of: try XCTUnwrap(Speaker.ukrainianVoices().first, "Requires a Ukrainian system voice"))
    let cloud = "OpenAI · Marin (AI)"
    func log(_ rig: Rig) -> ReadingLog {
      let log = ReadingLog(file: FileManager.default.temporaryDirectory.appendingPathComponent(rig.suite + "/reading.log"))
      rig.app.readingLog = log
      addTeardownBlock { try? FileManager.default.removeItem(at: log.file.deletingLastPathComponent()) }
      return log
    }
    func lines(_ log: ReadingLog) -> [String] {
      log.entries().reversed().map { "\($0.source) | \($0.voice) | \($0.characters) | \($0.resume ?? "")" }
    }

    // The cloud never answers: only the local voice is named.
    let silent = try Rig(locked: true)
    defer { silent.close() }
    silent.keychain.answerAlways(.missing)
    let silentLog = log(silent)
    silent.app.readSummary(.claude, "Перший.", session: "hash", resume: "claude --resume a-1")
    try await silent.wait { silent.manual.count == 1 }
    silent.finishManual()
    try await silent.wait { !silentLog.entries().isEmpty }
    try await silent.settle()
    XCTAssertEqual(lines(silentLog), ["Claude Code (no key) | \(local) | 7 | claude --resume a-1"])

    // The cloud reads one sentence and fails in the second.
    let rig = try Rig()
    defer { rig.close() }
    let rigLog = log(rig)
    rig.app.readSummary(.claude, "Перше речення. Друге речення.")
    try await rig.wait { rig.players.count == 1 }
    rig.finish()
    try await rig.wait { rig.players.count == 2 }
    rig.finish(success: false)
    try await rig.wait { rig.manual.count == 1 }
    rig.finishManual()
    try await rig.wait { !rigLog.entries().isEmpty }
    // The cloud reads everything, then a reading is stopped, then one ends because the app quits.
    rig.app.readSummary(.codex, "Другий.")
    try await rig.wait { rig.players.count == 3 }
    rig.finish()
    try await rig.wait { rigLog.entries().count == 2 }
    rig.app.readSummary(.pi, "Третій.")
    try await rig.wait { rig.players.count == 4 }
    rig.press("Stop")
    rig.stopped()
    try await rig.wait { rigLog.entries().count == 3 }
    rig.app.readSummary(.pi, "Четвертий.")
    try await rig.wait { rig.players.count == 5 }
    rig.app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    XCTAssertEqual(lines(rigLog), [
      "Claude Code (cloud failed) | \(cloud), \(local) | 29 | ",
      "Codex CLI | \(cloud) | 7 | ",
      "Pi | \(cloud) | 7 | ",
      "Pi | \(cloud) | 10 | ",
    ])
  }

  /// Stopped while the cloud still prepares the first sentence: nothing sounded, so nothing is logged.
  @MainActor
  func testAReadingWithoutSoundIsNotLogged() async throws {
    let rig = try Rig()
    defer { rig.close() }
    let log = ReadingLog(file: FileManager.default.temporaryDirectory.appendingPathComponent(rig.suite + "/reading.log"))
    defer { try? FileManager.default.removeItem(at: log.file.deletingLastPathComponent()) }
    rig.app.readingLog = log
    // One earlier reading that sounded must not count for the next one.
    for sounds in [true, false] {
      if sounds { rig.cloud.set { _ in nil } } else { rig.cloud.set { _ in try await Task.sleep(for: .seconds(60)); return nil } }
      rig.app.readSummary(.claude, sounds ? "Перший." : "Другий.")
      try await rig.wait { rig.spoken.all.count == (sounds ? 1 : 2) }
      if sounds { try await rig.wait { rig.players.count == 1 }; rig.finish() } else { rig.press("Stop") }
      try await rig.wait { !rig.speaker.isSpeaking }
      try await rig.settle()
      XCTAssertEqual(log.entries().map(\.characters), [7])
    }
    XCTAssertEqual(log.entries().map(\.source), ["Claude Code"])
  }

  /// A summary keeps the folder it came from, whatever the session does while it waits.
  @MainActor
  func testAWaitingSummaryKeepsItsResumeCommand() async throws {
    let rig = try Rig()
    defer { rig.close() }
    let log = ReadingLog(file: FileManager.default.temporaryDirectory.appendingPathComponent(rig.suite + "/reading.log"))
    defer { try? FileManager.default.removeItem(at: log.file.deletingLastPathComponent()) }
    rig.app.readingLog = log
    for folder in ["/tmp/a", "/tmp/b", "/tmp/c"] {
      rig.app.readSummary(.codex, folder, session: "hash", resume: AgentSession(id: "s-1", folder: folder)?.resumeCommand(for: .codex))
    }
    rig.app.readSummary(.codex, "/tmp/d", session: "other", resume: AgentSession(id: "s-2", folder: "/tmp/d")?.resumeCommand(for: .codex))
    rig.app.endSession("hash")
    for number in 1...4 {
      try await rig.wait { rig.players.count == number }
      rig.finish()
      try await rig.wait { log.entries().count == number }
    }
    XCTAssertEqual(log.entries().reversed().map(\.resume), [
      "cd '/tmp/a' && codex resume s-1", "cd '/tmp/b' && codex resume s-1",
      "cd '/tmp/c' && codex resume s-1", "cd '/tmp/d' && codex resume s-2",
    ])
  }

  @MainActor
  func testSettingsSaysSoAndOnlyItsButtonAsks() async throws {
    let rig = try Rig(locked: true)
    defer { rig.close() }
    rig.keychain.answerAlways(.denied)
    let window = openSettings(rig)
    let allow = try XCTUnwrap(window.keys[.openAI]).allow
    window.show(.voices)
    XCTAssertTrue(window.keyNotice.isHidden)
    let before = window.frame.height
    rig.app.readSummary(.claude, "Перший.")
    try await rig.wait { rig.manual.count == 1 }
    rig.finishManual()
    try await rig.wait { !window.keyNotice.isHidden }
    XCTAssertEqual(window.keyNotice.stringValue, "OpenAI key needs access. Allow it in API. Summaries use a local voice for now.")
    XCTAssertEqual(window.frame.height, before, "the notice scrolls with the tab")
    XCTAssertEqual(rig.keychain.interactiveReads, 0)
    rig.keychain.answerAlways(.key("fake"))
    window.show(.api)
    allow.performClick(nil)
    try await rig.wait { allow.isHidden && window.keyNotice.isHidden }
    XCTAssertEqual(rig.keychain.interactiveReads, 1)
    XCTAssertEqual(rig.spoken.all, [], "the button sends nothing")
    // From now on the key is in memory and the cloud voice reads.
    let reads = rig.keychain.reads
    rig.app.readSummary(.claude, "Хмара.")
    try await rig.wait { rig.players.count == 1 }
    XCTAssertEqual(rig.keychain.reads, reads)
    rig.finish()
  }

  @MainActor
  func testAnOpenDialogNeverHoldsSummaries() async throws {
    let rig = try Rig(locked: true)
    defer { rig.close() }
    rig.keychain.answerAlways(.denied)
    rig.keychain.holdInteractive()
    let window = openSettings(rig)
    let allow = try XCTUnwrap(window.keys[.openAI]).allow
    allow.target?.perform(allow.action, with: allow)
    try await rig.wait { rig.keychain.interactiveReads == 1 }
    rig.app.readSummary(.claude, "Перший.")
    rig.app.readSummary(.pi, "Другий.")
    for number in 1...2 {
      try await rig.wait { rig.manual.count == number }
      rig.finishManual()
    }
    XCTAssertEqual(localTexts(rig), ["Перший.", "Другий."])
    XCTAssertEqual(rig.keychain.reads, 1, "nothing waits behind the dialog or opens another")
    rig.keychain.releaseInteractive()
  }

  @MainActor
  func testSelectionWaitingForTheKeyDoesNotHoldSummaries() async throws {
    let rig = try Rig(locked: true)
    defer { rig.close() }
    _ = VoicePreference(in: rig.defaults).select(OpenAIVoice.marin.identifier, for: nil) { _ in true }
    rig.keychain.holdInteractive()
    rig.press("Read Selection")
    try await rig.wait { rig.keychain.interactiveReads == 1 }
    for (agent, text) in Self.burst.prefix(3) { rig.app.readSummary(agent, text) }
    for number in 1...2 {
      try await rig.wait { rig.manual.count == number }
      rig.finishManual()
    }
    try await rig.wait { rig.manual.count == 3 }
    // Access is granted while the third summary is read: the selection waits for its end.
    rig.keychain.answerAlways(.key("fake"))
    rig.keychain.releaseInteractive()
    try await rig.settle()
    XCTAssertEqual(rig.players.count, 0)
    rig.app.readSummary(.pi, "Після виділення.")
    rig.finishManual()
    try await rig.wait { rig.players.count == 1 }
    XCTAssertEqual(rig.spoken.all, ["Вручну."])
    rig.finish()
    try await rig.wait { rig.players.count == 2 }
    XCTAssertEqual(rig.spoken.all, ["Вручну.", "Після виділення."])
    XCTAssertEqual(localTexts(rig), Self.burst.prefix(3).map(\.1))
    XCTAssertEqual(rig.keychain.interactiveReads, 1)
  }

  @MainActor
  func testRefusedOrStoppedSelectionReadsNothingAndAsksOnce() async throws {
    let rig = try Rig(locked: true)
    defer { rig.close() }
    _ = VoicePreference(in: rig.defaults).select(OpenAIVoice.marin.identifier, for: nil) { _ in true }
    rig.press("Read Selection")
    try await rig.wait { rig.errors.count == 1 }
    XCTAssertEqual(rig.keychain.interactiveReads, 1)
    XCTAssertEqual(rig.spoken.all, [])
    try await rig.settle()
    XCTAssertEqual(rig.app.statusMenu.item(withTitle: "Stop")?.isEnabled, false)
    XCTAssertEqual(rig.button.accessibilityLabel(), "Chytanka")
    // Stop while the dialog is open drops the selection.
    rig.keychain.holdInteractive()
    rig.press("Read Selection")
    try await rig.wait { rig.keychain.interactiveReads == 2 }
    rig.app.readSummary(.claude, "Перший.")
    try await rig.wait { rig.manual.count == 1 }
    rig.press("Stop")
    rig.keychain.answerAlways(.key("fake"))
    rig.keychain.releaseInteractive()
    try await rig.settle()
    XCTAssertEqual(rig.players.count, 0)
    XCTAssertFalse(rig.speaker.isSpeaking)
  }

  @MainActor
  func testAWaitingSelectionCanBeStoppedEveryWay() async throws {
    for way in ["Stop", "Read Selection", "Escape"] {
      let rig = try Rig(locked: true)
      defer { rig.close() }
      _ = VoicePreference(in: rig.defaults).select(OpenAIVoice.marin.identifier, for: nil) { _ in true }
      rig.keychain.holdInteractive()
      rig.press("Read Selection")
      try await rig.wait { rig.keychain.interactiveReads == 1 }
      try await rig.settle()
      XCTAssertEqual(rig.app.statusMenu.item(withTitle: "Stop")?.isEnabled, true)
      if way == "Escape" { rig.app.escape.action() } else { rig.press(way) }
      XCTAssertEqual(rig.app.statusMenu.item(withTitle: "Stop")?.isEnabled, false, way)
      rig.keychain.answerAlways(.key("fake"))
      rig.keychain.releaseInteractive()
      try await rig.settle()
      XCTAssertFalse(rig.speaker.isSpeaking, way)
      XCTAssertEqual(rig.spoken.all, [], way)
      XCTAssertTrue(rig.messages.isEmpty, way)
      XCTAssertEqual(rig.keychain.interactiveReads, 1, way)
    }
  }

  @MainActor
  func testTranslationWithALocalVoiceNeverAsks() async throws {
    let rig = try Rig(locked: true)
    defer { rig.close() }
    TranslationPreference(in: rig.defaults).isEnabled = true
    rig.selected = "The weather in Kyiv is warm today and tomorrow it will change."
    rig.press("Read Selection")
    try await rig.wait { rig.errors.count == 1 }
    XCTAssertEqual(rig.keychain.interactiveReads, 0)
  }

  /// A cloud that fails or is too slow before any sound: the local voice, once.
  @MainActor
  func testCloudFailureBeforeTheFirstSoundIsReadLocally() async throws {
    for slow in [false, true] {
      let rig = try Rig()
      defer { rig.close() }
      rig.cloud.set { text in
        guard text == "Кодекс другий." else { return nil }
        if !slow { throw OpenAIReader.Failure.unavailable }
        // Never answers and ignores cancellation.
        await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
        return nil
      }
      for (agent, text) in Self.burst.prefix(3) { rig.app.readSummary(agent, text) }
      try await rig.wait { rig.players.count == 1 }
      rig.finish()
      if slow {
        try await rig.wait { rig.spoken.all.count == 2 }
        try await rig.settle()
        XCTAssertEqual(rig.manual.count, 0)
        await rig.startTimer.fire()
      }
      try await rig.wait { rig.manual.count == 1 }
      XCTAssertEqual(localTexts(rig), ["Кодекс другий."])
      rig.finishManual()
      try await rig.wait { rig.players.count == 2 }
      XCTAssertEqual(rig.spoken.all, Self.burst.prefix(3).map(\.1))
      try await rig.wait { rig.notes.contains("summary 2 codex end finished (local voice: \(slow ? "cloud too slow" : "cloud failed"))") }
      XCTAssertFalse(rig.overlapped)
    }
  }

  @MainActor
  func testCloudFailureAfterTheFirstSoundReadsOnlyTheRestLocally() async throws {
    let rig = try Rig()
    defer { rig.close() }
    rig.cloud.set { text in
      if text.hasPrefix("Друге") { throw OpenAIReader.Failure.unavailable }
      return nil
    }
    rig.app.readSummary(.claude, "Перше довге речення тут. Друге довге речення тут.")
    rig.app.readSummary(.pi, "Третій.")
    try await rig.wait { rig.players.count == 1 }
    rig.finish()
    try await rig.wait { rig.manual.count == 1 }
    XCTAssertEqual(localTexts(rig), ["Друге довге речення тут."], "what was heard is not said again")
    rig.finishManual()
    try await rig.wait { rig.players.count == 2 }
    XCTAssertTrue(rig.notes.contains("summary 1 claude end finished (local voice: cloud failed)"))
    XCTAssertEqual(rig.spoken.all.last, "Третій.")
    XCTAssertFalse(rig.overlapped)
  }

  /// A sentence cut off by a playback error was not heard to the end, so it is read again.
  @MainActor
  func testASentenceCutOffIsReadLocallyWithTheRest() async throws {
    let rig = try Rig()
    defer { rig.close() }
    rig.app.readSummary(.claude, "Перше довге речення тут. Друге довге речення тут. Третє довге речення тут.")
    try await rig.wait { rig.players.count == 1 }
    rig.finish()
    try await rig.wait { rig.players.count == 2 }
    rig.finish(success: false)
    try await rig.wait { rig.manual.count == 1 }
    XCTAssertEqual(localTexts(rig), ["Друге довге речення тут. Третє довге речення тут."])
    XCTAssertFalse(rig.overlapped)
  }

  @MainActor
  func testPauseDuringAFailingRequestHoldsTheLocalReading() async throws {
    let rig = try Rig()
    defer { rig.close() }
    let gate = Gate()
    rig.cloud.set { _ in
      await gate.wait()
      throw OpenAIReader.Failure.unavailable
    }
    rig.app.readSummary(.claude, "Перший.")
    try await rig.wait { rig.spoken.all.count == 1 }
    rig.press("Pause")
    await gate.open()
    try await rig.wait { rig.manual.count == 1 }
    XCTAssertTrue(rig.speaker.isPaused)
  }

  /// Stop and Off while the cloud request or the quiet key read is still on its way.
  @MainActor
  func testStopAndOffWhileNothingSoundsYet() async throws {
    for off in [false, true] {
      let rig = try Rig()
      defer { rig.close() }
      let gate = Gate()
      rig.cloud.set { _ in
        await gate.wait()
        throw OpenAIReader.Failure.unavailable
      }
      for (agent, text) in Self.burst { rig.app.readSummary(agent, text) }
      try await rig.wait { rig.spoken.all.count == 1 }
      if off {
        let window = rig.app.settingsWindow
        window.summaries.state = .off
        _ = window.summaries.sendAction(window.summaries.action, to: window.summaries.target)
      } else {
        rig.press("Stop")
      }
      await gate.open()
      await rig.startTimer.fire()
      try await rig.settle()
      XCTAssertFalse(rig.speaker.isSpeaking)
      XCTAssertEqual(rig.manual.count, 0, "a stopped item is not taken over by the local voice")
      XCTAssertEqual(rig.spoken.all.count, 1)
      XCTAssertEqual(rig.notes.filter { $0.hasSuffix(off ? "end off" : "end stopped") }.count, 4)
    }
  }

  @MainActor
  func testReplacingTheKeyForgetsAnEarlierRead() async throws {
    let keychain = Keychain()
    keychain.holdInteractive()
    let key = CloudKey(read: { keychain.read($0) })
    keychain.answerAlways(.key("old"))
    let first = Task { try await key.value(interactive: true) }
    while keychain.reads == 0 { try await Task.sleep(for: .milliseconds(2)) }
    key.replace(with: "new")
    keychain.releaseInteractive()
    let value = try await first.value
    XCTAssertEqual(value, "new")
    key.replace(with: nil)
    XCTAssertEqual(key.access, .missing)
  }

  /// Parallel hooks of three agents write to the real socket while the app reads nothing, so
  /// every datagram has to stay in the kernel buffer. Then each one is read exactly once.
  @MainActor
  func testBurstThroughTheRealHookLosesAndRepeatsNothing() async throws {
    let rig = try Rig()
    defer { rig.close() }
    let home = URL(fileURLWithPath: "/tmp").appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: home) }
    var received: [String] = []
    try rig.app.summaries.listen(home: home) { agent, text, _, _ in
      received.append(text)
      rig.app.readSummary(agent, text)
    }
    let script = StatusIconTests.resources.appendingPathComponent("agent-stop.py")
    // Far more than the 4 KB a datagram socket holds by default.
    let tail = String(repeating: "слово ", count: 90).trimmingCharacters(in: .whitespaces)
    let events: [(String, String, String)] = [
      ("claude-summary", "a", "Клод один " + tail), ("codex", "b", "Кодекс два " + tail),
      ("pi", "c", "Пі три " + tail), ("claude-parallel", "d", "Клод чотири " + tail),
      ("codex", "e", "Однаковий " + tail), ("codex", "f", "Однаковий " + tail),
      // Claude Code sends no turn id: the prompt id keeps equal replies apart.
      ("claude-summary", "g", "Клод один " + tail),
      // The same event delivered twice.
      ("pi", "c", "Пі три " + tail),
    ]
    let processes = try events.map { mode, turn, text in
      let process = Process(), input = Pipe()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
      process.arguments = ["-I", script.path, mode]
      process.environment = ["HOME": home.path]
      process.standardInput = input
      process.standardOutput = FileHandle.nullDevice
      let data = try JSONSerialization.data(withJSONObject: [
        "hook_event_name": "Stop", "session_id": mode, "turn_id": turn, "prompt_id": turn,
        "last_assistant_message": "Підсумок для Читанки: " + text, "cwd": home.path,
      ])
      try process.run()
      input.fileHandleForWriting.write(data)
      try input.fileHandleForWriting.close()
      return process
    }
    // Blocking the main actor on purpose: the listener cannot run until all hooks are done.
    for process in processes { process.waitUntilExit() }
    XCTAssertTrue(received.isEmpty)
    let expected = events.dropLast().map(\.2).sorted()
    try await rig.wait { received.count == expected.count }
    try await rig.settle()
    XCTAssertEqual(received.sorted(), expected)
    for number in 1...expected.count {
      try await rig.wait { rig.players.count == number }
      rig.finish()
    }
    try await rig.wait { !rig.speaker.isSpeaking }
    XCTAssertEqual(rig.spoken.all, received, "spoken in the order of arrival")
    XCTAssertFalse(rig.overlapped)
  }

  /// A full receive buffer makes the hook wait instead of dropping the summary.
  func testHookWaitsForRoomInTheSocket() throws {
    let home = URL(fileURLWithPath: "/tmp").appendingPathComponent(UUID().uuidString)
    let directory = home.appendingPathComponent(".chytanka")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: home) }
    let path = directory.appendingPathComponent("agent.sock").path
    func address() -> sockaddr_un {
      var address = sockaddr_un()
      address.sun_family = sa_family_t(AF_UNIX)
      address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
      withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
      return address
    }
    func use(_ fd: Int32, _ call: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
      var value = address()
      return withUnsafePointer(to: &value) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { call(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
      }
    }
    let server = socket(AF_UNIX, SOCK_DGRAM, 0), filler = socket(AF_UNIX, SOCK_DGRAM, 0)
    defer { close(server); close(filler) }
    XCTAssertEqual(use(server, { Darwin.bind($0, $1, $2) }), 0)
    XCTAssertEqual(use(filler, { Darwin.connect($0, $1, $2) }), 0)
    XCTAssertEqual(fcntl(filler, F_SETFL, O_NONBLOCK), 0)
    let block = [UInt8](repeating: 0, count: 500)
    var sent = 0
    while send(filler, block, block.count, 0) == block.count { sent += 1 }
    XCTAssertGreaterThan(sent, 0)

    let process = Process(), input = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = ["-I", StatusIconTests.resources.appendingPathComponent("agent-stop.py").path, "claude-summary"]
    process.environment = ["HOME": home.path]
    process.standardInput = input
    try process.run()
    input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: [
      "hook_event_name": "Stop", "session_id": "s", "cwd": home.path,
      "last_assistant_message": "Підсумок для Читанки: " + String(repeating: "слово ", count: 90),
    ]))
    try input.fileHandleForWriting.close()
    Thread.sleep(forTimeInterval: 0.2)
    var bytes = [UInt8](repeating: 0, count: 2048)
    var summary = 0
    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    setsockopt(server, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    // The identity of the session comes right before the summary.
    for _ in 0...(sent + 1) {
      let count = recv(server, &bytes, bytes.count, 0)
      if count > 500 { summary += 1 }
    }
    process.waitUntilExit()
    XCTAssertEqual(summary, 1)
  }
}
