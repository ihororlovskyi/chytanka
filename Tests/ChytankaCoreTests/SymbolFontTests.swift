import CoreText
import XCTest

final class SymbolFontTests: XCTestCase {
  func testFigureReplacesTheTridentAndKeepsTheRowsOfMenlo() throws {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Resources/ChytankaSymbols.ttf")
    let descriptor = try XCTUnwrap((CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first)
    let font = CTFontCreateWithFontDescriptor(descriptor, 2048, nil)
    let menlo = CTFontCreateWithName("Menlo-Regular" as CFString, 2048, nil)
    XCTAssertEqual(CTFontCopyFamilyName(font) as String, "Chytanka Symbols")
    var letters = Array("♆W".utf16), glyphs = [CGGlyph](repeating: 0, count: 2)
    CTFontGetGlyphsForCharacters(font, &letters, &glyphs, 2)
    XCTAssertEqual(glyphs, [1, 0], "letters stay with the font of the terminal")
    XCTAssertEqual(CTFontGetAscent(font), CTFontGetAscent(menlo))
    XCTAssertEqual(CTFontGetDescent(font), CTFontGetDescent(menlo))
    var letter = CTFontGetGlyphWithName(menlo, "W" as CFString), mark = glyphs[0]
    let cell = CTFontGetAdvancesForGlyphs(menlo, .horizontal, &letter, nil, 1)
    XCTAssertEqual(CTFontGetAdvancesForGlyphs(font, .horizontal, &mark, nil, 1), cell, accuracy: 1)
    let box = CTFontGetBoundingRectsForGlyphs(font, .horizontal, &mark, nil, 1)
    XCTAssertTrue(box.minX >= 0 && box.maxX < 2 * cell && box.minY >= -CTFontGetDescent(font) && box.maxY <= CTFontGetAscent(font))
  }
}
