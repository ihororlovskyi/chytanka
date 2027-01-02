import AppKit
// Draws Resources/ChytankaSymbols.ttf: the figure of Resources/Status-Idle.svg in the place of the
// standard sign U+2646, which a terminal shows when this font is not installed.
// swift scripts/generate-font.swift

let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .deletingLastPathComponent().appendingPathComponent("Resources")
let code = 0x2646

// Metrics of Menlo, so that the font can come first in a list without changing the rows.
let em = 2048, advance = 1233, ascent = 1901, descent = 483, capHeight = 1493
// The figure stays inside its cell: a terminal paints the selection of the next cell over anything wider.
let width = 1173.0, left = 30.0

func figure() throws -> CGPath {
  let svg = try String(contentsOf: resources.appendingPathComponent("Status-Idle.svg"), encoding: .utf8)
  // The ring comes first, the figure second.
  let data = svg.components(separatedBy: " d=\"")[2].components(separatedBy: "\"")[0]
  let path = CGMutablePath()
  for match in data.matches(of: #/([MLQCZ])([^MLQCZ]*)/#) {
    let numbers = match.2.split { " ,".contains($0) }.map { Double($0)! }
    let points = stride(from: 0, to: numbers.count, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) }
    switch match.1 {
    case "M":
      path.move(to: points[0])
      points.dropFirst().forEach { path.addLine(to: $0) }
    case "Z": path.closeSubpath()
    case "L": points.forEach { path.addLine(to: $0) }
    case "Q": for i in stride(from: 0, to: points.count, by: 2) { path.addQuadCurve(to: points[i + 1], control: points[i]) }
    default:
      for i in stride(from: 0, to: points.count, by: 3) {
        path.addCurve(to: points[i + 2], control1: points[i], control2: points[i + 1])
      }
    }
  }
  // A little heavier than in the menu bar. With the weight of Menlo the figure would close up in small sizes.
  let outline = path.copy(strokingWithWidth: 6, lineCap: .round, lineJoin: .round, miterLimit: 10).normalized()
  let box = outline.boundingBoxOfPath, scale = width / box.width
  var place = CGAffineTransform(translationX: left, y: Double(capHeight) / 2)
    .scaledBy(x: scale, y: -scale).translatedBy(x: -box.minX, y: -box.midY)
  return outline.copy(using: &place)!.flattened(threshold: 2)
}

func contours(_ path: CGPath) -> [[(x: Int, y: Int)]] {
  var all: [[(x: Int, y: Int)]] = []
  path.applyWithBlock { element in
    let type = element.pointee.type
    guard type != .closeSubpath else { return }
    let point = (x: Int(element.pointee.points[0].x.rounded()), y: Int(element.pointee.points[0].y.rounded()))
    if type == .moveToPoint { all.append([point]) } else if all[all.count - 1].last! != point { all[all.count - 1].append(point) }
  }
  return all.map { $0.count > 1 && $0.first! == $0.last! ? Array($0.dropLast()) : $0 }.filter { $0.count > 2 }
}

extension Data {
  mutating func u16(_ values: Int...) {
    for value in values { append(UInt8(value >> 8 & 255)); append(UInt8(value & 255)) }
  }
  mutating func u32(_ values: Int...) { for value in values { u16(value >> 16, value) } }
  mutating func pad() { while count % 4 != 0 { append(0) } }
  var sum: Int {
    var padded = self
    padded.pad()
    return stride(from: 0, to: padded.count, by: 4).reduce(0) { total, i in
      (total + padded[i..<i + 4].reduce(0) { $0 << 8 + Int($1) }) & 0xffff_ffff
    }
  }
}

let shapes = contours(try figure())
let points = shapes.flatMap { $0 }
let minX = points.map(\.x).min()!, maxX = points.map(\.x).max()!
let minY = points.map(\.y).min()!, maxY = points.map(\.y).max()!

var tables: [String: Data] = [:]
func table(_ tag: String, _ fill: (inout Data) -> Void) {
  var data = Data()
  fill(&data)
  tables[tag] = data
}

// Glyph 0 is empty, glyph 1 is the figure.
table("glyf") {
  $0.u16(shapes.count, minX, minY, maxX, maxY)
  var last = -1
  for shape in shapes { last += shape.count; $0.u16(last) }
  $0.u16(0)
  $0.append(Data(repeating: 1, count: points.count))
  for axis in [points.map(\.x), points.map(\.y)] {
    var previous = 0
    for value in axis { $0.u16(value - previous); previous = value }
  }
  $0.pad()
}
table("loca") { $0.u32(0, 0, tables["glyf"]!.count) }
table("hmtx") { $0.u16(advance, 0, advance, minX) }
table("maxp") { $0.u32(0x10000); $0.u16(2, points.count, shapes.count, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0) }
table("hhea") {
  $0.u32(0x10000)
  $0.u16(ascent, -descent, 0, advance, 0, advance - maxX, maxX, 1, 0, 0, 0, 0, 0, 0, 0, 2)
}
table("head") {
  // No dates, so that the same drawing gives the same file.
  $0.u32(0x10000, 0x10042, 0, 0x5f0f3cf5)
  $0.u16(0b11, em)
  $0.u32(0, 0, 0, 0)
  $0.u16(minX, minY, maxX, maxY, 0, 8, 2, 1, 0)
}
table("cmap") {
  $0.u16(0, 1, 3, 1)
  $0.u32(12)
  $0.u16(4, 32, 0, 4, 4, 1, 0, code, 0xffff, 0, code, 0xffff, 1 - code, 1, 0, 0)
}
table("post") {
  $0.u32(0x30000, 0)
  $0.u16(-130, 90)
  $0.u32(1, 0, 0, 0, 0)
}
table("OS/2") {
  $0.u16(4, advance, 400, 5, 0, 1331, 1433, 0, 286, 1331, 1433, 0, 983, 102, 530, 0)
  $0.append(contentsOf: [2, 11, 6, 9, 3, 8, 4, 2, 2, 4])
  $0.u32(0, 1 << 14, 0, 0)
  $0.append(Data("CHYT".utf8))
  $0.u16(0x40, code, code, ascent, -descent, 0, ascent, descent)
  $0.u32(0, 0)
  $0.u16(1120, capHeight, 0, 0x20, 1)
}
table("name") {
  let names = [(1, "Chytanka Symbols"), (2, "Regular"), (3, "Chytanka Symbols 1.001"), (4, "Chytanka Symbols"),
               (5, "Version 1.001"), (6, "ChytankaSymbols")].map { ($0.0, $0.1.data(using: .utf16BigEndian)!) }
  $0.u16(0, names.count, 6 + 12 * names.count)
  var offset = 0
  for (id, text) in names { $0.u16(3, 1, 0x409, id, text.count, offset); offset += text.count }
  for (_, text) in names { $0.append(text) }
}

let tags = tables.keys.sorted()
var directory = Data(), body = Data()
directory.u32(0x10000)
directory.u16(tags.count, 128, 3, tags.count * 16 - 128)
for tag in tags {
  directory.append(Data(tag.utf8))
  directory.u32(tables[tag]!.sum, 12 + tags.count * 16 + body.count, tables[tag]!.count)
  body.append(tables[tag]!)
  body.pad()
}
var font = directory + body
var adjustment = Data()
adjustment.u32((0xb1b0_afba - font.sum) & 0xffff_ffff)
let head = 12 + tags.count * 16 + tags.prefix { $0 != "head" }.reduce(0) { $0 + (tables[$1]!.count + 3) / 4 * 4 }
font.replaceSubrange(head + 8..<head + 12, with: adjustment)
try font.write(to: resources.appendingPathComponent("ChytankaSymbols.ttf"))
print("\(font.count) bytes, \(shapes.count) contours, \(points.count) points, x \(minX)...\(maxX), y \(minY)...\(maxY)")
