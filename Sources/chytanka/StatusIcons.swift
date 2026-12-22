import AppKit

@MainActor
struct StatusIcons {
  let idle: NSImage
  let reading: NSImage
  let paused: NSImage

  init(url: URL? = Bundle.main.url(forResource: "Tryzub", withExtension: "svg")) {
    let logo = url.flatMap { NSImage(contentsOf: $0) }
      ?? NSImage(systemSymbolName: "text.bubble", accessibilityDescription: nil)
    idle = Self.image(logo, badge: nil)
    reading = Self.image(logo, badge: .play)
    paused = Self.image(logo, badge: .pause)
  }

  private enum Badge { case play, pause }

  private static func image(_ logo: NSImage?, badge: Badge?) -> NSImage {
    // Equal padding keeps the original 15 pt logo centered. In unflipped
    // coordinates the right tine ends above y=6, leaving the corner clear.
    let image = NSImage(size: NSSize(width: 21, height: 21), flipped: false) { _ in
      logo?.draw(in: NSRect(x: 3, y: 3, width: 15, height: 15))
      NSColor.black.setFill()
      switch badge {
      case .play:
        // Inset the triangle by the join radius to keep the same 5 pt bounds.
        guard let context = NSGraphicsContext.current?.cgContext else { return false }
        let radius: CGFloat = 0.6
        context.setLineJoin(.round)
        context.setLineWidth(2 * radius)
        NSColor.black.setStroke()
        context.move(to: CGPoint(x: 16 + radius, y: radius))
        context.addLine(to: CGPoint(x: 21 - radius, y: 2.5))
        context.addLine(to: CGPoint(x: 16 + radius, y: 5 - radius))
        context.closePath()
        context.drawPath(using: .fillStroke)
      case .pause:
        for x in [16, 19] {
          let bar = NSRect(x: x, y: 0, width: 2, height: 5)
          NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
        }
      case nil:
        break
      }
      return true
    }
    image.isTemplate = true
    return image
  }
}
