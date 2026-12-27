import XCTest
@testable import ChytankaCore

final class UpdateMethodTests: XCTestCase {
  func testDetectionNeverGuesses() {
    let app = "/Applications/Chytanka.app", script = app + "/Contents/Resources/install.sh"
    func detect(_ path: String, _ files: Set<String>) -> UpdateMethod {
      .detect(bundlePath: path, exists: files.contains, isDirectory: files.contains)
    }
    // A plain file at the Caskroom path is not an installation, as for install.sh.
    XCTAssertEqual(UpdateMethod.detect(bundlePath: app, exists: { _ in true }, isDirectory: { _ in false }),
                   .standalone(app + "/Contents/Resources"))
    for room in UpdateMethod.caskrooms { XCTAssertEqual(detect(app, [room, script]), .homebrew) }
    XCTAssertEqual(detect(app, [script]), .standalone(app + "/Contents/Resources"))
    XCTAssertEqual(detect(app, []), .unknown)
    XCTAssertEqual(detect("/tmp/Chytanka.app", [UpdateMethod.caskrooms[0], script]), .unknown)
  }

  func testCommands() {
    XCTAssertEqual(UpdateMethod.homebrew.command, "brew update && brew upgrade --cask chytanka")
    XCTAssertEqual(UpdateMethod.standalone("/A/R").command, "(cd '/A/R' && sh install.sh update)")
    XCTAssertNil(UpdateMethod.unknown.command)
  }
}
