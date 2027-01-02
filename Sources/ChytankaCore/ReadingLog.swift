import Foundation

/// A session of an agent, known well enough to open it again.
public struct AgentSession: Equatable {
  public let id: String
  public let folder: String?

  /// The id becomes a part of a shell command, so only plain characters are taken.
  public init?(id: String, folder: String?) {
    guard id.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$", options: .regularExpression) != nil else { return nil }
    self.id = id
    self.folder = folder.flatMap { $0.hasPrefix("/") && $0.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil ? $0 : nil }
  }

  public func resumeCommand(for agent: SummaryAgent) -> String? {
    let resume: String
    switch agent {
    case .claude: resume = "claude --resume \(id)"
    case .codex: resume = "codex resume \(id)"
    case .pi: resume = "pi --session \(id)"
    case .review: return nil
    }
    return folder.map { "cd '" + $0.replacingOccurrences(of: "'", with: "'\\''") + "' && " + resume } ?? resume
  }
}

/// When and with which voice Chytanka has read: a private file on this Mac, one line per reading, never the text.
public struct ReadingLog {
  public static let standard = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Logs/Chytanka/reading.log")

  public struct Entry: Equatable {
    public let date: Date
    public let source: String
    public let voice: String
    public let characters: Int
    public let resume: String?

    public init(date: Date, source: String, voice: String, characters: Int, resume: String?) {
      self.date = date
      self.source = source
      self.voice = voice
      self.characters = characters
      self.resume = resume
    }
  }

  public let file: URL
  /// Enough for more than a thousand readings.
  private static let shownBytes: UInt64 = 256 * 1024

  public init(file: URL = ReadingLog.standard) {
    self.file = file
  }

  public func append(source: String, voice: String, characters: Int, resume: String? = nil, at date: Date = Date()) throws {
    let line = (["[\(Self.dateFormat().string(from: date))] \(source)", Self.escaped(voice), "\(characters) characters"] + [resume].compactMap { $0 })
      .joined(separator: " | ")
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    let fd = open(file.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    try handle.write(contentsOf: Data((line + "\n").utf8))
  }

  /// The latest readings, the newest first. Any other line of the file is left out.
  public func entries() -> [Entry] {
    guard let handle = try? FileHandle(forReadingFrom: file), let size = try? handle.seekToEnd() else { return [] }
    // A line cut by the limit does not start with a date, so it is left out as well.
    try? handle.seek(toOffset: size > Self.shownBytes ? size - Self.shownBytes : 0)
    guard let data = try? handle.readToEnd(),
          let line = try? NSRegularExpression(pattern: #"^\[([^\]]+)\] (.+?) \| (.*?) \| (\d+) characters(?: \| (.+))?$"#)
    else { return [] }
    let format = Self.dateFormat()
    return String(decoding: data, as: UTF8.self).split(separator: "\n").reversed().compactMap { part in
      let text = String(part)
      guard let match = line.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
      func field(_ index: Int) -> String? { Range(match.range(at: index), in: text).map { String(text[$0]) } }
      guard let date = field(1).flatMap(format.date), let source = field(2), let voice = field(3),
            let characters = field(4).flatMap({ Int($0) }) else { return nil }
      return Entry(date: date, source: source, voice: Self.unescaped(voice), characters: characters, resume: field(5))
    }
  }

  public func clear() throws {
    try FileManager.default.removeItem(at: file)
  }

  /// The user names a personal voice, so the name can hold the separator or a line break.
  private static func escaped(_ name: String) -> String {
    let special = CharacterSet(charactersIn: "\\|").union(.controlCharacters).union(.newlines)
    return name.unicodeScalars.map { special.contains($0) ? "\\u{\(String($0.value, radix: 16))}" : String($0) }.joined()
  }

  private static func unescaped(_ name: String) -> String {
    name.replacing(#/\\u\{([0-9a-f]{1,6})\}/#) { match in
      UInt32(match.1, radix: 16).flatMap(Unicode.Scalar.init).map { String($0) } ?? String(match.0)
    }
  }

  private static func dateFormat() -> DateFormatter {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "yyyy-MM-dd HH:mm:ss ZZZZZ"
    return format
  }
}
