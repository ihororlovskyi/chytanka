import Foundation

/// Joins the lines that a terminal wrapped, so that a sentence is not read in pieces. The mark of an
/// agent summary is read as the name of the app, and the line it starts is always a line of its own.
public enum LineWrap {
  /// Below this the lines are too short to tell a wrapped line from a line of its own.
  private static let minimumWidth = 40
  private static let mark: Character = "♆"

  /// Line breaks stay only where the text has its own: after a paragraph, a heading or a list item.
  /// Indents go, because a terminal app such as Claude Code puts two spaces before every line.
  public static func joined(_ text: String) -> String {
    let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line in
      String(line.reversed().drop(while: \.isWhitespace).reversed())
    }
    let width = lines.map(\.count).max() ?? 0
    var result = ""
    for (index, line) in lines.enumerated() {
      let content = line.drop(while: \.isWhitespace)
      if index > 0 {
        let wrapped = continues(lines[index - 1], isFirst: index == 1, with: line, content: content, width: width)
        result += wrapped ? " " : "\n"
      }
      result += content
    }
    // A summary about Chytanka itself has the name right after the mark: it is said once.
    return result.replacingOccurrences(of: "\(mark)(( ?Читанка)?\\.)? ?", with: "Читанка. ", options: .regularExpression)
  }

  private static func continues(_ previous: String, isFirst: Bool, with line: String, content: Substring, width: Int) -> Bool {
    guard !previous.isEmpty, let start = content.first, start != mark else { return false }
    if content.range(of: #"^([-*+•–—>#]+|\d{1,2}[.)])(\s|$)"#, options: .regularExpression) != nil { return false }
    // A line was wrapped only when the next word had no room left on it.
    let word = content.prefix { !$0.isWhitespace }
    if width >= minimumWidth, previous.count + 1 + word.count > width { return true }
    // A selection can start in the middle of a line, so the length of the first one says nothing.
    // It lacks the indent of the next line then, or stands before a long line in a text without indents.
    return isFirst && (indent(line) > indent(previous) || indent(previous) == 0 && line.count >= minimumWidth)
      && (start.isLowercase || previous.hasSuffix(","))
  }

  private static func indent(_ line: String) -> Int { line.prefix(while: \.isWhitespace).count }
}
