import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Reads the selected text of the frontmost app: Accessibility first, then a synthetic Cmd-C
/// for apps that do not expose AXSelectedText (browsers, Electron). Both need Accessibility.
/// The text stays on the clipboard, and the selection is cleared where the app allows it.
@MainActor
enum SelectionReader {
  static func isTrusted(prompt: Bool) -> Bool {
    let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
  }

  static func selectedText() async -> String? {
    let element = focusedElement()
    if let element, let text = viaAccessibility(element) {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(text, forType: .string)
      log.notice("selection via accessibility, cleared: \(clearSelection(in: element), privacy: .public)")
      return text
    }
    guard let text = await viaCopy() else {
      log.notice("selection via copy: none")
      return nil
    }
    let cleared = element.map(clearSelection) ?? false
    log.notice("selection via copy: found, cleared: \(cleared, privacy: .public)")
    return text
  }

  private static func focusedElement() -> AXUIElement? {
    let system = AXUIElementCreateSystemWide()
    var focused: CFTypeRef?
    guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
          let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
    return (focused as! AXUIElement)
  }

  /// Leaves the cursor at the end of the selection. No key is sent: a terminal would pass it to its program.
  private static func clearSelection(in element: AXUIElement) -> Bool {
    var value: CFTypeRef?
    if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
       let value, CFGetTypeID(value) == AXValueGetTypeID() {
      var range = CFRange()
      guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return false }
      range = CFRange(location: range.location + range.length, length: 0)
      guard let end = AXValueCreate(.cfRange, &range) else { return false }
      if AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, end) == .success { return true }
    }
    // Web pages describe a selection with markers instead of numbers.
    let markers = "AXSelectedTextMarkerRange" as CFString
    guard AXUIElementCopyAttributeValue(element, markers, &value) == .success,
          let value, CFGetTypeID(value) == AXTextMarkerRangeGetTypeID() else { return false }
    let end = AXTextMarkerRangeCopyEndMarker(value as! AXTextMarkerRange)
    return AXUIElementSetAttributeValue(element, markers, AXTextMarkerRangeCreate(nil, end, end)) == .success
  }

  private static func viaAccessibility(_ element: AXUIElement) -> String? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value) == .success,
          let text = value as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return text
  }

  private static func viaCopy() async -> String? {
    let pasteboard = NSPasteboard.general
    let saved = pasteboard.pasteboardItems?.map { item in
      item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
    } ?? []
    let changeCount = pasteboard.changeCount

    postCommandC()
    for _ in 0..<20 where pasteboard.changeCount == changeCount {
      try? await Task.sleep(nanoseconds: 25_000_000)
    }
    guard pasteboard.changeCount != changeCount else { return nil }
    if let text = pasteboard.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return text
    }

    // Something without text was copied, so the clipboard gets its previous content back.
    pasteboard.clearContents()
    pasteboard.writeObjects(saved.map { entries in
      let item = NSPasteboardItem()
      for (type, data) in entries { item.setData(data, forType: type) }
      return item
    })
    return nil
  }

  private static func postCommandC() {
    let source = CGEventSource(stateID: .combinedSessionState)
    for keyDown in [true, false] {
      let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: keyDown)
      // Explicit flags drop the Option key the user still holds from the hot key.
      event?.flags = .maskCommand
      event?.post(tap: .cghidEventTap)
    }
  }
}
