// Claude with the person's own sign-in: runs the `claude` that is already on this Mac, as Flisk Code does. No key.
// We never read or copy its credentials. It gets no tools, no settings and no MCP servers: text in, text out.
// Starting it takes a few seconds and an answer about one, so one is started when the person begins to talk and waits for the words.
// The same code is in flisk-sh/control, Sources/TalkCore.
import Foundation

final class ClaudeLogin: @unchecked Sendable {
  enum State: Sendable { case missing, signedOut, ready }
  static let shared = ClaudeLogin()
  static let gone = "Claude stopped before it answered. Open Terminal, run claude update, then try again."
  static let missing = "Claude Code is not on this Mac. Install it from claude.com/code and sign in, or pick another AI."
  static let signedOut = "Claude is not signed in on this Mac. Open Terminal, run claude, sign in, then try again."

  private let bin: @Sendable () -> String?, keep: TimeInterval, limit: TimeInterval
  private let lock = NSLock()
  private var spare: (system: String, model: String, run: ClaudeRun)?, expiry: DispatchWorkItem?

  /// keep: how long an unused one may wait. limit: how long an answer may take.
  init(bin: @escaping @Sendable () -> String? = { ClaudeLogin.find() }, keep: TimeInterval = 90, limit: TimeInterval = 45) {
    self.bin = bin; self.keep = keep; self.limit = limit
  }

  /// An app opened from the Finder has a short PATH, so the usual places are looked at too.
  static var folders: [String] {
    let home = NSHomeDirectory(), path = ProcessInfo.processInfo.environment["PATH"] ?? ""
    return path.split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
      + ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin", "\(home)/.bun/bin", "\(home)/.claude/local"]
  }
  static func find() -> String? { folders.map { $0 + "/claude" }.first { FileManager.default.isExecutableFile(atPath: $0) } }

  /// Asks `claude auth status` and reads one field of it.
  func state() async -> State {
    guard let bin = bin() else { return .missing }
    return await withCheckedContinuation { c in
      DispatchQueue.global().async {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: bin); p.arguments = ["auth", "status", "--json"]
        p.environment = ClaudeRun.environment; p.currentDirectoryURL = ClaudeRun.folder
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return c.resume(returning: .missing) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) { if p.isRunning { p.terminate() } }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        c.resume(returning: o?["loggedIn"] as? Bool == true ? .ready : .signedOut)
      }
    }
  }

  /// Starts one now, so the next question is answered sooner.
  func warm(system: String, model: String = "haiku") {
    lock.lock(); defer { lock.unlock() }
    if spare?.system != system || spare?.model != model || spare?.run.alive != true {
      spare?.run.stop()
      spare = bin().flatMap { try? ClaudeRun(bin: $0, system: system, model: model) }.map { (system, model, $0) }
    }
    expiry?.cancel()
    let w = DispatchWorkItem { [weak self] in self?.cool() }
    expiry = w; DispatchQueue.global().asyncAfter(deadline: .now() + keep, execute: w)
  }
  func cool() { lock.lock(); let s = spare; spare = nil; expiry?.cancel(); lock.unlock(); s?.run.stop() }

  /// One question, one fresh conversation.
  func ask(_ text: String, system: String, model: String = "haiku") async throws -> String {
    guard let run = try take(system, model) else { throw ControlError(Self.missing) }
    warm(system: system, model: model)                        // a longer request asks again after its first steps
    return try await run.ask(text, limit: limit)
  }
  private func take(_ system: String, _ model: String) throws -> ClaudeRun? {
    lock.lock(); let s = spare; spare = nil; lock.unlock()
    if let s, s.system == system, s.model == model, s.run.alive { return s.run }
    s?.run.stop()
    guard let bin = bin() else { return nil }
    do { return try ClaudeRun(bin: bin, system: system, model: model) } catch { throw ControlError(Self.gone) }
  }
}

/// One `claude` process that answers one question.
private final class ClaudeRun: @unchecked Sendable {
  private let p = Process(), input = Pipe(), output = Pipe(), lock = NSLock()
  private var buffer = Data(), result: Result<String, Error>?, waiting: CheckedContinuation<String, Error>?

  /// Only what Claude needs to find its own sign-in. No API key from a shell can slip in and be billed.
  static var environment: [String: String] {
    let all = ProcessInfo.processInfo.environment
    var e = all.filter { ["HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "LC_ALL"].contains($0.key) }
    e["PATH"] = (ClaudeLogin.folders + ["/usr/bin", "/bin"]).joined(separator: ":")
    e["DISABLE_AUTOUPDATER"] = "1"; e["CLAUDE_CODE_DISABLE_AUTO_MEMORY"] = "1"; e["CLAUDE_CODE_DISABLE_ATTACHMENTS"] = "1"
    return e
  }
  /// An empty folder of its own, so no project file is ever read.
  static var folder: URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("flisk-control-claude", isDirectory: true)
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return u
  }

  init(bin: String, system: String, model: String) throws {
    p.executableURL = URL(fileURLWithPath: bin)
    p.arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--model", model, "--effort", "low",
                   "--restricted", "--setting-sources", "", "--strict-mcp-config", "--disable-slash-commands", "--permission-prompts", "none",
                   "--permission-mode", "manual", "--no-session-persistence", "--tools", "", "--system-prompt", system]
    p.environment = Self.environment; p.currentDirectoryURL = Self.folder
    p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)   // a Claude that has ended must not end this app
    output.fileHandleForReading.readabilityHandler = { [weak self] h in
      let d = h.availableData
      if d.isEmpty { h.readabilityHandler = nil; self?.finish(.failure(ControlError(ClaudeLogin.gone))) } else { self?.read(d) }
    }
    try p.run()
  }
  deinit { output.fileHandleForReading.readabilityHandler = nil; if p.isRunning { p.terminate() } }

  var alive: Bool { lock.lock(); defer { lock.unlock() }; return result == nil && p.isRunning }
  func stop() { finish(.failure(CancellationError())) }

  func ask(_ text: String, limit: TimeInterval) async throws -> String {
    let message: [String: Any] = ["type": "user", "message": ["role": "user", "content": [["type": "text", "text": text]]]]
    let line = try JSONSerialization.data(withJSONObject: message) + Data("\n".utf8)
    let late = DispatchWorkItem { [weak self] in self?.finish(.failure(ControlError("Claude took too long. Try again."))) }
    DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: late)
    defer { late.cancel() }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { c in
        lock.lock()
        if let r = result { lock.unlock(); return c.resume(with: r) }
        waiting = c; lock.unlock()
        do { try input.fileHandleForWriting.write(contentsOf: line) } catch { finish(.failure(ControlError(ClaudeLogin.gone))) }
      }
    } onCancel: { finish(.failure(CancellationError())) }
  }

  private func read(_ d: Data) {
    lock.lock(); buffer += d
    var lines: [Data] = []
    while let n = buffer.firstIndex(of: 10) { lines.append(Data(buffer[buffer.startIndex..<n])); buffer = Data(buffer[(n + 1)...]) }
    let tooLong = buffer.count > 4_000_000
    lock.unlock()
    if tooLong { return finish(.failure(ControlError(ClaudeLogin.gone))) }
    for l in lines {
      guard let e = (try? JSONSerialization.jsonObject(with: l)) as? [String: Any], e["type"] as? String == "result" else { continue }
      let text = e["result"] as? String ?? ""
      if e["is_error"] as? Bool == true || e["subtype"] as? String != "success" { finish(.failure(Self.why(text))) } else { finish(.success(text)) }
    }
  }
  private static func why(_ said: String) -> ControlError {
    let s = said.lowercased()
    if s.contains("limit") { return ControlError("Your Claude plan's limit is used up for now. Try later, or pick another AI.") }
    if s.contains("login") || s.contains("log in") || s.contains("authenticat") || s.contains("oauth") || s.contains("api key") { return ControlError(ClaudeLogin.signedOut) }
    if s.contains("model") { return ControlError("Claude does not know that model, or your plan does not have it. Use haiku, sonnet or opus.") }
    return ControlError("Claude could not answer. Try again.")
  }
  /// The first result counts. After it this process is not needed any more.
  private func finish(_ r: Result<String, Error>) {
    lock.lock()
    guard result == nil else { return lock.unlock() }
    result = r; let c = waiting; waiting = nil
    lock.unlock()
    output.fileHandleForReading.readabilityHandler = nil
    try? input.fileHandleForWriting.close()
    if p.isRunning { p.terminate(); DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [p] in if p.isRunning { kill(p.processIdentifier, SIGKILL) } } }
    c?.resume(with: r)
  }
}
