// Voice check for Control: a spoken sentence goes through Control's own listening code, Flisk speech to text, the planner and
// the safety gate. The page and browser are fake, so nothing on screen is touched. Run with mac/voice-test.sh.
// It needs the internet for speech to text, and by default uses a few of the day's free Flisk AI requests, so it is not part
// of the self-tests. --replay swaps the AI for a fixed answer, --claude uses the Claude signed in on this Mac.
import Foundation

/// The app's translations are not loaded here.
func L(_ key: String, _ args: [String: Any] = [:]) -> String { key }

/// A browser with a search page open. It only remembers what it was told to do.
final class FakeBrowser: ControlScreenReader, ControlActionRunner, @unchecked Sendable {
  private let lock = NSLock()
  private var host = "search.flisk.si", title = "Search - search.flisk.si"
  private(set) var done: [ControlAction] = []

  func read() async throws -> ControlScreen {
    lock.withLock {
      ControlScreen(app: host, bundleID: "tab-1", window: title,
                    elements: host.isEmpty ? [] : [ControlElement(id: 1, role: "field", label: "Search", value: "", focused: false)])
    }
  }
  func run(_ action: ControlAction, on screen: ControlScreen) async throws -> String? {
    lock.withLock {
      done.append(action)
      switch action {
      case .press("cmd+t"): host = ""; title = "New Tab"
      case .open(let name):
        if let u = controlAddress(name) { host = URL(string: u)?.host ?? ""; title = u }   // what ControlPage does with an address
        else { host = "google.com"; title = "\(name) - Google Search" }
      case .openURL(let u): host = URL(string: u)?.host ?? ""; title = u
      default: break
      }
    }
    return nil
  }
}

/// Stands in for the AI: gives the steps the panel showed when it failed, with the address bare, then says done.
final class Replay: URLProtocol {
  nonisolated(unsafe) static var calls = 0
  static let steps = #"{"steps":[{"do":"open","app":"docs.new"},{"do":"open","app":"Google Chrome"},{"do":"press","key":"cmd+t"},{"do":"open_url","url":"docs.new"}]}"#
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    Replay.calls += 1
    let text = Replay.calls == 1 ? Replay.steps : #"{"steps":[{"do":"done","text":"Done."}]}"#
    client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: ["content": [["type": "text", "text": text]]]))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

/// The step as the panel words it.
func words(_ a: ControlAction) -> String {
  switch a {
  case .open(let n): return "Open \(n)"
  case .openURL(let u): return "Open \(URL(string: u)?.host ?? u)"
  case .press(let k): return "Press \(k)"
  default: return "\(a)"
  }
}

final class Log: @unchecked Sendable {
  private let lock = NSLock()
  private(set) var failure: String?
  func add(_ s: String) { print("    " + s) }
  func fail(_ s: String) { lock.withLock { failure = s } }
}

/// The sound of a sentence, spoken by the Mac, as 16 kHz mono samples.
func speak(_ text: String, voice: String) throws -> [Int16] {
  let file = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).wav")
  defer { try? FileManager.default.removeItem(at: file) }
  let p = Process()
  p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
  p.arguments = ["-v", voice, "-o", file.path, "--file-format=WAVE", "--data-format=LEI16@16000", text]
  try p.run(); p.waitUntilExit()
  let d = try Data(contentsOf: file)
  guard p.terminationStatus == 0, let chunk = d.range(of: Data("data".utf8)) else { throw ControlError("say made no sound") }
  let body = d.subdata(in: chunk.upperBound + 4 ..< d.count)
  return body.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
}

/// Plays the sound to Control's hearer at real speed, with a quiet room before and after it.
@MainActor func hear(_ sound: [Int16]) async throws -> String {
  var turn: Result<String, ControlDeaf>?
  let hearer = ControlHearer(ask: controlFliskWords(), onPartial: { _ in }, onTurn: { turn = .success($0) }, onDeaf: { turn = .failure($0) })
  func room(_ seconds: Double) -> [Int16] { (0..<Int(seconds * 16_000)).map { _ in Int16.random(in: -20...20) } }
  let all = room(0.5) + sound + room(25)
  let spoken = 8000 + sound.count           // where the sentence ends
  var at = 0, quiet = Date()
  while turn == nil, at + 320 <= all.count {
    hearer.take(Array(all[at..<at + 320])); at += 320
    if at < spoken { quiet = Date() }
    try await Task.sleep(for: .milliseconds(20))
  }
  switch turn {
  case .success(let words): print(String(format: "  understood %.1f s after the last sound", Date().timeIntervalSince(quiet))); return words
  case .failure(let why): throw ControlError("Could not hear it: \(why)")
  case nil: throw ControlError("Could not hear it: no words came back")
  }
}

let args = Array(CommandLine.arguments.dropFirst())
func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
let voice = value("--voice") ?? "Samantha"
let times = max(1, value("--times").flatMap { Int($0) } ?? 1)
let sentences = value("--say").map { [$0] } ?? [
  "Open new tab, docs dot new.",
  "Open Google Chrome, open a new tab, and go to docs dot new.",
]
let replay = args.contains("--replay"), claude = args.contains("--claude")
let config = claude ? ControlModelConfig.claudeLogin : ControlModelConfig(baseURL: ControlModelConfig.fliskGuestURL, model: ControlModelConfig.fliskModel, key: "")
let who = replay ? "replayed AI answer" : claude ? "signed-in Claude" : "Flisk free AI"
func planner() -> ControlPlanner {
  guard replay else { return ControlModel(config: config) }
  Replay.calls = 0
  let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [Replay.self]
  return ControlModel(config: config, session: URLSession(configuration: c))
}

var failures = 0, runs = 0
for sentence in sentences {
  for _ in 1...times {
    runs += 1
    print("run \(runs): saying \"\(sentence)\" (\(voice), \(who))")
    do {
      let heard = try await hear(try speak(sentence, voice: voice))
      print("  heard: \(heard)")
      let browser = FakeBrowser(), log = Log()
      let loop = ControlLoop(reader: browser, runner: browser, brain: planner(),
        confirm: { q in log.add("asked: \(q)"); return true },
        onEvent: { e in
          switch e {
          case .acting(let a): log.add(words(a))
          case .said(let t), .finished(let t): log.add("end: \(t)")
          case .failed(let t): log.add("FAILED: \(t)"); log.fail(t)
          default: break
          }
        })
      await loop.handle(controlTidy(heard))   // what the app does with every sentence
      let opened = browser.done.contains {
        if case .openURL(let u) = $0 { return u.hasPrefix("https://docs.new") }
        if case .open(let n) = $0 { return controlAddress(n) == "https://docs.new" }
        return false
      }
      if log.failure != nil || !opened { failures += 1; print("  result: FAIL, docs.new \(opened ? "opened, then an error" : "did not open")") }
      else { print("  result: PASS, docs.new opened") }
    } catch {
      failures += 1; print("  result: FAIL, \((error as? ControlError)?.message ?? "\(error)")")
    }
  }
}
print("\(runs - failures) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
