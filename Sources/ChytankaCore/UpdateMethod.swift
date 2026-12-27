import Foundation

/// How the running copy was installed, which decides the update command.
public enum UpdateMethod: Equatable {
  case homebrew
  /// The folder that holds the installer shipped inside the app bundle.
  case standalone(String)
  /// A copy outside /Applications: no command is suggested.
  case unknown

  static let application = "/Applications/Chytanka.app"
  static let caskrooms = ["/opt/homebrew/Caskroom/chytanka", "/usr/local/Caskroom/chytanka"]

  public static func detect(bundlePath: String,
                            exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                            isDirectory: (String) -> Bool = {
                              var directory: ObjCBool = false
                              return FileManager.default.fileExists(atPath: $0, isDirectory: &directory)
                                && directory.boolValue
                            }) -> Self {
    guard bundlePath == application else { return .unknown }
    // A Caskroom entry wins even over a hand-replaced bundle: install.sh refuses such a Mac.
    if caskrooms.contains(where: isDirectory) { return .homebrew }
    let resources = application + "/Contents/Resources"
    return exists(resources + "/install.sh") ? .standalone(resources) : .unknown
  }

  /// Built from constants only, on one line and without a trailing newline.
  public var command: String? {
    switch self {
    case .homebrew: return "brew update && brew upgrade --cask chytanka"
    // The subshell leaves the user's own working directory alone.
    case .standalone(let directory): return "(cd '\(directory)' && sh install.sh update)"
    case .unknown: return nil
    }
  }
}
