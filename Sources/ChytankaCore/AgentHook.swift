import CryptoKit
import Darwin
import Foundation

/// A preview is bound to the bytes that were reviewed. Applying it twice is harmless.
public struct AgentHook {
  public enum Failure: Error { case invalid, conflict, changed, unsafe }
  private typealias Object = [String: Any]
  private static let lesya = "python3 ~/.claude/hooks/lesya_summary.py"

  public let file: URL
  public let backup: URL?
  public let before: String?
  public let after: String?
  public let promptCommand: String?
  public let endCommand: String?
  public let connected: Bool
  public let restoresLesya: Bool
  public let parallel: Bool
  private let original: Data?
  private let updated: Data?
  private let piDirectories: [URL]

  // Keep the ownership envelope stable across template and app-path changes.
  // This detects edits, not authorship. Never execute the installed file to inspect it.
  private static func piHeader(_ body: Data) -> Data {
    let checksum = Data(SHA256.hash(data: body)).base64EncodedString()
    return Data("// Chytanka Pi v1 sha256:\(checksum)\n".utf8)
  }

  public init(agent: SummaryAgent, home: URL, adapter: URL) throws {
    if agent == .pi {
      let root = home.appendingPathComponent(".pi")
      let directory = root.appendingPathComponent("agent")
      let extensions = directory.appendingPathComponent("extensions")
      piDirectories = [root, directory, extensions]
      try Self.checkPiDirectories(piDirectories, create: false)
      file = extensions.appendingPathComponent("chytanka.ts")
      let template = adapter.deletingLastPathComponent().appendingPathComponent("chytanka-pi.ts")
      let source = try String(contentsOf: template, encoding: .utf8)
      let marker = #""__CHYTANKA_ADAPTER__""#
      guard source.components(separatedBy: marker).count == 2 else { throw Failure.invalid }
      let encoder = JSONEncoder()
      encoder.outputFormatting = .withoutEscapingSlashes
      let literal = String(decoding: try encoder.encode(adapter.path), as: UTF8.self)
      let content = Data(source.replacingOccurrences(of: marker, with: literal).utf8)
      original = try Self.read(file)
      if let original {
        guard let newline = original.firstIndex(of: 10),
              original.prefix(through: newline) == Self.piHeader(original.dropFirst(newline + 1))
        else { throw Failure.conflict }
      }
      connected = original != nil
      updated = connected ? nil : Self.piHeader(content) + content
      backup = connected ? extensions.appendingPathComponent(".chytanka-\(UUID().uuidString).bak") : nil
      before = connected ? file.lastPathComponent : nil
      after = connected ? nil : adapter.path
      promptCommand = nil
      endCommand = nil
      parallel = false
      restoresLesya = false
      return
    }
    piDirectories = []
    let path = agent == .claude ? ".claude/settings.json" : ".codex/hooks.json"
    file = home.appendingPathComponent(path)
    original = try Self.read(file)
    backup = original == nil ? nil : file.deletingLastPathComponent()
      .appendingPathComponent(".chytanka-\(file.lastPathComponent)-\(UUID().uuidString).bak")
    let data = original ?? Data("{}".utf8)
    guard var root = try JSONSerialization.jsonObject(with: data) as? Object,
          var hooks = (root["hooks"] ?? Object()) as? Object,
          var groups = (hooks["Stop"] ?? [Object]()) as? [Object] else { throw Failure.invalid }

    let quoted = "'" + adapter.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    let command = "/usr/bin/python3 -I \(quoted) \(agent.argument)"
    let replacement = command + "-lesya"
    let alongside = command + "-parallel"
    let standalone = agent == .claude ? command + "-summary" : command
    // Missing bundles must not let Python exit 2 and block an agent prompt.
    let guardPrefix = "[ ! -f \(quoted) ] || "
    var hasLesya = false
    var match: (Int, Int, String)?
    for (i, group) in groups.enumerated() {
      guard let entries = group["hooks"] as? [Object] else { throw Failure.invalid }
      for (j, entry) in entries.enumerated() {
        guard let existing = entry["command"] as? String else { continue }
        let legacy = agent == .claude && existing.contains("lesya_summary.py")
        guard legacy || existing.contains("agent-stop.py") || existing.contains("claude-stop.py") else { continue }
        guard entry["type"] as? String == "command" else { throw Failure.conflict }
        if legacy {
          guard existing == Self.lesya, !hasLesya else { throw Failure.conflict }
          hasLesya = true
          continue
        }
        guard match == nil, entry.count == 2,
              existing == command || existing == guardPrefix + standalone ||
              (agent == .claude && [replacement, alongside, standalone, guardPrefix + alongside].contains(existing)) else {
          throw Failure.conflict
        }
        match = (i, j, existing)
      }
    }

    before = match?.2
    connected = match != nil
    // Only restore an old migration if Lesya has not already been restored separately.
    restoresLesya = before == replacement && !hasLesya
    parallel = before == alongside || before == guardPrefix + alongside || (match == nil && hasLesya)
    if let (i, j, _) = match {
      guard var entries = groups[i]["hooks"] as? [Object] else { throw Failure.invalid }
      if restoresLesya {
        let next = Self.lesya
        after = next
        entries[j]["command"] = next
      } else {
        after = nil
        entries.remove(at: j)
      }
      if entries.isEmpty && groups[i].count == 1 {
        groups.remove(at: i)
      } else {
        groups[i]["hooks"] = entries
      }
    } else {
      let next = guardPrefix + (parallel ? alongside : standalone)
      after = next
      groups.append(["hooks": [["type": "command", "command": next]]])
    }
    // Older connections installed fewer commands. Allow removing them without
    // assuming ownership of any other command.
    let base = before ?? after!
    promptCommand = try Self.toggle(base + "-prompt", event: "UserPromptSubmit", in: &hooks, connected: connected)
    endCommand = try Self.toggle(base + "-end", event: "SessionEnd", in: &hooks, connected: connected)
    hooks["Stop"] = groups.isEmpty ? nil : groups
    root["hooks"] = hooks.isEmpty ? nil : hooks
    updated = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes]) + Data([10])
  }

  /// Adds the command when connecting and removes it when disconnecting. Returns it when it changes the file.
  private static func toggle(_ command: String, event: String, in hooks: inout Object, connected: Bool) throws -> String? {
    guard var groups = (hooks[event] ?? [Object]()) as? [Object] else { throw Failure.invalid }
    var found: (Int, Int)?
    for (i, group) in groups.enumerated() {
      guard let entries = group["hooks"] as? [Object] else { throw Failure.invalid }
      for (j, entry) in entries.enumerated() {
        guard let existing = entry["command"] as? String, existing.contains("agent-stop.py") else { continue }
        guard connected, found == nil, existing == command, entry.count == 2,
              entry["type"] as? String == "command" else { throw Failure.conflict }
        found = (i, j)
      }
    }
    if let (i, j) = found, var entries = groups[i]["hooks"] as? [Object] {
      entries.remove(at: j)
      if entries.isEmpty && groups[i].count == 1 { groups.remove(at: i) }
      else { groups[i]["hooks"] = entries }
    } else if !connected {
      groups.append(["hooks": [["type": "command", "command": command]]])
    } else {
      return nil
    }
    hooks[event] = groups.isEmpty ? nil : groups
    return command
  }

  private static func read(_ file: URL) throws -> Data? {
    var info = stat()
    let parent = file.deletingLastPathComponent().path
    if lstat(parent, &info) == 0 {
      guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else { throw Failure.unsafe }
    } else if errno != ENOENT { throw Failure.unsafe }
    if lstat(file.path, &info) != 0 {
      if errno == ENOENT { return nil }
      throw Failure.unsafe
    }
    guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_nlink == 1 else {
      throw Failure.unsafe
    }
    return try Data(contentsOf: file)
  }

  // A Pi extension executes code. Never follow symlinks or use writable shared directories.
  private static func checkPiDirectories(_ directories: [URL], create: Bool) throws {
    for url in directories {
      if create && mkdir(url.path, 0o700) != 0 && errno != EEXIST { throw Failure.unsafe }
      var info = stat()
      if lstat(url.path, &info) != 0 {
        if !create && errno == ENOENT { return }
        throw Failure.unsafe
      }
      guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
            info.st_mode & 0o022 == 0 else { throw Failure.unsafe }
    }
  }

  public func apply() throws {
    try Self.checkPiDirectories(piDirectories, create: true)
    let parent = file.deletingLastPathComponent()
    if mkdir(parent.path, 0o700) != 0 && errno != EEXIST { throw Failure.unsafe }
    let dir = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard dir >= 0 else { throw Failure.unsafe }
    defer { close(dir) }
    guard flock(dir, LOCK_EX | LOCK_NB) == 0 else { throw Failure.changed }
    let current = try Self.read(file)
    if current == updated { return }
    guard current == original else { throw Failure.changed }
    guard let updated else {
      guard let original, let backup else { return }
      try Self.move(file, to: backup, containing: original)
      return
    }
    if let original, let backup { try Self.writePrivate(original, to: backup) }
    let temp = parent.appendingPathComponent(".chytanka-\(UUID().uuidString).tmp")
    try Self.writePrivate(updated, to: temp)
    defer { unlink(temp.path) }
    guard try Self.read(file) == original else { throw Failure.changed }
    if !piDirectories.isEmpty {
      guard renamex_np(temp.path, file.path, UInt32(RENAME_EXCL)) == 0 else { throw Failure.changed }
    } else {
      guard rename(temp.path, file.path) == 0 else { throw Failure.unsafe }
    }
  }

  /// The file itself becomes the backup, so even an edit saved during the removal is
  /// kept. A file that has changed is put back; if its place is taken, it stays in the backup.
  static func move(_ file: URL, to backup: URL, containing original: Data) throws {
    guard renamex_np(file.path, backup.path, UInt32(RENAME_EXCL)) == 0 else { throw Failure.changed }
    guard (try? read(backup)) == original else {
      _ = renamex_np(backup.path, file.path, UInt32(RENAME_EXCL))
      throw Failure.changed
    }
  }

  private static func writePrivate(_ data: Data, to file: URL) throws {
    let fd = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw Failure.unsafe }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    do {
      try handle.write(contentsOf: data)
      try handle.synchronize()
      try handle.close()
    } catch {
      unlink(file.path)
      throw error
    }
  }
}
