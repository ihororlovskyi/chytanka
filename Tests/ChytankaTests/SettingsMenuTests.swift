import AppKit
import ChytankaCore
import XCTest
@testable import chytanka

final class SettingsMenuTests: XCTestCase {
  @MainActor
  private func makeDefaults() throws -> UserDefaults {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
    return defaults
  }

  private func key(_ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
    try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
      context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
  }

  @MainActor
  func testSettingsCloseShortcutInBothLayouts() throws {
    _ = NSApplication.shared
    let window = SettingsWindow()
    let panel = Updater().panel
    for letter in ["w", "ц", "W", "Ц"] {
      let event = try key(letter, code: 13, letter == letter.uppercased() ? [.command, .capsLock] : .command)
      XCTAssertTrue(window.performKeyEquivalent(with: event))
      XCTAssertTrue(panel.performKeyEquivalent(with: event))
    }
  }

  @MainActor
  func testReviewsAskBeforeACloudVoiceReadsThem() throws {
    _ = NSApplication.shared
    let defaults = try makeDefaults()
    let preference = VoicePreference(in: defaults)
    let delegate = AppDelegate(speaker: Speaker(enqueue: { _, _ in }), feedback: Speaker(enqueue: { _, _ in }), settingsDefaults: defaults)
    let window = delegate.settingsWindow
    var questions = 0
    func click(answer: NSApplication.ModalResponse) {
      let timer = Timer(timeInterval: 0.1, repeats: false) { _ in
        MainActor.assumeIsolated {
          questions += 1
          NSApp.stopModal(withCode: answer)
        }
      }
      RunLoop.main.add(timer, forMode: .modalPanel)
      // Off while no socket is open, as in this test.
      window.reviews.isEnabled = true
      window.reviews.performClick(nil)
      timer.invalidate()
    }
    click(answer: .alertFirstButtonReturn)
    XCTAssertTrue(delegate.summaries[.review] && window.reviews.state == .on)
    click(answer: .alertFirstButtonReturn)
    XCTAssertEqual(questions, 0, "a local voice needs no question")

    preference.select(OpenAIVoice.sage.identifier, for: nil) { _ in true }
    click(answer: .alertFirstButtonReturn)
    XCTAssertTrue(!delegate.summaries[.review] && window.reviews.state == .off)
    click(answer: .alertSecondButtonReturn)
    XCTAssertTrue(delegate.summaries[.review] && window.reviews.state == .on)
    XCTAssertEqual(questions, 2)
    click(answer: .alertFirstButtonReturn)
    XCTAssertFalse(delegate.summaries[.review])
    XCTAssertEqual(questions, 2, "switching off needs no question")
  }

  @MainActor
  func testMenuRowsStayTheSameInEveryState() async throws {
    _ = NSApplication.shared
    let speaker = Speaker(pauseSpeech: { _ in true }, resumeSpeech: { _ in true }, enqueue: { _, _ in })
    let delegate = AppDelegate(speaker: speaker, feedback: Speaker(enqueue: { _, _ in }), settingsDefaults: try makeDefaults())
    delegate.bindReadingButton(nil)
    let menu = delegate.statusMenu
    var rows = ["About Chytanka", "-", "Enabled", "-", "Read Selection", "Pause", "Voices", "-", "Settings…", "Check for Updates…", "-", "Quit Chytanka"]
    // An alternate item is drawn only while its modifier is held.
    func visible() -> [String] {
      menu.items.filter { !$0.isHidden && !$0.isAlternate }.map { $0.isSeparatorItem ? "-" : $0.title }
    }
    let read = try XCTUnwrap(menu.item(withTitle: "Read Selection")), stop = try XCTUnwrap(menu.item(withTitle: "Stop"))
    XCTAssertEqual(read.keyEquivalent, "\u{1b}")
    XCTAssertEqual(read.keyEquivalentModifierMask, .control)
    XCTAssertEqual(stop.keyEquivalent, "\u{1b}")
    XCTAssertEqual(stop.keyEquivalentModifierMask, .option)
    XCTAssertEqual(menu.item(withTitle: "Settings…")?.keyEquivalent, ",")
    XCTAssertEqual(menu.item(withTitle: "Quit Chytanka")?.keyEquivalent, "q")
    XCTAssertEqual(menu.items.filter { $0.submenu != nil }.map(\.title), ["Voices"])

    let pause = try XCTUnwrap(menu.item(withTitle: "Pause"))
    XCTAssertEqual(pause.keyEquivalent, "\u{1b}")
    XCTAssertEqual(pause.keyEquivalentModifierMask, [])
    XCTAssertTrue(stop.isAlternate)
    XCTAssertEqual(menu.index(of: stop), menu.index(of: pause) + 1)

    XCTAssertEqual(visible(), rows)
    XCTAssertFalse(stop.isEnabled || pause.isEnabled)
    XCTAssertTrue(read.isEnabled)
    speaker.speak("Тест.", voiceIdentifier: nil, speed: .normal)
    XCTAssertEqual(visible(), rows)
    XCTAssertTrue(stop.isEnabled && pause.isEnabled)
    speaker.pause()
    rows[5] = "Resume"
    XCTAssertEqual(visible(), rows)
    XCTAssertTrue(stop.isEnabled && pause.isEnabled)
    // Read Selection keeps the toggle of Control-Escape.
    menu.performActionForItem(at: menu.index(of: read))
    XCTAssertFalse(speaker.isSpeaking || stop.isEnabled || pause.isEnabled)
    rows[5] = "Pause"
    XCTAssertEqual(visible(), rows)
  }

  @MainActor
  func testEscapeMatchesOnlyThePlainKey() throws {
    XCTAssertTrue(EscapeMonitor.matches(try key("\u{1b}", code: 53, [])))
    XCTAssertTrue(EscapeMonitor.matches(try key("\u{1b}", code: 53, .capsLock)))
    for flags in [NSEvent.ModifierFlags.control, .option, .command, .shift, [.control, .shift]] {
      XCTAssertFalse(EscapeMonitor.matches(try key("\u{1b}", code: 53, flags)))
    }
    XCTAssertFalse(EscapeMonitor.matches(try key("a", code: 0, [])))
    // Nothing is watched until the app runs with a status item.
    let speaker = Speaker(enqueue: { _, _ in })
    let monitor = EscapeMonitor {}
    XCTAssertFalse(monitor.isActive)
    monitor.isActive = true
    XCTAssertTrue(monitor.isActive)
    monitor.isActive = false
    XCTAssertFalse(monitor.isActive)
    speaker.stop()
  }

  @MainActor
  func testFnControlFiresOnceAndOnlyAlone() throws {
    var fired = 0
    let chord = ReadingChord { fired += 1 }
    func flags(_ steps: NSEvent.ModifierFlags...) throws {
      for flags in steps {
        chord.handle(try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0,
          windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 59)))
      }
    }
    let both: NSEvent.ModifierFlags = [.function, .control]
    try flags(.function, both)
    XCTAssertEqual(fired, 0, "waits for the release")
    try flags(.control)
    XCTAssertEqual(fired, 1)
    try flags([])
    XCTAssertEqual(fired, 1)
    try flags(.control, both, [])
    XCTAssertEqual(fired, 2)
    try flags([.control, .capsLock], both.union(.capsLock), .capsLock)
    XCTAssertEqual(fired, 3)
    // One key alone, a third modifier before, during or after.
    try flags(.function, [], .control, [])
    try flags(.shift, [.shift, .function], both.union(.shift), both, .control, [])
    try flags(.function, both, both.union(.option), both, [])
    XCTAssertEqual(fired, 3)
    // Fn-Control-F is another shortcut, also when the letter comes before the second modifier.
    try flags(.function, both)
    chord.handle(try key("f", code: 3, both))
    try flags(.control, [])
    try flags(.control)
    chord.handle(try key("f", code: 3, .control))
    try flags(both, .control, [])
    XCTAssertEqual(fired, 3)
    // Typing without modifiers does not spoil the next chord.
    chord.handle(try key("f", code: 3, []))
    try flags(.function, both, .function, both, .function, [])
    XCTAssertEqual(fired, 4)
  }

  @MainActor
  func testMainScreenControlsAndPersistence() async throws {
    _ = NSApplication.shared
    let defaults = try makeDefaults()
    defaults.set(130, forKey: "chytanka.speed")
    let translation = TranslationPreference(in: defaults)
    translation.isEnabled = true
    let delegate = AppDelegate(settingsDefaults: defaults)
    let window = delegate.settingsWindow
    XCTAssertEqual(window.title, "Chytanka Settings")
    XCTAssertTrue(window.canBecomeKey && !window.isReleasedWhenClosed)
    XCTAssertEqual(window.selectedSpeed, .fast)
    XCTAssertEqual(window.speedValue.stringValue, "125%")
    XCTAssertEqual(window.speed.numberOfTickMarks, 3)
    XCTAssertTrue(window.speed.allowsTickMarkValuesOnly)
    XCTAssertEqual(window.translation.state, .on)
    for (page, controls) in [(.general, [window.enabled, window.translation, window.login]), (.voices, [window.voice, window.speed])]
      as [(SettingsWindow.Page, [NSControl])] {
      window.show(page)
      XCTAssertTrue(controls.allSatisfy { $0.window === window })
    }
    for (index, speed) in ReadingSpeed.allCases.enumerated() {
      window.speed.integerValue = index
      XCTAssertTrue(window.speed.sendAction(window.speed.action, to: window.speed.target))
      XCTAssertEqual(ReadingSpeed.current(in: defaults), speed)
      XCTAssertEqual(window.speedValue.stringValue, "\(speed.rawValue)%")
    }
    window.translation.performClick(nil)
    XCTAssertFalse(translation.isEnabled)
    let reopened = AppDelegate(settingsDefaults: defaults).settingsWindow
    XCTAssertEqual(reopened.translation.state, .off)
    XCTAssertEqual(reopened.selectedSpeed, .fast)
  }

  @MainActor
  func testSwitchedOffAppReadsNothingAndTurnsGray() async throws {
    _ = NSApplication.shared
    let defaults = try makeDefaults()
    var queued: [String] = [], notes: [String] = []
    let speaker = Speaker(enqueue: { queued.append($1.speechString) })
    var asked = 0
    let delegate = AppDelegate(speaker: speaker, settingsDefaults: defaults, canReadSelection: { true },
                               selectedText: { asked += 1; return "Вручну." }, note: { notes.append($0) })
    let button = NSButton()
    delegate.bindReadingButton(button)
    try XCTSkipIf(Speaker.ukrainianVoices().isEmpty, "Requires a Ukrainian system voice")
    delegate.summaries.isEnabled = true
    delegate.summaries[.claude] = true
    let menu = delegate.statusMenu, window = delegate.settingsWindow
    let enabled = try XCTUnwrap(menu.item(withTitle: "Enabled"))
    func visible() -> [String] {
      menu.items.filter { !$0.isHidden && !$0.isAlternate }.map { $0.isSeparatorItem ? "-" : $0.title }
    }
    let all = visible()
    XCTAssertTrue(enabled.state == .on && window.enabled.state == .on)
    XCTAssertEqual(delegate.iconView.alphaValue, 1)

    // Off ends the summary being read and drops the waiting one.
    delegate.readSummary(.claude, "Перший.")
    delegate.readSummary(.claude, "Другий.")
    XCTAssertEqual(queued, ["Перший."])
    menu.performActionForItem(at: menu.index(of: enabled))
    XCTAssertFalse(speaker.isSpeaking || delegate.summaries.appIsEnabled || delegate.summaries.isReading(.claude))
    XCTAssertEqual(notes, ["summary 1 claude start", "summary 2 claude end off", "summary 1 claude end off"])
    XCTAssertEqual(visible(), ["About Chytanka", "-", "Enabled", "-", "Settings…", "Check for Updates…", "-", "Quit Chytanka"])
    XCTAssertTrue(enabled.state == .off && window.enabled.state == .off)
    XCTAssertEqual(delegate.iconView.alphaValue, 0.43, accuracy: 0.001)
    XCTAssertEqual(button.accessibilityLabel(), "Chytanka is off")

    // Neither a summary nor the selection is read, and no other switch has moved.
    delegate.readSummary(.claude, "Третій.")
    let read = try XCTUnwrap(menu.item(withTitle: "Read Selection"))
    _ = NSApp.sendAction(try XCTUnwrap(read.action), to: read.target, from: read)
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(asked, 0)
    XCTAssertEqual(queued, ["Перший."])
    XCTAssertTrue(delegate.summaries.isEnabled && delegate.summaries[.claude])
    XCTAssertFalse(AppDelegate(settingsDefaults: defaults).summaries.appIsEnabled, "kept after a restart")

    window.enabled.performClick(nil)
    XCTAssertEqual(visible(), all)
    XCTAssertEqual(delegate.iconView.alphaValue, 1)
    delegate.readSummary(.claude, "Четвертий.")
    let limit = ContinuousClock.now + .seconds(3)
    while !speaker.isSpeaking && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
    XCTAssertEqual(queued, ["Перший.", "Четвертий."])
    speaker.stop()
  }

  @MainActor
  func testAgentSummariesSwitchKeepsEverythingElse() async throws {
    _ = NSApplication.shared
    let defaults = try makeDefaults()
    var queued: [String] = []
    let speaker = Speaker(audio: { _, _, _ in XCTFail("Cloud request"); throw CancellationError() },
                          enqueue: { queued.append($1.speechString) })
    let delegate = AppDelegate(speaker: speaker, settingsDefaults: defaults,
                               canReadSelection: { true }, selectedText: { "Вручну." })
    delegate.bindReadingButton(nil)
    try XCTSkipIf(Speaker.ukrainianVoices().isEmpty, "Requires a Ukrainian system voice")
    let voices = VoicePreference(in: defaults)
    voices.select(OpenAIVoice.sage.identifier, for: .codex) { _ in true }
    delegate.summaries.isEnabled = true
    delegate.summaries[.claude] = true
    let window = delegate.settingsWindow
    let claude = try XCTUnwrap(window.agents[.claude])
    func saved() -> [String] {
      SummaryAgent.allCases.map { "\(delegate.summaries[$0]) \(voices.overrideIdentifier(for: $0) ?? "-")" }
    }
    let before = saved()
    func flip() {
      window.summaries.state = window.summaries.state == .on ? .off : .on
      _ = window.summaries.sendAction(window.summaries.action, to: window.summaries.target)
    }
    func enabled() -> [Bool] { [window.sessionVoices, claude.manage, claude.voice].map(\.isEnabled) }
    XCTAssertEqual(enabled(), [true, true, true])

    // A summary is being read and another arrives: it waits, and Off drops it for good.
    delegate.readSummary(.claude, "Перший.")
    delegate.readSummary(.claude, "Другий.")
    XCTAssertEqual(queued, ["Перший."])
    flip()
    XCTAssertFalse(speaker.isSpeaking || claude.read.isEnabled)
    XCTAssertEqual(enabled(), [false, false, false])
    delegate.readSummary(.claude, "Третій.")
    XCTAssertFalse(speaker.isSpeaking)
    XCTAssertEqual(saved(), before)

    // Reading a selection starts while the switch is off and survives both changes.
    let menu = delegate.statusMenu
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "Read Selection"))
    let limit = ContinuousClock.now + .seconds(3)
    while !speaker.isSpeaking && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
    XCTAssertEqual(queued, ["Перший.", "Вручну."])
    flip()
    delegate.readSummary(.claude, "Четвертий.")
    flip()
    XCTAssertTrue(speaker.isSpeaking)
    flip()
    speaker.stop()
    XCTAssertEqual(queued, ["Перший.", "Вручну."])
    XCTAssertEqual(enabled(), [true, true, true])
    XCTAssertEqual(saved(), before)

    // The switch is on the tab of the agents, translation among the general settings.
    XCTAssertTrue(window.translation.window === window && window.summaries.window == nil)
    let tab = try XCTUnwrap(window.toolbar?.items.first { $0.label == "Agents" })
    _ = NSApp.sendAction(try XCTUnwrap(tab.action), to: tab.target, from: tab)
    XCTAssertEqual(window.page, .agents)
    XCTAssertTrue(window.summaries.window === window && claude.voice.window === window)
    XCTAssertFalse(window.summariesUnavailable.isHidden, "no socket in this test, and the tab says so")
    let height = window.frame.height
    window.show(summariesAvailable: true)
    XCTAssertTrue(window.summariesUnavailable.isHidden && window.frame.height < height)
    XCTAssertEqual(claude.read.state, .on)
    XCTAssertEqual(window.agents[.codex]?.voice.titleOfSelectedItem, "OpenAI · Sage (AI)")
    claude.read.isEnabled = true
    claude.read.performClick(nil)
    XCTAssertFalse(delegate.summaries[.claude])
    XCTAssertTrue(delegate.summaries.isEnabled)
    // The reviews are off at first. Switching them off stops only their own status.
    XCTAssertTrue(window.reviews.window === window && window.reviews.state == .off)
    func review(_ state: NSControl.StateValue) {
      window.reviews.state = state
      _ = window.reviews.sendAction(window.reviews.action, to: window.reviews.target)
    }
    func wait(for text: String) async throws {
      let limit = ContinuousClock.now + .seconds(3)
      while queued.last != text, ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
      XCTAssertEqual(queued.last, text)
    }
    delegate.readSummary(.review, "Вимкнене рев’ю.")
    review(.on)
    delegate.summaries[.claude] = true
    delegate.readSummary(.review, "Початок рев’ю.")
    delegate.readSummary(.claude, "П’ятий.")
    try await wait(for: "Початок рев’ю.")
    XCTAssertFalse(queued.contains("Вимкнене рев’ю."))
    review(.off)
    XCTAssertFalse(delegate.summaries[.review])
    XCTAssertTrue(delegate.summaries[.claude])
    try await wait(for: "П’ятий.")
    speaker.stop()
    window.show(.general)
    XCTAssertNil(claude.voice.window)
  }
}
