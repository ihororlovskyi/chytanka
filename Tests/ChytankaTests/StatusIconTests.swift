import AppKit
import XCTest
@testable import chytanka

final class StatusIconTests: XCTestCase {
  static let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Resources")

  /// Alpha of each pixel, top row first, in the 30 pt around the mark. Its left edge is at 4 pt.
  @MainActor
  private func alpha(_ image: NSImage, scale: Int) throws -> [[UInt8]] {
    let size = 22 * scale, width = 30 * scale
    let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: size,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: width * 4, bitsPerPixel: 32))
    bitmap.size = StatusIcons.signedSize
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
    image.draw(at: NSPoint(x: (30 - image.size.width) / 2, y: 0), from: .zero, operation: .copy, fraction: 1)
    let data = try XCTUnwrap(bitmap.bitmapData)
    return (0..<size).map { y in (0..<width).map { x in data[(y * width + x) * 4 + 3] } }
  }

  @MainActor
  func testMarkStaysInPlaceAndIsNotClipped() async throws {
    let icons = StatusIcons(resources: Self.resources)
    for image in [icons.idle, icons.reading, icons.paused] {
      XCTAssertTrue(image.isTemplate)
    }
    XCTAssertEqual(icons.idle.size, NSSize(width: 22, height: 22))
    XCTAssertEqual(icons.reading.size, NSSize(width: 30, height: 22))
    XCTAssertEqual(icons.paused.size, NSSize(width: 30, height: 22))
    for scale in [1, 2] {
      let size = 22 * scale, width = 30 * scale, left = 4 * scale
      let idle = try alpha(icons.idle, scale: scale)
      let play = try alpha(icons.reading, scale: scale), pause = try alpha(icons.paused, scale: scale)
      // Everything except the lower right corner is the same in all three states.
      for y in 0..<size {
        for x in 0..<width where x < left + 13 * scale || y < 13 * scale {
          XCTAssertEqual(Int(idle[y][x]), Int(play[y][x]), accuracy: 4, "\(x),\(y) @\(scale)x")
          XCTAssertEqual(Int(idle[y][x]), Int(pause[y][x]), accuracy: 4, "\(x),\(y) @\(scale)x")
        }
      }
      // The ring is centered: its ink ends at the same distance from opposite edges.
      let rows = idle.indices.filter { idle[$0].contains { $0 > 40 } }
      let columns = (0..<width).filter { x in idle.contains { $0[x] > 40 } }
      XCTAssertEqual(try XCTUnwrap(rows.first), size - 1 - (try XCTUnwrap(rows.last)), accuracy: scale)
      XCTAssertEqual(try XCTUnwrap(columns.first), width - 1 - (try XCTUnwrap(columns.last)), accuracy: scale)
      // It fills the 22 pt box and stays inside it.
      XCTAssertEqual([rows.first, rows.last, columns.first, columns.last], [0, size - 1, left, left + size - 1])
      XCTAssertTrue(idle.allSatisfy { row in row[..<left].allSatisfy { $0 == 0 } && row[(left + size)...].allSatisfy { $0 == 0 } })
      func point(_ image: [[UInt8]], _ x: Double, _ y: Double) -> UInt8 { image[Int(y * Double(scale))][left + Int(x * Double(scale))] }
      // Hollow signs with a clear gap between them and the open ring.
      if scale == 2 {
        XCTAssertLessThan(point(play, 20.2, 18.5), 110)
        XCTAssertLessThan(point(pause, 19.5, 18.5), 110)
        XCTAssertLessThan(point(pause, 21.5, 18.5), 60)
        XCTAssertGreaterThan(point(pause, 18.5, 18.5), 150)
      }
      // The signs sit 3 pt right of the mark's box, from 18 to 25 pt, and end before the image does.
      for sign in [play, pause] {
        let last = try XCTUnwrap((0..<width).last { x in sign.contains { $0[x] > 40 } })
        XCTAssertEqual(last, left + 25 * scale - 1, accuracy: 1)
        XCTAssertTrue(sign.allSatisfy { $0[width - 1] == 0 })
        // Nothing touches the sign: the columns before it are empty next to it.
        for y in (15 * scale)..<(21 * scale) {
          XCTAssertLessThan(sign[y][left + Int(17.6 * Double(scale)) - (scale == 1 ? 1 : 0)], 60, "\(y) @\(scale)x")
        }
      }
      XCTAssertNotEqual(play, pause)
      XCTAssertNotEqual(play, idle)
    }
  }

  @MainActor
  func testRingMovesOnlyWhileReadingAndKeepsItsPhase() async throws {
    let icons = StatusIcons(resources: Self.resources)
    let button = NSButton(frame: NSRect(x: 0, y: 0, width: 24, height: 22))
    let view = StatusIconView()
    view.pin(to: button)
    view.show(.idle, icons, reduceMotion: false)
    XCTAssertTrue(view.image === icons.idle && view.ring.isHidden && !view.ring.isMoving)

    view.show(.reading, icons, reduceMotion: false)
    XCTAssertTrue(view.image === icons.readingMark && !view.ring.isHidden && view.ring.isMoving)
    // One dash and gap in 0.8 s, whatever the refresh rate is, and then the same picture again.
    let now = CACurrentMediaTime(), start = view.ring.distance(at: now)
    let step = try XCTUnwrap(icons.ring).boundingBox.width > 20 ? 65.7521833 / 12 : 0
    func moved(_ time: Double) -> Double {
      let distance = view.ring.distance(at: now + time) - start
      return distance < -0.001 ? distance + step : distance
    }
    XCTAssertEqual(moved(0.2), step / 4, accuracy: 0.01)
    XCTAssertEqual(moved(0.6), step * 3 / 4, accuracy: 0.01)
    XCTAssertEqual(moved(1.0), step / 4, accuracy: 0.01)
    // Showing the same state again does not start the movement over.
    view.show(.reading, icons, reduceMotion: false)
    XCTAssertEqual(view.ring.distance(at: now), start, accuracy: 0.0001)

    view.show(.paused, icons, reduceMotion: false)
    XCTAssertTrue(view.image === icons.pausedMark && !view.ring.isHidden && !view.ring.isMoving)
    let held = view.ring.distance(at: now)
    XCTAssertEqual(view.ring.distance(at: now + 100), held)
    view.show(.reading, icons, reduceMotion: false)
    XCTAssertEqual(view.ring.distance(at: now), held, accuracy: 0.0001)

    view.show(.idle, icons, reduceMotion: false)
    XCTAssertTrue(view.image === icons.idle && view.ring.isHidden && !view.ring.isMoving)
    XCTAssertEqual(view.ring.distance(at: now), 0)
    // Reduce Motion keeps the dashes and the signs, but nothing moves.
    for (state, image) in [(StatusIcons.State.reading, icons.readingMark), (.paused, icons.pausedMark)] {
      view.show(state, icons, reduceMotion: true)
      XCTAssertTrue(view.image === image && !view.ring.isHidden && !view.ring.isMoving)
      XCTAssertEqual(view.ring.distance(at: now + 100), 0)
    }
    // Turned on in the middle of a reading, it stops the dashes where they are.
    view.show(.reading, icons, reduceMotion: false)
    XCTAssertTrue(view.ring.isMoving)
    view.show(.reading, icons, reduceMotion: true)
    XCTAssertTrue(!view.ring.isMoving && !view.ring.isHidden)
    XCTAssertEqual(button.frame.width, 24)
  }

  @MainActor
  func testSignReachesPastTheButtonWithoutWideningIt() async throws {
    let icons = StatusIcons(resources: Self.resources)
    let button = NSButton(frame: NSRect(x: 0, y: 0, width: 24, height: 22))
    button.isBordered = false
    button.title = ""
    let view = StatusIconView()
    view.pin(to: button)
    for (image, x) in [(icons.idle, 1.0), (icons.reading, -3), (icons.paused, -3), (icons.reading, -3), (icons.idle, 1)] {
      view.image = image
      button.layoutSubtreeIfNeeded()
      // The mark always starts 1 pt from the button's edge.
      XCTAssertEqual(view.frame, NSRect(x: x, y: 0, width: image.size.width, height: 22))
      XCTAssertEqual(button.frame.width, 24)
      XCTAssertNil(view.hitTest(NSPoint(x: 12, y: 11)))
    }
  }
}
