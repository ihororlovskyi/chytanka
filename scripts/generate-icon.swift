#!/usr/bin/env -S swift -O
// Draws Resources/Chytanka.icns: the mark of Resources/AppIcon.svg engraved in a blue glass tile.
// The glass is computed from the tables below, so it needs no bitmap and is sharp at any size.
//
// generate-icon.swift [preview.png]   also writes the 1024 px icon to the given path
import AppKit

typealias Color = SIMD3<Double>

let canvas = 1024
let tile = 824
let margin = 100
let corner = 185.0
/// The approved sketch draws the tile 290 px wide. All distances below are in its pixels.
let sketch = 290.0
let half = sketch / 2
let unit = Double(tile) / sketch

// MARK: Glass

/// Exposure of the glass body: rows are the factors of 1, x, y, x², y², xy and y³, columns are
/// red, green and blue. x and y run from -1 to 1 across the tile, y points down.
let body: [[Double]] = [
  [0.4503, 0.735, 1.0568],
  [0.016, 0.0917, 0.2063],
  [0.0217, 0.1979, 0.4118],
  [0.088, -0.0428, -0.2156],
  [0.1376, 0.2131, 0.3152],
  [0.1732, 0.2411, 0.3186],
  [-0.1413, -0.2639, -0.4644],
]

/// Soft light spots: center x, y, width, height, rotation, then red, green, blue.
/// A negative color is a shade.
let spots: [[Double]] = [
  [-0.7612, -1.2038, 0.1957, 0.2034, 2.0801, -2.834, -1.26, -1.512],
  [0.79, 1.52, 0.0596, 0.035, -0.75, 0, 0, 0],
  [0.0339, 1.1795, 0.184, 0.1847, -5.5844, 0.731, 2.664, 5.175],
  [-0.6913, -0.9346, 0.1874, 0.1862, -5.8288, 1.416, 1.255, 1.272],
  [0.5869, 1.1175, 0.3834, 0.3892, 2.4302, 0.045, 0.692, 1.265],
  [0.7302, -1.0957, 0.0741, 0.0842, -14.1581, -2.432, -3.133, -1.859],
  [-1.153, -0.2817, 0.442, 0.4431, -4.8004, -0.004, 0.119, 0.367],
  [1.0053, -0.4449, 0.1622, 0.1742, 9.0275, 0.148, 0.133, 0.193],
  [-0.6236, -0.7398, 0.1823, 0.1774, 13.9569, -0.263, -0.23, -0.224],
  [0.4674, 0.568, 0.2647, 0.2825, 0.2587, -0.09, -0.222, -0.389],
  [-0.2016, -0.8348, 0.0811, 0.0605, -0.3492, 0.084, 0.076, 0.069],
  [0.6842, 0.563, 0.133, 0.143, -3.1535, -0.045, -0.138, -0.199],
  [-0.7827, 0.3151, 0.116, 0.1315, 1.1712, 0.056, 0.093, 0.143],
  [-0.7917, -0.1462, 0.1411, 0.145, -8.06, 0.035, 0.068, 0.071],
  [-0.0987, -0.5729, 0.2156, 0.223, 4.2304, -0.046, -0.074, -0.097],
  [0.8911, -0.0939, 0.1651, 0.1306, -4.379, 0.058, 0.07, 0.085],
  [0.8246, -0.86, 0.0868, 0.1546, 3.0886, -0.103, -0.088, 0.012],
  [-0.8332, 0.0936, 0.102, 0.1042, 0.1571, 0.054, 0.058, 0.077],
  [0.0222, -0.2152, 0.2537, 0.225, 1.8062, 0.012, 0.03, 0.048],
  [0.3857, 0.7137, 0.1518, 0.1405, 5.1647, -0.004, -0.114, -0.145],
  [-0.5763, -0.8014, 0.1001, 0.0264, -0.7955, 0.26, 0.277, 0.354],
  [0.3401, -0.6882, 0.1376, 0.1811, 1.5682, -0.024, -0.052, -0.091],
  [-0.4225, -0.844, 0.0397, 0.0614, -2.711, 0.123, 0.083, 0.084],
]

/// Light arcs along the rim, white and iridescent: angle, depth, length, thickness, slant, then
/// red, green, blue.
let arcs: [[Double]] = [
  [1.9229, 2.167, 0.295, 1.3011, 4.2551, -0.499, 2.149, 2.344],
  [1.0711, -0.1086, 2.5, 1.3377, -0.1067, 0.57, 0.721, 0.428],
  [1.9541, 2.2376, 0.427, 1.4511, 6.1092, 0.619, -1.397, -1.583],
  [-0.8994, 0.4779, 0.0868, 3.1715, 4.5021, 1.151, 1.727, 1.128],
  [-1.7634, 3.1474, 0.3681, 1.85, 0.4707, 0.627, 1.739, 2.514],
  [0.0834, 9.0198, 2.5, 4.6503, -4.1178, 0.13, 0.142, 0.178],
  [-2.2438, 1.4841, 0.196, 0.9779, 7.0834, 1.696, 1.445, 2.3],
  [-0.873, 3.2094, 0.0984, 1.8307, 0.6976, -0.001, -0.839, -0.963],
  [2.4163, 6.1465, 0.497, 10.6433, -10.7799, 0.143, 0.324, 0.627],
  [0.8451, 3.5942, 0.0759, 1.9228, -1.1872, 0.351, -1.699, -4.515],
  [-0.4809, 8.3602, 0.1078, 1.0975, 1.6956, 0.491, 0.776, -0.701],
  [2.6342, 7.0148, 0.3206, 1.2572, 1.3453, 0.119, 0.778, -0.175],
  [0.8384, 0.7886, 0.0749, 6.8412, 10.2089, 1.238, 3.437, 5.104],
  [-2.2276, 13.5715, 0.0776, 1.2752, 6.7183, 6.233, 6.518, 6.672],
  [-0.9019, 9.4465, 0.0732, 1.1177, -7.368, 0.351, 0.821, 1.332],
  [1.1715, 4.5552, 0.8571, 1.4979, -1.2461, -0.068, -0.674, -0.961],
  [1.5302, 6.423, 0.1025, 0.7709, -1.175, 1.231, 1.548, 0.851],
  [2.273, 2.2021, 0.0699, 1.0819, -1.1724, 1.335, 1.291, 0.06],
  [-2.4689, 6.7315, 0.1614, 1.2305, -3.5168, 0.575, 1.072, -0.162],
  [2.2618, 8.2917, 0.1031, 1.819, 2.534, 0.06, 0.33, 1.109],
  [0.815, 7.4661, 0.06, 1.0323, 1.8283, 2.085, 1.882, 1.076],
  [2.6501, 6.1171, 0.1214, 6.1091, 12, 0.293, 0.19, -0.043],
  [-0.3211, 8.1333, 0.8512, 1.7495, -4.3029, -0.007, 0.152, 0.341],
  [-0.4998, 7.4496, 0.084, 0.8732, 0.2738, 0.44, -0.567, 0.141],
  [1.557, 1.1156, 0.0961, 0.8176, -1.6817, 2.37, 3.124, 0.236],
  [-2.1672, 11.5734, 0.1664, 1.3454, 5.2722, -0.294, -0.523, -0.516],
  [0.6269, 0.7945, 0.592, 1.8581, 6.952, 0.255, 0.057, -0.649],
  [2.6245, 4.6463, 0.128, 1.3862, -4.1155, -0.423, -0.213, 0.296],
  [2.7017, 6.2719, 0.1704, 0.9553, -0.2916, 0.362, -0.561, -0.112],
  [-1.6873, 6.049, 0.5103, 1.5808, -2.0564, -0.107, -0.012, 0.429],
  [-2.4979, 6.5285, 0.1496, 1.078, 1.9165, 0.179, -0.704, -0.286],
  [-1.9741, 4.3348, 0.0703, 1.2735, -3.7542, 1.517, 1.835, 2.609],
  [-0.6244, 15.2246, 0.0879, 2.7994, 6.9747, -0.064, -0.025, -0.054],
  [0.6516, 6.3714, 0.1005, 0.9701, -8.9869, 0.613, 0.411, -0.212],
  [-1.6276, 3.9759, 0.0997, 1.0703, 0.2742, 0.905, 0.678, 0.365],
  [0.2344, 1.1822, 0.7539, 0.9335, 2.1268, -0.269, -0.15, -0.017],
  [1.5101, 8.1281, 0.1017, 4.8392, -4.2919, 0.28, 0.83, 1.547],
  [0.0258, 7.8229, 0.5371, 0.9401, -0.5528, -0.075, 0.023, -0.119],
  [-0.6555, 2.4256, 0.1835, 1.3997, 0.3519, -0.079, 0, -0.081],
  [-1.1254, 8.3322, 0.1696, 0.8052, -2.3625, -0.026, -0.16, -0.143],
  [1.1273, 9.7791, 0.1536, 1.555, 4.1365, 0.005, -0.207, -0.245],
]

/// Distance from the edge of a rounded square, positive inside.
func inset(_ x: Double, _ y: Double, half: Double, radius: Double) -> Double {
  let dx = abs(x) - (half - radius), dy = abs(y) - (half - radius)
  let outside = (max(dx, 0) * max(dx, 0) + max(dy, 0) * max(dy, 0)).squareRoot()
  return radius - outside - min(max(dx, dy), 0)
}

/// Depth below the rim. The contours get rounder inwards, as the bevel of the glass does.
func depth(_ x: Double, _ y: Double) -> Double {
  var low = 0.0, high = 60.0
  for _ in 0..<20 {
    let middle = (low + high) / 2
    let radius = min(corner / unit + 1.43 * middle, half - middle)
    if inset(x, y, half: half - middle, radius: radius) > 0 { low = middle } else { high = middle }
  }
  return low
}

func glass(_ px: Double, _ py: Double) -> Color {
  let x = px / half, y = py / half
  var light = Color()
  for (factor, row) in zip([1, x, y, x * x, y * y, x * y, y * y * y], body) {
    light += factor * Color(row[0], row[1], row[2])
  }
  func add(_ u: Double, _ v: Double, _ row: [Double]) {
    light += exp(-(u * u + v * v) / 2) * Color(row[5], row[6], row[7])
  }
  for row in spots {
    let dx = x - row[0], dy = y - row[1], c = cos(row[4]), s = sin(row[4])
    add((c * dx + s * dy) / row[2], (c * dy - s * dx) / row[3], row)
  }
  let angle = atan2(y, x), below = depth(px, py)
  for row in arcs {
    let turn = angle - row[0]
    add(2 * sin(turn / 2) / row[2], (below - row[1] - row[4] * sin(turn)) / row[3], row)
  }
  return Color(1 - exp(-max(light.x, 0)), 1 - exp(-max(light.y, 0)), 1 - exp(-max(light.z, 0)))
}

// MARK: Engraving

struct Plane {
  let width: Int
  var values: [Float]

  func blurred(_ sigma: Double) -> Plane {
    let reach = Int((3.2 * sigma).rounded(.up))
    var kernel = (-reach...reach).map { Float(exp(-Double($0 * $0) / (2 * sigma * sigma))) }
    let sum = kernel.reduce(0, +)
    kernel = kernel.map { $0 / sum }
    // Each pass blurs the rows and turns the plane, so two passes blur both ways.
    func pass(_ source: [Float]) -> [Float] {
      var result = [Float](repeating: 0, count: source.count)
      result.withUnsafeMutableBufferPointer { target in
        nonisolated(unsafe) let target = target
        DispatchQueue.concurrentPerform(iterations: width) { y in
          for x in 0..<width {
            var total: Float = 0
            for k in max(-reach, -x)...min(reach, width - 1 - x) {
              total += source[y * width + x + k] * kernel[k + reach]
            }
            target[x * width + y] = total
          }
        }
      }
      return result
    }
    return Plane(width: width, values: pass(pass(values)))
  }

  /// Slope towards the light, which comes from the upper left.
  func slope(_ x: Int, _ y: Int) -> Double {
    guard x > 0, y > 0, x < width - 1, y < width - 1 else { return 0 }
    let p = y * width + x
    let dx = Double(values[p + 1] - values[p - 1]), dy = Double(values[p + width] - values[p - width])
    return -(0.47 * dx + 0.882 * dy) / 2
  }
}

let fine = 2
let mark = NSImage(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .deletingLastPathComponent().appendingPathComponent("Resources/AppIcon.svg"))!

func bitmap(_ pixels: Int) -> NSBitmapImageRep {
  NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: pixels * 4, bitsPerPixel: 32)!.retagging(with: .sRGB)!
}

func draw(in target: NSBitmapImageRep, _ body: (CGContext) -> Void) {
  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  let context = NSGraphicsContext(bitmapImageRep: target)!
  NSGraphicsContext.current = context
  context.imageInterpolation = .high
  body(context.cgContext)
}

/// The mark as coverage from 0 to 1 over the tile.
func markPlane() -> Plane {
  let width = tile * fine
  let target = bitmap(width)
  draw(in: target) { _ in
    mark.draw(in: NSRect(x: -margin * fine, y: -margin * fine, width: canvas * fine, height: canvas * fine))
  }
  let data = target.bitmapData!
  return Plane(width: width, values: (0..<width * width).map { Float(data[$0 * 4 + 3]) / 255 })
}

func clamp(_ value: Double) -> Double { min(1, max(0, value)) }
func mix(_ from: Color, _ to: Color, _ amount: Double) -> Color { from + (to - from) * amount }

let ink = Color(8, 34, 64) / 255
let ice = Color(225, 245, 255) / 255
let shine = Color(249, 255, 255) / 255

/// The mark at three depths of blur: its groove, the slope of the walls and the wide shade around.
struct Relief {
  let step = unit * Double(fine)
  let mark: Plane
  let near: Plane
  let middle: Plane
  let wide: Plane

  init(_ mark: Plane) {
    self.mark = mark
    near = mark.blurred(0.49 * step)
    middle = mark.blurred(1.296 * step)
    wide = mark.blurred(2.698 * step)
  }

  /// Color of one fine pixel of the engraved glass whose clean color is `base`.
  func color(_ x: Int, _ y: Int, base: Color) -> Color {
    let p: Int = y * mark.width + x
    let m = Double(mark.values[p]), a = Double(near.values[p])
    guard m > 0 || a > 0.0005 else { return base }
    let b = Double(middle.values[p]), c = Double(wide.values[p])
    let da: Double = near.slope(x, y) * step * 1.08
    let db: Double = middle.slope(x, y) * step * 3.16
    let dc: Double = wide.slope(x, y) * step * 6.8
    let lit = Color(max(da, 0), max(db, 0), max(dc, 0))
    let shaded = Color(max(-da, 0), max(-db, 0), max(-dc, 0))
    // The sketch has a 17 px margin around the tile.
    let sx: Double = (Double(x) + 0.5) / step + 17, sy: Double = (Double(y) + 0.5) / step + 17
    let band: Double = (sx * 0.18 + sy - 205) / 21
    let frost: Double = 0.47 + 0.09 * exp(-band * band) + 0.052 * (1 - sy / 162)
    let cover: Double = 0.39 * (1 - b) + 0.14 * (1 - c)
    let trough = clamp(0.83 * (cover + (Color(0.14, 0.7, 0.49) * shaded).sum()))
    let glint = clamp(1.07 * (Color(0.62, 0.58, 0.26) * lit).sum())
    let edge: Double = clamp((0.88 - b) * 1.6) * (0.89 - 0.6 * abs(db))
    let line: Double = clamp(0.75 - 3 * abs(a - 0.58)) * (0.44 - 0.27 * abs(db))
    var groove = mix(base, ice, frost)
    groove = mix(groove, ink, clamp(trough + 0.48 * edge))
    groove = mix(groove, shine, glint)
    groove = mix(groove, shine, line)
    let lip = mix(base, shine, clamp(lit.x + 0.1 * shaded.x))
    return mix(lip, groove, m)
  }
}

/// The glass tile with the engraved mark, without its rounded corners.
func engravedTile() -> CGImage {
  let relief = Relief(markPlane())
  let target = bitmap(tile)
  nonisolated(unsafe) let data = target.bitmapData!
  DispatchQueue.concurrentPerform(iterations: tile) { row in
    for column in 0..<tile {
      let base = glass((Double(column) + 0.5) / unit - half, (Double(row) + 0.5) / unit - half)
      var total = Color()
      for sub in 0..<fine * fine {
        total += relief.color(column * fine + sub % fine, row * fine + sub / fine, base: base)
      }
      let color: Color = total / Double(fine * fine)
      let p = (row * tile + column) * 4
      for channel in 0..<3 { data[p + channel] = UInt8((clamp(color[channel]) * 255).rounded()) }
      data[p + 3] = 255
    }
  }
  return target.cgImage!
}

// MARK: Icon

let engraved = engravedTile()

func render(_ pixels: Int) -> Data {
  let target = bitmap(pixels)
  let scale = CGFloat(pixels) / CGFloat(canvas)
  draw(in: target) { context in
    context.scaleBy(x: scale, y: scale)
    let frame = CGRect(x: margin, y: margin, width: tile, height: tile)
    let shape = CGPath(roundedRect: frame, cornerWidth: corner, cornerHeight: corner, transform: nil)
    context.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 20 * scale,
                      color: NSColor.black.withAlphaComponent(0.28).cgColor)
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.addPath(shape)
    context.clip()
    context.draw(engraved, in: frame)
    // A groove thinner than a pixel fades into the glass, so the small icons fill it with light.
    let fills: [Int: Double] = [16: 0.8, 32: 0.4, 64: 0.12]
    if let fill = fills[pixels] {
      context.beginTransparencyLayer(auxiliaryInfo: nil)
      mark.draw(in: NSRect(x: 0, y: 0, width: canvas, height: canvas))
      context.setBlendMode(.sourceIn)
      context.setFillColor(NSColor.white.withAlphaComponent(fill).cgColor)
      context.fill(frame)
      context.endTransparencyLayer()
    }
    context.endTransparencyLayer()
  }
  return target.representation(using: .png, properties: [:])!
}

let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .deletingLastPathComponent().appendingPathComponent("Resources")
let files = FileManager.default
let iconset = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".iconset")
try files.createDirectory(at: iconset, withIntermediateDirectories: false)
defer { try? files.removeItem(at: iconset) }
for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
    let png = render(size * scale)
    try png.write(to: iconset.appendingPathComponent(name))
    if size * scale == 1024, let preview = CommandLine.arguments.dropFirst().first {
      try png.write(to: URL(fileURLWithPath: preview))
    }
  }
}
let process = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: [
  "-c", "icns", iconset.path, "-o", resources.appendingPathComponent("Chytanka.icns").path
])
process.waitUntilExit()
guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
