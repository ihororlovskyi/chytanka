import Darwin
import Foundation

public enum SummaryAgent: UInt8, CaseIterable {
  case claude = 1, codex = 2, pi = 3
  /// The start and the results of a review, which the script of a review skill reports. No agent connects for it.
  case review = 4

  /// The agents with a connection and a voice of their own.
  public static let connected: [SummaryAgent] = [.claude, .codex, .pi]

  public var name: String {
    switch self { case .claude: "Claude Code"; case .codex: "Codex CLI"; case .pi: "Pi"; case .review: String(localized: "Cross-review") }
  }
  public var argument: String {
    switch self { case .claude: "claude"; case .codex: "codex"; case .pi: "pi"; case .review: "review" }
  }
}

/// One main-queue consumer serializes simultaneous Stop hooks with menu actions.
@MainActor
public final class AgentSummaries {
  private let defaults: UserDefaults
  private var source: DispatchSourceRead?
  private var recent: [Data: TimeInterval] = [:]
  /// Sessions whose summary is still on its way, by the key of that summary.
  private var identified: [Data: (session: AgentSession, time: TimeInterval)] = [:]
  private var receive: (() -> Bool)?
  private let masterKey = "chytanka.agents.enabled"
  private let appKey = "chytanka.enabled"

  public init(defaults: UserDefaults) {
    self.defaults = defaults
  }

  public subscript(agent: SummaryAgent) -> Bool {
    get { defaults.bool(forKey: "chytanka.\(agent.argument).enabled") }
    set {
      // Settle the shared switch first, so it does not follow this change.
      if defaults.object(forKey: masterKey) == nil { defaults.set(isEnabled, forKey: masterKey) }
      defaults.set(newValue, forKey: "chytanka.\(agent.argument).enabled")
    }
  }

  /// The switch above all agents. It never changes their own settings. Until it is first
  /// set, it is on only when some agent was already being read, so an update changes nothing.
  public var isEnabled: Bool {
    get { defaults.object(forKey: masterKey) as? Bool ?? SummaryAgent.allCases.contains { self[$0] } }
    set {
      defaults.set(newValue, forKey: masterKey)
      // Drop what has arrived but was not handled yet, so it cannot play after the next On.
      if !newValue { while receive?() == true {} }
    }
  }

  /// The switch of the whole app. It changes no other setting. While it is off, the agents
  /// are told that nothing is read.
  public var appIsEnabled: Bool {
    get { defaults.object(forKey: appKey) as? Bool ?? true }
    set {
      defaults.set(newValue, forKey: appKey)
      if !newValue { while receive?() == true {} }
    }
  }

  public func isReading(_ agent: SummaryAgent) -> Bool { appIsEnabled && isEnabled && self[agent] }

  /// `unread` reports a reply whose marked summary the hook could not use. `play` gets the agent,
  /// the text, a hash of the session and, for the reading log, the real session.
  /// `ended` gets the same hash when the agent closes the session, also while reading is off.
  public func listen(home: URL, unread: @escaping (SummaryAgent) -> Void = { _ in },
                     ended: @escaping (String) -> Void = { _ in },
                     play: @escaping (SummaryAgent, String, String, AgentSession?) -> Void) throws {
    let directory = home.appendingPathComponent(".chytanka")
    let path = directory.appendingPathComponent("agent.sock").path
    var address = sockaddr_un()
    guard source == nil, path.utf8CString.count <= MemoryLayout.size(ofValue: address.sun_path) else {
      throw POSIXError(.EINVAL)
    }
    if mkdir(directory.path, 0o700) != 0 && errno != EEXIST { throw POSIXError(.EACCES) }
    var info = stat()
    guard lstat(directory.path, &info) == 0, info.st_uid == getuid(),
          info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o077 == 0 else {
      throw POSIXError(.EACCES)
    }
    // Hold the lock until cancellation so another instance can't unlink our socket.
    let lock = open(path + ".lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard lock >= 0 else { throw POSIXError(.EACCES) }
    guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
      close(lock)
      throw POSIXError(.EADDRINUSE)
    }
    let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
    guard fd >= 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
      if fd >= 0 { close(fd) }
      close(lock)
      throw POSIXError(.EIO)
    }
    // macOS holds only 4 KB of datagrams by default, two long summaries. Several agents can
    // finish at once, and the hooks never wait for long.
    var capacity: Int32 = 1 << 20
    guard setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &capacity, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
      close(fd)
      close(lock)
      throw POSIXError(.EIO)
    }
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
    if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK { unlink(path) }
    let bound = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard bound == 0 else {
      close(fd)
      close(lock)
      throw POSIXError(.EADDRINUSE)
    }
    let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
    reader.setCancelHandler {
      close(fd)
      unlink(path)
      close(lock)
    }
    // Handles one datagram. Returns false when none is waiting.
    let receive: () -> Bool = { [weak self] in
      var bytes = [UInt8](repeating: 0, count: 2049)
      // A one-byte request asks for this agent's live switch before a prompt.
      var peer = sockaddr_un()
      var size = socklen_t(MemoryLayout<sockaddr_un>.size)
      let count = withUnsafeMutablePointer(to: &peer) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          recvfrom(fd, &bytes, bytes.count, 0, $0, &size)
        }
      }
      guard count >= 0 else { return false }
      if count == 1, let self, let agent = SummaryAgent(rawValue: bytes[0]),
         size > 2, size <= MemoryLayout<sockaddr_un>.size {
        var state: UInt8 = self.isReading(agent) ? 1 : 0
        _ = withUnsafePointer(to: peer) { ptr in
          ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            sendto(fd, &state, 1, 0, $0, size)
          }
        }
        return true
      }
      if count == 2, let self, let agent = SummaryAgent(rawValue: bytes[0]) {
        if self.isReading(agent) { unread(agent) }
        return true
      }
      if count == 9, SummaryAgent(rawValue: bytes[0]) != nil {
        ended(Self.session(bytes))
        return true
      }
      // The key of the summary that follows, its agent byte with the high bit set + the session id, a zero byte
      // and its folder.
      if (34...2048).contains(count), SummaryAgent(rawValue: bytes[0] ^ 0x80) != nil {
        let parts = String(decoding: bytes[33..<count], as: UTF8.self).split(separator: "\0", maxSplits: 1).map(String.init)
        if let id = parts.first, let session = AgentSession(id: id, folder: parts.count > 1 ? parts[1] : nil) {
          self?.identified[Data([bytes[0] ^ 0x80] + bytes[1..<33])] = (session, ProcessInfo.processInfo.systemUptime)
        }
        return true
      }
      guard let self, (34...2048).contains(count), let agent = SummaryAgent(rawValue: bytes[0]) else { return true }
      // One agent byte + 8 bytes of the session hash + 24 of the turn hash + bounded UTF-8 speech.
      let key = Data(bytes.prefix(33))
      let now = ProcessInfo.processInfo.systemUptime
      self.recent = self.recent.filter { now - $0.value < 60 }
      let session = self.identified.removeValue(forKey: key)?.session
      self.identified = self.identified.filter { now - $0.value.time < 60 }
      guard self.recent.updateValue(now, forKey: key) == nil, self.isReading(agent),
            let text = String(bytes: bytes[33..<count], encoding: .utf8), text.count <= 600 else { return true }
      play(agent, text, Self.session(bytes), session)
      return true
    }
    self.receive = receive
    reader.setEventHandler { while receive() {} }
    source = reader
    reader.resume()
  }

  /// The 8 bytes of the session hash that follow the agent byte.
  private static func session(_ bytes: [UInt8]) -> String {
    bytes[1..<9].map { String(format: "%02x", $0) }.joined()
  }

  deinit { source?.cancel() }
}
