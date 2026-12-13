import Foundation

/// Cuts text, including text that arrives in pieces, into whole sentences for reading one by one.
/// A sentence ends at a newline or at `.`, `!`, `?`, `…` (plus closing quotes or brackets)
/// followed by whitespace; the tail stays buffered until more text or `finish()` arrives.
public struct SentenceSplitter {
  /// After the first sentence, shorter pieces ("Так.", a heading) join the next sentence instead of
  /// becoming a request of their own. The first finished sentence always goes out at once, however short.
  public static let minimumLength = 20
  private static let terminators: Set<Character> = [".", "!", "?", "…"]
  private static let closers: Set<Character> = ["\"", "'", "”", "’", "»", ")", "]"]

  private var buffer = ""
  private var emittedFirst = false

  public init() {}

  public static func split(_ text: String) -> [String] {
    var splitter = SentenceSplitter()
    return splitter.append(text) + splitter.finish()
  }

  public static func stream(_ text: String) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { continuation in
      for sentence in split(text) { continuation.yield(sentence) }
      continuation.finish()
    }
  }

  /// Adds text and returns the sentences it completed.
  public mutating func append(_ text: String) -> [String] {
    buffer += text
    var sentences: [String] = []
    var start = buffer.startIndex
    var index = buffer.startIndex
    while index < buffer.endIndex {
      let character = buffer[index]
      var next = buffer.index(after: index)
      var end: String.Index?
      if character.isNewline {
        end = next
      } else if Self.terminators.contains(character) {
        while next < buffer.endIndex, Self.closers.contains(buffer[next]) || Self.terminators.contains(buffer[next]) {
          next = buffer.index(after: next)
        }
        if next < buffer.endIndex, buffer[next].isWhitespace { end = next }
      }
      if let end {
        let sentence = buffer[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        if !sentence.isEmpty, !emittedFirst || sentence.count >= Self.minimumLength {
          sentences.append(sentence)
          emittedFirst = true
          start = end
        }
      }
      index = next
    }
    buffer = String(buffer[start...])
    return sentences
  }

  /// Returns the buffered rest; call only once the text is known to be complete.
  public mutating func finish() -> [String] {
    let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
    buffer = ""
    return rest.isEmpty ? [] : [rest]
  }
}
