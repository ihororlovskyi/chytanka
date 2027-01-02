import AppKit
import AVFoundation
import ChytankaCore
import XCTest
@testable import chytanka

/// The Voices tab and the random pool. Nothing sounds, and the key comes from a stand-in.
final class VoicesPaneTests: XCTestCase {
  private final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    private var voices: [CloudVoice] = []
    func add(_ voice: CloudVoice) { lock.lock(); voices.append(voice); lock.unlock() }
    var all: [CloudVoice] { lock.lock(); defer { lock.unlock() }; return voices }
  }

  @MainActor
  private final class Rig {
    let suite = UUID().uuidString
    let defaults: UserDefaults
    let requests = Requests()
    var spoken: [String?] = []
    var samples: [String?] = []
    var alerts = 0
    let speaker: Speaker, delegate: AppDelegate

    init(key: CloudKey.Read, gemini: CloudKey.Read = .missing) {
      _ = NSApplication.shared
      defaults = UserDefaults(suiteName: suite)!
      let requests = requests
      let cloud: @Sendable (String, CloudVoice, Bool) async throws -> Data = { _, voice, _ in
        requests.add(voice)
        throw OpenAIReader.Failure.unavailable
      }
      var spoke: (String?) -> Void = { _ in }, sampled: (String?) -> Void = { _ in }
      speaker = Speaker(audio: cloud, enqueue: { spoke($1.voice?.identifier) })
      delegate = AppDelegate(speaker: speaker, feedback: Speaker(audio: cloud, enqueue: { sampled($1.voice?.identifier) }),
                             settingsDefaults: defaults, summaryGap: {}, keys: CloudKey(read: { _ in key }), geminiKeys: CloudKey(missing: GeminiReader.Failure.noKey, denied: GeminiReader.Failure.keyDenied, read: { _ in gemini }), report: { _ in })
      spoke = { [weak self] in self?.spoken.append($0) }
      sampled = { [weak self] in self?.samples.append($0) }
      delegate.confirmCloudPool = { [weak self] _ in self?.alerts += 1; return false }
      delegate.bindReadingButton(nil)
      delegate.summaries.isEnabled = true
      delegate.summaries[.claude] = true
    }

    func close() {
      speaker.stop()
      delegate.feedback.stop()
      defaults.removePersistentDomain(forName: suite)
    }

    var pane: VoicesPane { delegate.settingsWindow.voicesPane }
    func key(_ provider: CloudProvider) throws -> SettingsWindow.KeyControls { try XCTUnwrap(delegate.settingsWindow.keys[provider]) }
    func row(_ voice: String) throws -> VoicesPane.Controls { try XCTUnwrap(pane.controls[voice]) }

    func wait(_ condition: () -> Bool) async throws {
      let limit = ContinuousClock.now + .seconds(3)
      while !condition(), ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
      XCTAssertTrue(condition())
    }
  }

  private let ash = OpenAIVoice.ash.identifier, sage = OpenAIVoice.sage.identifier

  @MainActor
  func testTabShowsEveryVoiceByProvider() async throws {
    let rig = Rig(key: .missing)
    defer { rig.close() }
    let window = rig.delegate.settingsWindow
    XCTAssertEqual(window.toolbar?.items.map(\.label), ["General", "Voices", "Agents", "API", "Log"])
    window.show(.voices)
    XCTAssertTrue(window.contentView === rig.pane)
    XCTAssertEqual(window.toolbar?.selectedItemIdentifier?.rawValue, "voices")
    XCTAssertEqual(rig.pane.groups.map(\.title).prefix(2), ["Apple", "OpenAI"])
    XCTAssertEqual(rig.pane.groups[2].title, "Gemini")
    XCTAssertEqual(rig.pane.groups[2].voices.map(\.name), GeminiVoice.allCases.map(\.name))
    XCTAssertEqual(rig.pane.groups[0].voices.map(\.identifier), Speaker.ukrainianVoices().map(\.identifier))
    XCTAssertEqual(rig.pane.groups[1].voices.map(\.name), ["Marin", "Cedar", "Coral", "Sage", "Ash"])
    let openAI = try rig.key(.openAI)
    try await rig.wait { rig.delegate.keys.access == .missing }
    XCTAssertFalse(try rig.row(ash).include.isEnabled || rig.row(ash).play.isEnabled)
    XCTAssertTrue(openAI.allow.isHidden && openAI.allowed.isHidden, "no key, nothing to allow")
    XCTAssertNil(openAI.field.window, "the keys are on the API tab")
    XCTAssertEqual(rig.pane.allButtons["OpenAI"]?.title, "OpenAI")
    XCTAssertEqual(rig.pane.allButtons["OpenAI"]?.isEnabled, false)
    window.show(.general)
    XCTAssertEqual(window.toolbar?.selectedItemIdentifier?.rawValue, "general")
  }

  @MainActor
  func testCloudVoiceJoinsOnlyWithConsentAndIsKept() async throws {
    let rig = Rig(key: .key("synthetic"))
    defer { rig.close() }
    rig.delegate.settingsWindow.show(.voices)
    try await rig.wait { rig.delegate.keys.isReady }
    let local = Speaker.ukrainianVoices().map(\.identifier)
    XCTAssertEqual(rig.delegate.pooledVoices, local)
    try rig.row(ash).include.performClick(nil)
    XCTAssertEqual(rig.alerts, 1)
    XCTAssertEqual(rig.delegate.pooledVoices, local)
    XCTAssertEqual(try rig.row(ash).include.state, .off, "a declined choice does not stay visible")

    rig.delegate.confirmCloudPool = { _ in rig.alerts += 1; return true }
    try rig.row(ash).include.performClick(nil)
    try rig.row(sage).include.performClick(nil)
    XCTAssertEqual(rig.alerts, 2, "asked once for the provider")
    XCTAssertEqual(rig.delegate.pooledVoices, local + [sage, ash])
    let reopened = AppDelegate(settingsDefaults: rig.defaults, keys: CloudKey(read: { _ in .missing }))
    XCTAssertEqual(reopened.pooledVoices, local + [sage, ash])
    XCTAssertEqual(reopened.readyVoices, local, "no key, no random pick")
    // Out of the pool a voice can still be chosen by hand.
    for voice in local { try rig.row(voice).include.performClick(nil) }
    XCTAssertEqual(rig.delegate.pooledVoices, [sage, ash])
    XCTAssertTrue(try local.allSatisfy { try rig.row($0).star.isEnabled })
    rig.delegate.dropFromPool(.openAI)
    XCTAssertEqual(rig.delegate.pooledVoices, [])
    XCTAssertEqual(rig.requests.all, [], "choosing sends nothing")
  }

  @MainActor
  func testTheStarChoosesTheDefaultVoiceApartFromThePoolAndTheSample() async throws {
    let rig = Rig(key: .key("synthetic"))
    defer { rig.close() }
    let voices = Speaker.ukrainianVoices().map(\.identifier)
    try XCTSkipIf(voices.count < 2, "Requires two Ukrainian system voices")
    rig.delegate.settingsWindow.show(.voices)
    func starred() -> [String] { rig.pane.controls.filter { $0.value.star.state == .on }.map(\.key) }
    XCTAssertEqual(starred(), [voices[0]], "one star from the start")
    let pool = rig.delegate.pooledVoices
    XCTAssertNil(VoicePreference(in: rig.defaults).identifier)
    try rig.row(voices[0]).star.performClick(nil)
    XCTAssertEqual(VoicePreference(in: rig.defaults).identifier, voices[0], "a click keeps this voice also after a better one is installed")
    try rig.row(voices[1]).star.performClick(nil)
    XCTAssertEqual(starred(), [voices[1]])
    XCTAssertEqual(VoicePreference(in: rig.defaults).identifier, voices[1])
    try rig.row(voices[1]).star.performClick(nil)
    XCTAssertEqual(starred(), [voices[1]], "a second click does not take the star away")
    XCTAssertEqual(rig.delegate.pooledVoices, pool, "the star does not touch the pool")
    XCTAssertEqual(rig.samples, [], "the star plays nothing")
    try rig.row(voices[1]).include.performClick(nil)
    XCTAssertEqual(rig.delegate.pooledVoices, pool.filter { $0 != voices[1] })
    XCTAssertEqual(starred(), [voices[1]], "a voice out of the pool stays the default one")
    try rig.row(voices[0]).play.performClick(nil)
    XCTAssertEqual(rig.samples, [voices[0]])
    XCTAssertEqual(starred(), [voices[1]], "a sample does not choose")
    XCTAssertEqual(rig.requests.all, [])
  }

  @MainActor
  func testADeclinedCloudStarGoesBack() async throws {
    let rig = Rig(key: .key("synthetic"))
    defer { rig.close() }
    let before = try XCTUnwrap(rig.delegate.defaultVoice)
    func click(_ answer: NSApplication.ModalResponse) throws {
      let timer = Timer(timeInterval: 0.1, repeats: false) { _ in MainActor.assumeIsolated { NSApp.stopModal(withCode: answer) } }
      RunLoop.main.add(timer, forMode: .modalPanel)
      try rig.row(ash).star.performClick(nil)
    }
    try click(.alertFirstButtonReturn)
    XCTAssertEqual(rig.delegate.defaultVoice, before)
    XCTAssertEqual(try rig.row(ash).star.state, .off)
    XCTAssertEqual(try rig.row(before).star.state, .on)
    try click(.alertSecondButtonReturn)
    XCTAssertEqual(rig.delegate.defaultVoice, ash)
    XCTAssertEqual(try rig.row(ash).star.state, .on)
    XCTAssertFalse(rig.delegate.pooledVoices.contains(ash))
    // Without an answer ready a second question would hang here.
    try rig.row(ash).star.performClick(nil)
    XCTAssertEqual(rig.delegate.defaultVoice, ash)
    XCTAssertEqual(rig.requests.all, [], "choosing sends nothing")
  }

  @MainActor
  func testEverythingScrollsInOneViewThatFitsASmallScreen() async throws {
    let rig = Rig(key: .key("synthetic"), gemini: .key("synthetic"))
    defer { rig.close() }
    VoicePreference(in: rig.defaults).select(GeminiVoice.fola.identifier, for: nil) { _ in true }
    let window = rig.delegate.settingsWindow
    window.show(.voices)
    try await rig.wait { rig.delegate.geminiKeys.isReady }
    let scroll = rig.pane.scroll
    func isShown(_ view: NSView) -> Bool { scroll.contentView.bounds.contains(view.convert(view.bounds, to: scroll.documentView).insetBy(dx: 1, dy: 1)) }
    window.layoutIfNeeded()
    // 1024 × 768 without the menu bar and a Dock of 70 points.
    XCTAssertLessThanOrEqual(window.frame.height, 768 - 25 - 70)
    XCTAssertTrue(isShown(window.speed), "the tab opens at the top")
    let last = try XCTUnwrap(rig.pane.groups.last(where: { !$0.voices.isEmpty })?.voices.last?.identifier)
    // The category of the default voice is open, so its star can be seen.
    XCTAssertFalse(try rig.row(GeminiVoice.fola.identifier).star.isHiddenOrHasHiddenAncestor)
    try XCTUnwrap(rig.pane.foldButtons[try XCTUnwrap(GeminiVoice.categories.last).name]).performClick(nil)
    window.layoutIfNeeded()
    let play = try rig.row(last).play
    play.scrollToVisible(play.bounds)
    XCTAssertTrue(isShown(play), "the last voice is within reach")
    XCTAssertFalse(isShown(window.speed), "the speed scrolls away with the rest")
  }

  @MainActor
  func testLongNamesStayInTheirHalfOfTheRow() async throws {
    let rig = Rig(key: .key("synthetic"))
    defer { rig.close() }
    rig.delegate.settingsWindow.show(.voices)
    let name = String(repeating: "Дуже довга назва голосу ", count: 6)
    rig.pane.show([VoiceGroup(title: "Apple", voices: ["1", "2", "3"].map { VoiceRow(identifier: $0, name: name) })], hint: "")
    rig.delegate.settingsWindow.layoutIfNeeded()
    XCTAssertEqual(rig.pane.scroll.documentView?.frame.width, 480)
    func frame(_ view: NSView) -> NSRect { view.convert(view.bounds, to: rig.pane) }
    let first = try rig.row("1"), second = try rig.row("2"), third = try rig.row("3")
    XCTAssertEqual(frame(first.play).midY, frame(second.play).midY, accuracy: 1, "two voices in a row")
    XCTAssertNotEqual(frame(first.play).midY, frame(third.play).midY)
    XCTAssertEqual(frame(first.play).minX, frame(third.play).minX, accuracy: 1)
    for row in [first, second, third] {
      XCTAssertLessThanOrEqual(frame(row.include).maxX, frame(row.star).minX)
      XCTAssertLessThanOrEqual(frame(row.star).maxX, frame(row.play).minX)
      XCTAssertEqual(row.include.toolTip?.hasPrefix(name), true)
    }
    XCTAssertLessThan(frame(first.play).maxX, frame(second.include).minX)
  }

  @MainActor
  func testOnlyTheUserAsksMacOSForTheKey() async throws {
    let rig = Rig(key: .denied)
    defer { rig.close() }
    let window = rig.delegate.settingsWindow, openAI = try rig.key(.openAI)
    // The API tab reads the keys by itself, also when Voices was never open.
    window.show(.api)
    XCTAssertFalse(window.removeKey.isEnabled, "nothing is known before the key is read")
    try await rig.wait { !openAI.allow.isHidden }
    XCTAssertEqual(openAI.field.placeholderString, "••••••••••••", "the key is there")
    XCTAssertEqual(window.removeKey.itemArray.dropFirst().filter { !$0.isHidden }.map(\.title), ["OpenAI"])
    XCTAssertTrue(window.removeKey.isEnabled)
    XCTAssertTrue(openAI.allowed.isHidden)
    XCTAssertTrue(try rig.key(.gemini).allow.isHidden, "each provider has its own state")
    rig.delegate.keys.replace(with: "synthetic")
    XCTAssertTrue(openAI.allow.isHidden, "nothing more to allow")
    XCTAssertFalse(openAI.allowed.isHidden)
  }

  @MainActor
  func testAPITabHoldsTheKeysAndTheConnections() throws {
    let rig = Rig(key: .missing)
    defer { rig.close() }
    let window = rig.delegate.settingsWindow
    let manage = try SummaryAgent.connected.map { try XCTUnwrap(window.agents[$0]).manage }
    let fields = try CloudProvider.allCases.map { try rig.key($0).field }
    for page in SettingsWindow.Page.allCases {
      window.show(page)
      XCTAssertTrue((manage + fields).allSatisfy { ($0.window != nil) == (page == .api) }, page.rawValue)
    }
    window.show(.api)
    XCTAssertTrue(manage.allSatisfy(\.isEnabled))
    let note = window.connectionsNote.stringValue
    rig.delegate.summaries.isEnabled = false
    rig.delegate.refreshSettings(window)
    XCTAssertFalse(manage.contains(where: \.isEnabled))
    XCTAssertNotEqual(window.connectionsNote.stringValue, note, "the tab says why")
    let line = window.frame.height
    // The Ukrainian text needs two lines.
    window.connectionsNote.stringValue = "Щоб змінити підключення, увімкніть висновки агентів на вкладці «Агенти»."
    window.show(.api)
    XCTAssertGreaterThan(window.frame.height, line)
  }

  @MainActor
  func testKeysAreTypedSavedAndRemovedOnTheTab() async throws {
    let rig = Rig(key: .missing)
    defer { rig.close() }
    var stored: [String] = [], refused: CloudProvider?
    rig.delegate.storeKey = { key, provider in
      if provider == refused { throw GeminiReader.Failure.keychain }
      stored.append(provider.name + "=" + key)
    }
    let window = rig.delegate.settingsWindow, openAI = try rig.key(.openAI), gemini = try rig.key(.gemini)
    window.show(.api)
    try await rig.wait { rig.delegate.keys.access == .missing && rig.delegate.geminiKeys.access == .missing }
    func type(_ text: String, _ field: NSTextField) {
      field.stringValue = text
      window.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }
    XCTAssertFalse(window.saveKeys.isEnabled || window.cancelKeys.isEnabled || window.removeKey.isEnabled)
    type("  ", openAI.field)
    XCTAssertFalse(window.saveKeys.isEnabled)
    XCTAssertTrue(window.cancelKeys.isEnabled, "spaces can be dropped too")
    type("synthetic", openAI.field)
    window.cancelKeys.performClick(nil)
    XCTAssertEqual(openAI.field.stringValue, "")
    type("synthetic", openAI.field)
    window.show(.general)
    window.show(.api)
    XCTAssertEqual(openAI.field.stringValue, "", "another tab drops what was typed")
    XCTAssertEqual(stored, [])

    // Keychain refuses one of two: that one stays in its field and the note says so.
    refused = .gemini
    type(" synthetic ", openAI.field)
    type("other", gemini.field)
    let note = window.keysNote.stringValue
    window.saveKeys.performClick(nil)
    XCTAssertEqual(stored, ["OpenAI=synthetic"])
    XCTAssertEqual([openAI.field.stringValue, gemini.field.stringValue], ["", "other"])
    XCTAssertEqual(window.keysNote.stringValue, GeminiReader.Failure.keychain.localizedDescription)
    XCTAssertTrue(rig.delegate.keys.isReady && !rig.delegate.geminiKeys.isReady && window.saveKeys.isEnabled)
    XCTAssertEqual(openAI.field.placeholderString, "••••••••••••")
    refused = nil
    window.saveKeys.performClick(nil)
    XCTAssertEqual(stored.last, "Gemini=other")
    XCTAssertEqual(window.keysNote.stringValue, note)
    XCTAssertFalse(window.saveKeys.isEnabled || gemini.allowed.isHidden)

    window.removeKey.selectItem(withTitle: "Gemini")
    window.removeKey.sendAction(window.removeKey.action, to: window.removeKey.target)
    XCTAssertEqual(stored.last, "Gemini=")
    XCTAssertEqual([rig.delegate.keys.access, rig.delegate.geminiKeys.access], [.ready, .missing], "only the chosen one")
    XCTAssertEqual(rig.requests.all, [], "no key is tried")
  }

  @MainActor
  func testCommandVPastesIntoAField() throws {
    let field = NSSecureTextField(), menu = AppDelegate.editMenu()
    let paste = try XCTUnwrap(menu.items.first?.submenu?.items.first { $0.keyEquivalent == "v" })
    XCTAssertEqual(paste.keyEquivalentModifierMask, .command)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 40), styleMask: .titled, backing: .buffered, defer: true)
    window.contentView?.addSubview(field)
    window.makeFirstResponder(field)
    XCTAssertEqual(window.fieldEditor(false, for: field)?.responds(to: paste.action), true)
  }

  @MainActor
  func testTheTitleOfAGroupChecksAllOfItsVoices() async throws {
    let rig = Rig(key: .key("synthetic"))
    defer { rig.close() }
    rig.delegate.settingsWindow.show(.voices)
    try await rig.wait { rig.delegate.keys.isReady }
    let local = Speaker.ukrainianVoices().map(\.identifier), openAI = try XCTUnwrap(rig.pane.allButtons["OpenAI"])
    openAI.performClick(nil)
    XCTAssertEqual(rig.alerts, 1)
    XCTAssertEqual(openAI.state, .off, "a declined choice does not stay visible")
    XCTAssertEqual(rig.delegate.pooledVoices, local)
    rig.delegate.confirmCloudPool = { _ in rig.alerts += 1; return true }
    openAI.performClick(nil)
    XCTAssertEqual(rig.alerts, 2, "asked once for the whole group")
    XCTAssertEqual(openAI.state, .on)
    XCTAssertEqual(rig.delegate.pooledVoices.count, local.count + OpenAIVoice.allCases.count)
    try rig.row(ash).include.performClick(nil)
    XCTAssertEqual(openAI.state, .mixed)
    if !local.isEmpty {
      let apple = try XCTUnwrap(rig.pane.allButtons["Apple"])
      XCTAssertEqual(apple.state, .on)
      apple.performClick(nil)
      XCTAssertEqual(apple.state, .off)
      XCTAssertFalse(rig.delegate.pooledVoices.contains { local.contains($0) })
    }
    XCTAssertEqual(rig.requests.all, [], "choosing sends nothing")
  }

  @MainActor
  func testGeminiVoicesAreFoldedByCategory() async throws {
    let rig = Rig(key: .missing, gemini: .key("synthetic"))
    defer { rig.close() }
    rig.delegate.confirmCloudPool = { _ in rig.alerts += 1; return true }
    rig.delegate.settingsWindow.show(.voices)
    try await rig.wait { rig.delegate.geminiKeys.isReady && !rig.pane.foldButtons.isEmpty }
    XCTAssertEqual(Set(rig.pane.foldButtons.keys), Set(GeminiVoice.categories.map(\.name)))
    let bodi = GeminiVoice.voice("Bodi").identifier
    XCTAssertTrue(try rig.row(bodi).include.isHiddenOrHasHiddenAncestor)
    try XCTUnwrap(rig.pane.foldButtons["Tutor"]).performClick(nil)
    XCTAssertFalse(try rig.row(bodi).include.isHiddenOrHasHiddenAncestor)
    XCTAssertTrue(try rig.row(GeminiVoice.fola.identifier).include.isHiddenOrHasHiddenAncestor, "only the opened one")

    let tutor = try XCTUnwrap(rig.pane.allButtons["Tutor"]), gemini = try XCTUnwrap(rig.pane.allButtons["Gemini"])
    let before = rig.delegate.pooledVoices.count
    tutor.performClick(nil)
    try XCTUnwrap(rig.pane.allButtons["Podcast"]).performClick(nil)
    XCTAssertEqual(rig.alerts, 1, "asked once for the provider")
    XCTAssertEqual(rig.delegate.pooledVoices.count, before + 7 + 6)
    XCTAssertEqual([tutor.state, gemini.state], [.on, .mixed])
    try rig.row(bodi).include.performClick(nil)
    XCTAssertEqual(tutor.state, .mixed)
    // Without the key the note changes, so the list is built again.
    rig.delegate.geminiKeys.replace(with: nil)
    XCTAssertEqual(rig.pane.groups[2].note, "To use these voices, add a Gemini key in API.")
    XCTAssertFalse(tutor === rig.pane.allButtons["Tutor"])
    XCTAssertFalse(try rig.row(bodi).include.isHiddenOrHasHiddenAncestor, "an open category stays open")
    XCTAssertEqual(rig.requests.all, [], "choosing sends nothing")
  }

  @MainActor
  func testSessionsUseThePoolAndAnEmptyPoolTheVoiceOfTheAgent() async throws {
    let rig = Rig(key: .key("synthetic"))
    defer { rig.close() }
    let local = Speaker.ukrainianVoices().map(\.identifier)
    try XCTSkipIf(local.isEmpty, "Requires a Ukrainian system voice")
    _ = try await rig.delegate.keys.value(interactive: false)
    rig.delegate.confirmCloudPool = { _ in true }
    let window = rig.delegate.settingsWindow
    window.sessionVoices.performClick(nil)
    for voice in local { rig.delegate.setPooled([voice], included: false) }
    XCTAssertTrue(rig.pane.hint.stringValue.hasPrefix("No checked voice"))
    XCTAssertEqual(window.agents[.claude]?.voice.isEnabled, true)
    rig.delegate.readSummary(.claude, "Готово.", session: "1")
    XCTAssertEqual(rig.spoken, [local[0]])
    rig.speaker.stop()

    rig.delegate.setPooled([ash], included: true)
    XCTAssertEqual(window.agents[.claude]?.voice.isEnabled, false)
    try await rig.wait { !rig.speaker.isSpeaking }
    rig.delegate.readSummary(.claude, "Готово.", session: "1")
    // The cloud fails, and Lesya reads it as after any cloud failure.
    try await rig.wait { rig.spoken.count == 2 }
    XCTAssertEqual(rig.requests.all, [.openAI(.ash)])
    XCTAssertEqual(rig.spoken.last, local[0])
  }

  @MainActor
  func testSamplePlaysTheChosenVoiceAndNeverOverAReading() async throws {
    let rig = Rig(key: .key("synthetic"))
    defer { rig.close() }
    let voice = try XCTUnwrap(Speaker.ukrainianVoices().last?.identifier)
    try rig.row(voice).play.performClick(nil)
    XCTAssertEqual(rig.samples, [voice])
    XCTAssertEqual(rig.delegate.sampleVoice, voice)
    // A summary waits for the sample.
    rig.delegate.readSummary(.claude, "Готово.", session: "1")
    XCTAssertEqual(rig.spoken, [])
    try rig.row(voice).play.performClick(nil)
    XCTAssertNil(rig.delegate.sampleVoice)
    try await rig.wait { rig.spoken.count == 1 }
    try rig.row(voice).play.performClick(nil)
    XCTAssertEqual(rig.samples.count, 1, "nothing starts over a reading")
    XCTAssertTrue(rig.speaker.isSpeaking)
    rig.speaker.stop()
    try rig.row(ash).play.performClick(nil)
    try await rig.wait { rig.requests.all == [.openAI(.ash)] && rig.delegate.sampleVoice == nil }
    XCTAssertEqual(rig.samples.count, 1, "a failed cloud sample has no other voice")
  }

  @MainActor
  func testKeyIsReadWhenRandomVoicesAreTurnedOnLater() async throws {
    let rig = Rig(key: .key("synthetic"))
    defer { rig.close() }
    // Chosen in an earlier run, with the switch off.
    VoicePool(in: rig.defaults).set(ash, included: true, local: [])
    XCTAssertEqual(rig.delegate.readyVoices, [])
    XCTAssertEqual(rig.delegate.keys.access, .unknown)
    rig.delegate.settingsWindow.sessionVoices.performClick(nil)
    try await rig.wait { rig.delegate.readyVoices == [ash] }
  }

  @MainActor
  func testSampleIsOneRequestAndEndsWithTheWindow() async throws {
    XCTAssertEqual(SentenceSplitter.split(AppDelegate.sample).count, 1)
    let rig = Rig(key: .denied)
    defer { rig.close() }
    let voice = try XCTUnwrap(Speaker.ukrainianVoices().first?.identifier), window = rig.delegate.settingsWindow
    try rig.row(voice).play.performClick(nil)
    XCTAssertEqual(rig.delegate.sampleVoice, voice)
    rig.delegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
    XCTAssertNil(rig.delegate.sampleVoice)
    XCTAssertFalse(rig.delegate.feedback.isSpeaking)
    window.show(.voices)
    try await rig.wait { window.keys[.openAI]?.allow.isHidden == false }
  }

  @MainActor
  func testEachProviderHasItsOwnKeyAndConsent() async throws {
    let rig = Rig(key: .key("synthetic"), gemini: .missing)
    defer { rig.close() }
    var asked: [CloudProvider] = []
    rig.delegate.confirmCloudPool = { asked.append($0); return true }
    let fola = GeminiVoice.fola.identifier
    rig.delegate.settingsWindow.show(.voices)
    try await rig.wait { rig.delegate.keys.isReady && rig.delegate.geminiKeys.access == .missing }
    XCTAssertEqual(try rig.key(.gemini).field.placeholderString, "")
    XCTAssertFalse(try rig.key(.openAI).allowed.isHidden)
    XCTAssertTrue(try rig.row(ash).include.isEnabled)
    XCTAssertFalse(try rig.row(fola).include.isEnabled)
    try rig.row(ash).include.performClick(nil)
    XCTAssertEqual(asked, [.openAI])
    rig.delegate.geminiKeys.replace(with: "synthetic")
    try rig.row(fola).include.performClick(nil)
    XCTAssertEqual(asked, [.openAI, .gemini], "the consent to one says nothing about the other")
    XCTAssertTrue(rig.delegate.readyVoices.contains(fola) && rig.delegate.readyVoices.contains(ash))
    rig.delegate.geminiKeys.replace(with: nil)
    XCTAssertFalse(rig.delegate.readyVoices.contains(fola))
    XCTAssertTrue(rig.delegate.pooledVoices.contains(fola))
    rig.delegate.dropFromPool(.gemini)
    XCTAssertFalse(rig.delegate.pooledVoices.contains(fola))
    XCTAssertTrue(rig.delegate.readyVoices.contains(ash))
    XCTAssertEqual(rig.requests.all, [])
  }

  @MainActor
  func testAGeminiSummaryIsOneRequestAndFallsBackToLesyaOnly() async throws {
    let rig = Rig(key: .key("synthetic"), gemini: .key("synthetic"))
    defer { rig.close() }
    let local = Speaker.ukrainianVoices().map(\.identifier)
    try XCTSkipIf(local.isEmpty, "Requires a Ukrainian system voice")
    VoicePreference(in: rig.defaults).select(GeminiVoice.koda.identifier, for: .claude) { _ in true }
    rig.delegate.readSummary(.claude, "Читанка. Перевірки пройшли. Збірка готова до перегляду.", session: "1")
    try await rig.wait { rig.spoken.count == 1 }
    XCTAssertEqual(rig.requests.all, [.gemini(.koda)])
    XCTAssertEqual(rig.spoken, [local[0]])
  }

  @MainActor
  func testRemovingOneKeyStopsOnlyItsOwnSound() async throws {
    let rig = Rig(key: .key("synthetic"), gemini: .key("synthetic"))
    defer { rig.close() }
    // Requests that never end, so that both players stay busy.
    let hang: @Sendable (String, CloudVoice, Bool) async throws -> Data = { _, _, _ in
      try await Task.sleep(for: .seconds(60))
      return Data()
    }
    let speaker = Speaker(audio: hang), feedback = Speaker(audio: hang)
    let delegate = AppDelegate(speaker: speaker, feedback: feedback, settingsDefaults: rig.defaults,
                               keys: rig.delegate.keys, geminiKeys: rig.delegate.geminiKeys)
    delegate.toggleSample(ash)
    delegate.stopUsing(.gemini)
    XCTAssertEqual(delegate.sampleVoice, ash)
    delegate.stopUsing(.openAI)
    XCTAssertNil(delegate.sampleVoice)
    speaker.read(SentenceSplitter.stream("Готово."), voice: .cloud(.gemini(.fola)), speed: .normal) { _ in }
    delegate.stopUsing(.openAI)
    XCTAssertTrue(speaker.isSpeaking)
    delegate.stopUsing(.gemini)
    XCTAssertFalse(speaker.isSpeaking)
  }

  @MainActor
  func testRemovingAKeyKeepsALocalSelectionThatIsStillBeingCopied() async throws {
    let rig = Rig(key: .key("synthetic"))
    defer { rig.close() }
    try XCTSkipIf(Speaker.ukrainianVoices().isEmpty, "Requires a Ukrainian system voice")
    TranslationPreference(in: rig.defaults).isEnabled = true
    let (copied, copy) = AsyncStream<String>.makeStream()
    let delegate = AppDelegate(speaker: rig.speaker, feedback: rig.delegate.feedback, settingsDefaults: rig.defaults,
                               canReadSelection: { true }, selectedText: { for await text in copied { return text }; return nil },
                               keys: rig.delegate.keys, geminiKeys: rig.delegate.geminiKeys)
    delegate.bindReadingButton(nil)
    let read = try XCTUnwrap(delegate.statusMenu.item(withTitle: "Read Selection"))
    _ = NSApp.sendAction(try XCTUnwrap(read.action), to: read.target, from: read)
    delegate.stopUsing(.openAI)
    delegate.stopUsing(.gemini)
    copy.yield("Готово.")
    try await rig.wait { rig.spoken.count == 1 }
  }

  @MainActor
  func testAGeminiSelectionAsksForItsOwnKey() async throws {
    let rig = Rig(key: .key("synthetic"), gemini: .missing)
    defer { rig.close() }
    VoicePreference(in: rig.defaults).select(GeminiVoice.fola.identifier, for: nil) { _ in true }
    var reported: [Error] = []
    let delegate = AppDelegate(speaker: rig.speaker, settingsDefaults: rig.defaults, canReadSelection: { true },
                               selectedText: { "Готово." }, keys: rig.delegate.keys, geminiKeys: rig.delegate.geminiKeys,
                               report: { reported.append($0) })
    delegate.bindReadingButton(nil)
    let read = try XCTUnwrap(delegate.statusMenu.item(withTitle: "Read Selection"))
    _ = NSApp.sendAction(try XCTUnwrap(read.action), to: read.target, from: read)
    try await rig.wait { reported.count == 1 }
    XCTAssertEqual(reported.first as? GeminiReader.Failure, .noKey)
    XCTAssertEqual(rig.requests.all, [])
  }

  @MainActor
  func testEndedSessionFreesItsVoiceAfterItsLastSummary() async throws {
    let rig = Rig(key: .missing)
    defer { rig.close() }
    let session = SessionVoices(in: rig.defaults)
    func remembered() -> [String] { (rig.defaults.array(forKey: "chytanka.sessionVoices") as? [[String]] ?? []).map { $0[0] } }
    session.isEnabled = true
    try XCTSkipIf(rig.delegate.localVoices.isEmpty, "Requires a Ukrainian system voice")
    rig.delegate.readSummary(.claude, "Перше.", session: "1")
    rig.delegate.readSummary(.claude, "Друге.", session: "2")
    rig.delegate.endSession("1")
    rig.delegate.endSession("2")
    XCTAssertEqual(remembered(), [], "the first is playing and keeps its voice only in the player")
    rig.speaker.stop()
    try await rig.wait { rig.spoken.count == 2 }
    XCTAssertEqual(remembered(), [], "freed after the summary that waited")
  }
}
