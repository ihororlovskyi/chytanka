import AppKit

/// Template images for the menu bar. The mark has the same place in all of them.
@MainActor
struct StatusIcons {
  enum State { case idle, reading, paused }

  static let size = NSSize(width: 22, height: 22)
  /// Play and Pause reach past the mark, so their images are 4 pt wider on both sides.
  static let signedSize = NSSize(width: 30, height: 22)
  let idle: NSImage
  let reading: NSImage
  let paused: NSImage
  /// The tryzub and the sign without the ring, which moves on its own while reading.
  let readingMark: NSImage
  let pausedMark: NSImage
  /// The closed ring and the part of it left open around the signs, in the 30 pt image.
  let ring: CGPath?
  let openRing: CGPath?

  init(resources: URL? = Bundle.main.resourceURL) {
    let sources = ["Idle", "Play", "Pause"].map { name in
      resources.flatMap { try? String(contentsOf: $0.appendingPathComponent("Status-\(name).svg"), encoding: .utf8) }
    }
    func image(_ svg: String?, _ size: NSSize) -> NSImage {
      let drawn = svg.flatMap { NSImage(data: Data($0.utf8)) }
      let image = drawn ?? NSImage(systemSymbolName: "text.bubble", accessibilityDescription: nil) ?? NSImage()
      image.size = drawn == nil ? Self.size : size
      image.isTemplate = true
      return image
    }
    func withoutRing(_ svg: String?) -> String? {
      svg?.replacingOccurrences(of: #"<path id="ring"[^>]*/>"#, with: "", options: .regularExpression)
    }
    idle = image(sources[0], Self.size)
    reading = image(sources[1], Self.signedSize)
    paused = image(sources[2], Self.signedSize)
    readingMark = image(withoutRing(sources[1]), Self.signedSize)
    pausedMark = image(withoutRing(sources[2]), Self.signedSize)
    ring = sources[0].flatMap(Self.ringPath)
    openRing = sources[1].flatMap(Self.ringPath)
  }

  /// The ring is drawn with straight segments only, clockwise. The result has y pointing up.
  private static func ringPath(_ svg: String) -> CGPath? {
    guard let start = svg.range(of: #"id="ring" d="M"#)?.upperBound,
          let data = svg[start...].split(separator: "\"", maxSplits: 1).first else { return nil }
    let points = data.split { "LZ".contains($0) }.compactMap { pair -> CGPoint? in
      let numbers = pair.split(separator: " ").compactMap { Double($0) }
      return numbers.count == 2 ? CGPoint(x: numbers[0] + 4, y: signedSize.height - numbers[1]) : nil
    }
    guard points.count > 2 else { return nil }
    let path = CGMutablePath()
    path.addLines(between: points)
    if data.hasSuffix("Z") { path.closeSubpath() }
    return path
  }
}

/// Draws the icon over the status button. The button clips its own image at its
/// edge, and a wider button would widen the system highlight.
final class StatusIconView: NSImageView {
  /// Dashes that travel along the ring while Chytanka reads.
  let ring = RingView()
  private var state = StatusIcons.State.idle
  private var icons: StatusIcons?

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func pin(to button: NSButton) {
    imageScaling = .scaleNone
    setAccessibilityElement(false)
    translatesAutoresizingMaskIntoConstraints = false
    button.addSubview(self)
    ring.translatesAutoresizingMaskIntoConstraints = false
    ring.isHidden = true
    addSubview(ring)
    NSLayoutConstraint.activate([
      centerXAnchor.constraint(equalTo: button.centerXAnchor),
      centerYAnchor.constraint(equalTo: button.centerYAnchor),
      ring.centerXAnchor.constraint(equalTo: centerXAnchor),
      ring.centerYAnchor.constraint(equalTo: centerYAnchor),
      ring.widthAnchor.constraint(equalToConstant: StatusIcons.signedSize.width),
      ring.heightAnchor.constraint(equalToConstant: StatusIcons.signedSize.height),
    ])
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(displayOptionsChanged),
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
  }

  @objc private func displayOptionsChanged() {
    if let icons { show(state, icons) }
  }

  func show(_ state: StatusIcons.State, _ icons: StatusIcons,
            reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
    self.state = state
    self.icons = icons
    let dashed = state != .idle && ring.use(icons)
    switch state {
    case .idle: image = icons.idle
    case .reading: image = dashed ? icons.readingMark : icons.reading
    case .paused: image = dashed ? icons.pausedMark : icons.paused
    }
    ring.isHidden = !dashed
    // With Reduce Motion the dashes stand still.
    if dashed { ring.isMoving = state == .reading && !reduceMotion } else { ring.reset() }
  }
}

/// The ring as twelve moving dashes. Core Animation advances them by elapsed time at the refresh
/// rate of the display, also while a menu is open, and the app draws no frames itself.
final class RingView: NSImageView {
  static let dashes = 12.0
  /// The part of each step that is drawn.
  static let dash = 0.48
  /// Time in which the pattern moves by one dash and gap.
  static let period: CFTimeInterval = 0.8
  private let line = CAShapeLayer()
  private let opening = CAShapeLayer()
  private var length = 0.0
  /// Distance the pattern has moved up to `started`, less than one dash and gap.
  private var travelled = 0.0
  private var started: CFTimeInterval?

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  /// False when the drawing has no ring to move.
  func use(_ icons: StatusIcons) -> Bool {
    if length > 0 { return true }
    guard let ring = icons.ring, let open = icons.openRing else { return false }
    // AppKit tints a solid template image like the rest of the icon. The dashes only cut it out.
    let solid = NSImage(size: StatusIcons.signedSize, flipped: false) { $0.fill(); return true }
    solid.isTemplate = true
    image = solid
    imageScaling = .scaleNone
    setAccessibilityElement(false)
    wantsLayer = true
    length = ring.length / Self.dashes
    let frame = CGRect(origin: .zero, size: StatusIcons.signedSize)
    for (layer, path, width) in [(line, ring, 1.0), (opening, open.trimmed(by: 0.5), 2)] {
      layer.frame = frame
      layer.path = path
      layer.lineWidth = width
      layer.fillColor = nil
      layer.strokeColor = .black
      layer.lineCap = .round
      layer.lineJoin = .round
    }
    line.lineDashPattern = [NSNumber(value: length * Self.dash), NSNumber(value: length * (1 - Self.dash))]
    // Twice as wide as the ring, so that only its round ends at the signs are cut here.
    line.mask = opening
    let mask = CALayer()
    mask.frame = frame
    mask.addSublayer(line)
    layer?.mask = mask
    return true
  }

  /// Repeating the same value changes nothing, so the movement never starts over.
  var isMoving: Bool {
    get { started != nil }
    set {
      guard newValue != isMoving else { return }
      let now = CACurrentMediaTime()
      if newValue { started = now } else { travelled = distance(at: now); started = nil }
      update()
    }
  }

  func reset() {
    travelled = 0
    started = nil
    update()
  }

  func distance(at time: CFTimeInterval) -> Double {
    let moved = started.map { max(0, time - $0) / Self.period * length } ?? 0
    return length > 0 ? (travelled + moved).truncatingRemainder(dividingBy: length) : 0
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    updateScale()
    update()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    updateScale()
  }

  private func updateScale() {
    let scale = window?.backingScaleFactor ?? 2
    for layer in [line, opening] { layer.contentsScale = scale }
  }

  private func update() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    line.lineDashPhase = -travelled
    guard let started else { line.removeAnimation(forKey: "flow"); return }
    let flow = CABasicAnimation(keyPath: "lineDashPhase")
    flow.fromValue = -travelled
    flow.toValue = -travelled - length
    flow.duration = Self.period
    flow.repeatCount = .infinity
    flow.beginTime = line.convertTime(started, from: nil)
    flow.isRemovedOnCompletion = false
    // The display limits this to its own rate.
    flow.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
    line.add(flow, forKey: "flow")
  }
}

private extension CGPath {
  var points: [CGPoint] {
    var points: [CGPoint] = []
    applyWithBlock { element in
      switch element.pointee.type {
      case .moveToPoint, .addLineToPoint: points.append(element.pointee.points[0])
      case .closeSubpath: if let first = points.first { points.append(first) }
      default: break
      }
    }
    return points
  }

  var length: Double {
    zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
  }

  /// The same line without `distance` at each end, for ends inside the first and last segment run.
  func trimmed(by distance: Double) -> CGPath {
    func cut(_ points: [CGPoint]) -> [CGPoint] {
      var rest = distance, points = points
      while points.count > 2 {
        let step = hypot(points[1].x - points[0].x, points[1].y - points[0].y)
        if step > rest {
          points[0].x += (points[1].x - points[0].x) * rest / step
          points[0].y += (points[1].y - points[0].y) * rest / step
          break
        }
        rest -= step
        points.removeFirst()
      }
      return points
    }
    let path = CGMutablePath()
    path.addLines(between: cut(cut(points).reversed()))
    return path
  }
}
