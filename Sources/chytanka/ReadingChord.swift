import AppKit

/// Fn and Control pressed together and released with nothing else in between. Carbon hot keys
/// need an ordinary key, so this one watches the modifiers. Other apps still receive them.
@MainActor
final class ReadingChord {
  private static let chord: NSEvent.ModifierFlags = [.function, .control]
  private static let modifiers: NSEvent.ModifierFlags = [.function, .control, .option, .shift, .command]
  private static let events: NSEvent.EventTypeMask = [
    .flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown,
  ]

  private var monitors: [Any] = []
  private var held: NSEvent.ModifierFlags = []
  private var isArmed = false
  /// Another key, a click or a third modifier joined: this is some other shortcut until all are released.
  private var isSpoiled = false
  private let action: @MainActor () -> Void

  init(action: @escaping @MainActor () -> Void) { self.action = action }

  var isActive: Bool {
    get { !monitors.isEmpty }
    set {
      guard newValue != isActive else { return }
      if newValue { start() } else { stop() }
    }
  }

  func handle(_ event: NSEvent) {
    guard event.type == .flagsChanged else {
      isArmed = false
      isSpoiled = !held.isEmpty
      return
    }
    held = event.modifierFlags.intersection(Self.modifiers)
    if held == Self.chord {
      isArmed = !isSpoiled
      return
    }
    let fires = isArmed && held.isSubset(of: Self.chord)
    // The first release fires. The second one only ends the chord.
    if isArmed || !held.isSubset(of: Self.chord) { isSpoiled = true }
    isArmed = false
    if held.isEmpty { isSpoiled = false }
    if fires { action() }
  }

  private func start() {
    // Without the Accessibility grant this could ask for Input Monitoring, and nothing can be read anyway.
    guard SelectionReader.isTrusted(prompt: false) else { return }
    if let local = NSEvent.addLocalMonitorForEvents(matching: Self.events, handler: { [weak self] event in
      self?.handle(event)
      return event
    }) { monitors.append(local) }
    if let global = NSEvent.addGlobalMonitorForEvents(matching: Self.events, handler: { [weak self] event in
      self?.handle(event)
    }) { monitors.append(global) }
  }

  private func stop() {
    monitors.forEach(NSEvent.removeMonitor)
    monitors.removeAll()
    held = []
    isArmed = false
    isSpoiled = false
  }
}
