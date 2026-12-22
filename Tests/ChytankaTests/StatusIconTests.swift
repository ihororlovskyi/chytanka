import AppKit
import XCTest
@testable import chytanka

final class StatusIconTests: XCTestCase {
  @MainActor
  private func pixels(_ image: NSImage, scale: Int) throws -> [UInt8] {
    let size = 21 * scale
    let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: size * 4, bitsPerPixel: 32))
    bitmap.size = NSSize(width: 21, height: 21)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
    image.draw(at: .zero, from: .zero, operation: .copy, fraction: 1)
    let data = try XCTUnwrap(bitmap.bitmapData)
    return Array(UnsafeBufferPointer(start: data, count: size * size * 4))
  }

  @MainActor
  func testOnlyLowerRightCornerChanges() async throws {
    _ = NSApplication.shared
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Resources/Tryzub.svg")
    let logo = try XCTUnwrap(NSImage(contentsOf: url))
    let icons = StatusIcons(url: url)
    let reference = NSImage(size: NSSize(width: 21, height: 21), flipped: false) { _ in
      logo.draw(in: NSRect(x: 3, y: 3, width: 15, height: 15))
      return true
    }
    for image in [icons.idle, icons.reading, icons.paused] {
      XCTAssertTrue(image.isTemplate)
      XCTAssertEqual(image.size, reference.size)
    }
    for scale in [1, 2] {
      let width = 21 * scale
      let base = try pixels(icons.idle, scale: scale)
      XCTAssertEqual(base, try pixels(reference, scale: scale))
      XCTAssertTrue(base.contains(255))
      let play = try pixels(icons.reading, scale: scale)
      let pause = try pixels(icons.paused, scale: scale)
      var playInk = 0, pauseInk = 0
      for i in 0..<(width * width) {
        let start = i * 4
        let pixel = start..<(start + 4)
        if i % width >= 16 * scale && i / width >= 16 * scale {
          XCTAssertEqual(base[start + 3], 0)
          playInk += Int(play[start + 3])
          pauseInk += Int(pause[start + 3])
        } else {
          XCTAssertEqual(base[pixel], play[pixel])
          XCTAssertEqual(base[pixel], pause[pixel])
        }
      }
      func alpha(_ rgba: [UInt8], _ x: Int, _ y: Int) -> UInt8 {
        rgba[((16 * scale + y) * width + 16 * scale + x) * 4 + 3]
      }
      let edge = 5 * scale - 1
      for y in 0...edge {
        XCTAssertEqual(alpha(pause, 2 * scale, y), 0)
      }
      for x in [0, 2 * scale - 1, 3 * scale, edge] {
        XCTAssertEqual(alpha(pause, x, 2 * scale), 255)
        for y in [0, edge] { XCTAssertLessThan(alpha(pause, x, y), 245) }
      }
      XCTAssertEqual(alpha(play, scale, 2 * scale), 255)
      for y in [0, edge] {
        XCTAssertLessThan(alpha(play, 0, y), 245)
        XCTAssertEqual(alpha(play, edge, y), 0)
      }
      XCTAssertEqual(Double(pauseInk) / Double(scale * scale * 255), 12 + 2 * .pi, accuracy: 1)
      XCTAssertEqual(Double(playInk) / Double(scale * scale * 255), 15.7, accuracy: 1)
    }
  }
}
