import AppKit
import Carbon.HIToolbox

/// Watches a plain Escape only while something is being read. Other apps still receive the key.
@MainActor
final class EscapeMonitor {
  private var monitors: [Any] = []
  let action: @MainActor () -> Void

  init(action: @escaping @MainActor () -> Void) { self.action = action }

  static func matches(_ event: NSEvent) -> Bool {
    event.type == .keyDown && event.keyCode == UInt16(kVK_Escape) && !event.isARepeat
      && event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
  }

  var isActive: Bool {
    get { !monitors.isEmpty }
    set {
      guard newValue != isActive else { return }
      if newValue { start() } else { stop() }
    }
  }

  private func start() {
    // In our own windows Escape pauses and resumes too, so Command-W closes them during reading.
    // An alert keeps Escape for its Cancel button.
    if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
      guard Self.matches(event), NSApp.modalWindow == nil, let self else { return event }
      self.action()
      return nil
    }) { monitors.append(local) }
    // Without the Accessibility grant this call could ask for Input Monitoring.
    guard SelectionReader.isTrusted(prompt: false) else { return }
    if let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
      guard Self.matches(event) else { return }
      self?.action()
    }) { monitors.append(global) }
  }

  private func stop() {
    monitors.forEach(NSEvent.removeMonitor)
    monitors.removeAll()
  }
}
