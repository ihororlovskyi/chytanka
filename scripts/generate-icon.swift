#!/usr/bin/env swift
import AppKit

let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Resources")
let svg = try String(contentsOf: resources.appendingPathComponent("Tryzub.svg"), encoding: .utf8)
    .replacingOccurrences(of: "currentColor", with: "#F2F2F2")
let tryzub = NSImage(data: Data(svg.utf8))!
let background = NSGradient(starting: NSColor(white: 0.07, alpha: 1),
                            ending: NSColor(white: 0.26, alpha: 1))!

func render(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = context
    let scale = CGFloat(pixels) / 1024
    context.cgContext.scaleBy(x: scale, y: scale)
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                            xRadius: 185, yRadius: 185)
    context.cgContext.saveGState()
    context.cgContext.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 20 * scale,
                                color: NSColor.black.withAlphaComponent(0.28).cgColor)
    background.interpolatedColor(atLocation: 0.5).setFill()
    tile.fill()
    context.cgContext.restoreGState()
    background.draw(in: tile, angle: 90)
    tryzub.draw(in: NSRect(x: 240, y: 240, width: 544, height: 544))
    return bitmap.representation(using: .png, properties: [:])!
}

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
