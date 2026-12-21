import Cocoa
import Network
import Darwin

// Local probes behind the status-bar popovers: listening ports, per-process memory/CPU, keep-awake, update check.
// Nothing here runs unless a popover is open (or the user pressed a button). The only network call is UpdateChecker, button-only.

/// Runs a tool and returns stdout. Blocking: call from a background queue only.
func runTool(_ path: String, _ args: [String], timeout: TimeInterval = 8) -> String {
    let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
    let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return "" }
    let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
    let d = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit(); killer.cancel()
    return String(data: d, encoding: .utf8) ?? ""
}

func fmtBytes(_ b: UInt64) -> String {
    let kb = Double(b) / 1024, mb = kb / 1024, gb = mb / 1024
    if gb >= 1 { return String(format: "%.1f GB", gb) }
    if mb >= 10 { return String(format: "%.0f MB", mb) }
    if mb >= 1 { return String(format: "%.1f MB", mb) }
    if kb >= 1 { return String(format: "%.0f KB", kb) }
    return "0"
}

// MARK: ports

enum ListenerOwner { case app, engine, terminal, other }
struct Listener: Hashable {
    let pid: Int32; let command: String; let port: UInt16; let wildcard: Bool; var owner: ListenerOwner
}

final class PortScanner {
    /// `lsof -F pcn` rows: p<pid>, c<command>, n<address:port>. v4 and v6 rows of one (pid, port) merge; any wildcard bind wins.
    static func parse(lsof: String) -> [Listener] {
        var out: [Listener] = [], at: [String: Int] = [:]
        var pid: Int32 = 0, cmd = ""
        for l in lsof.split(separator: "\n") {
            guard let f = l.first else { continue }
            let v = String(l.dropFirst())
            switch f {
            case "p": pid = Int32(v) ?? 0
            case "c": cmd = v.replacingOccurrences(of: "\\x20", with: " ")
            case "n":
                guard let i = v.lastIndex(of: ":"), let port = UInt16(v[v.index(after: i)...]) else { continue }
                let addr = String(v[..<i])
                let wild = addr == "*" || addr == "0.0.0.0" || addr == "[::]"
                let key = "\(pid):\(port)"
                if let k = at[key] {
                    if wild && !out[k].wildcard { out[k] = Listener(pid: pid, command: cmd, port: port, wildcard: true, owner: .other) }
                } else {
                    at[key] = out.count
                    out.append(Listener(pid: pid, command: cmd, port: port, wildcard: wild, owner: .other))
                }
            default: break
            }
        }
        return out
    }

    /// Every pid below `root` (root included) from `ps -axo pid=,ppid=` output.
    static func descendants(of root: Int32, ps: String) -> Set<Int32> {
        var kids: [Int32: [Int32]] = [:]
        for l in ps.split(separator: "\n") {
            let f = l.split(separator: " ", omittingEmptySubsequences: true)
            if f.count >= 2, let p = Int32(f[0]), let pp = Int32(f[1]) { kids[pp, default: []].append(p) }
        }
        var seen: Set<Int32> = [root], q = [root]
        while let n = q.popLast() { for c in kids[n] ?? [] where seen.insert(c).inserted { q.append(c) } }
        return seen
    }

    func scan(engine: Int32?, terminal: Int32?, done: @escaping ([Listener]) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            var ls = PortScanner.parse(lsof: runTool("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"]))
            let tree = terminal.map { PortScanner.descendants(of: $0, ps: runTool("/bin/ps", ["-axo", "pid=,ppid="])) } ?? []
            let me = getpid()
            for i in ls.indices {
                let p = ls[i].pid
                ls[i].owner = p == me ? .app : (p == engine ? .engine : (tree.contains(p) ? .terminal : .other))
            }
            DispatchQueue.main.async { done(ls) }
        }
    }
}

// MARK: processes

enum ProcRole { case app, webkit, engine, terminal }
struct ProcSample { let pid: Int32; let role: ProcRole; let footprint: UInt64; let cpu: Double? }

/// proc_pid_rusage matches Activity Monitor's Memory column and needs no subprocess per tick.
final class ProcSampler {
    private var last: [Int32: (cpu: UInt64, at: UInt64)] = [:]
    private var hist: [Int32: [Double]] = [:]
    private let lock = NSLock()
    private static let tb: mach_timebase_info_data_t = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t }()

    static func usage(_ pid: Int32) -> rusage_info_v4? {
        var ri = rusage_info_v4()
        let rc = withUnsafeMutablePointer(to: &ri) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
        return rc == 0 ? ri : nil
    }
    func sample(pids: [Int32: ProcRole]) -> [ProcSample] {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        lock.lock(); defer { lock.unlock() }
        var out: [ProcSample] = []
        for (pid, role) in pids {
            guard let u = ProcSampler.usage(pid) else { last[pid] = nil; continue }
            let cpuNs = (u.ri_user_time &+ u.ri_system_time) &* UInt64(ProcSampler.tb.numer) / UInt64(ProcSampler.tb.denom)
            var pct: Double?
            if let l = last[pid], now > l.at, cpuNs >= l.cpu {
                pct = Double(cpuNs - l.cpu) / Double(now - l.at) * 100
                var h = hist[pid] ?? []; h.append(pct!); if h.count > 30 { h.removeFirst(h.count - 30) }; hist[pid] = h
            }
            last[pid] = (cpuNs, now)
            out.append(ProcSample(pid: pid, role: role, footprint: u.ri_phys_footprint, cpu: pct))
        }
        for k in Array(last.keys) where pids[k] == nil { last[k] = nil; hist[k] = nil }
        return out
    }
    func history(_ pid: Int32) -> [Double] { lock.lock(); defer { lock.unlock() }; return hist[pid] ?? [] }
    func reset() { lock.lock(); last = [:]; hist = [:]; lock.unlock() }
}

// MARK: keep awake

/// `caffeinate -i -w <our pid>`: no idle system sleep; the display may still sleep. -w ties it to the app, so a crash cannot leave the Mac awake.
final class KeepAwake {
    enum Span: CaseIterable {
        case m30, h1, h4, untilOff
        var seconds: Int? { switch self { case .m30: return 1800; case .h1: return 3600; case .h4: return 14400; case .untilOff: return nil } }
        var title: String { switch self { case .m30: return L("awake.m30"); case .h1: return L("awake.h1"); case .h4: return L("awake.h4"); case .untilOff: return L("awake.until_off") } }
    }
    private var proc: Process?
    private(set) var until: Date?
    var onChange: (() -> Void)?
    var isOn: Bool { proc?.isRunning == true }

    func start(_ s: Span) {
        stop(notify: false)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        var a = ["-i", "-w", String(getpid())]
        if let n = s.seconds { a += ["-t", String(n)]; until = Date().addingTimeInterval(TimeInterval(n)) } else { until = nil }
        p.arguments = a; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self, weak p] _ in DispatchQueue.main.async {
            guard let s = self, s.proc === p else { return }
            s.proc = nil; s.until = nil; s.onChange?() } }
        do { try p.run(); proc = p } catch { until = nil }
        onChange?()
    }
    func stop(notify: Bool = true) {
        let p = proc; proc = nil; until = nil
        if let p = p, p.isRunning { p.terminationHandler = nil; p.terminate() }
        if notify { onChange?() }
    }
    var remaining: String? {
        guard isOn, let u = until else { return nil }
        let m = max(1, Int(u.timeIntervalSinceNow / 60 + 0.5))
        return m >= 60 ? "\(m / 60)h\(String(format: "%02d", m % 60))" : "\(m)m"
    }
}

// MARK: updates (button-only, one request per Check)

struct UpdateInfo {
    let name: String; var current: String
    var latest: String?; var behind: Int?; var checkedAt: Date?; var error: String?; var notes: URL?
    var available: Bool { (behind ?? 0) > 0 || (latest != nil && latest != current) }
}

final class UpdateChecker {
    static var repoRoot: URL { engineDir().deletingLastPathComponent() }
    static var hasGit: Bool { FileManager.default.fileExists(atPath: repoRoot.appendingPathComponent(".git").path) }
    private var bunCache: String?

    func localVersions(done: @escaping (_ bun: String, _ app: String) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let b = self.bunCache ?? TerminalPane.bunPath().map { runTool($0, ["--version"], timeout: 4) } ?? "".trimmingCharacters(in: .whitespacesAndNewlines)
            self.bunCache = b
            let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
            let sha = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            DispatchQueue.main.async { done(b.isEmpty ? "unknown" : b, sha.isEmpty ? v : "\(v) (\(sha))") }
        }
    }
    func checkBun(current: String, done: @escaping (UpdateInfo) -> Void) {
        var info = UpdateInfo(name: "Bun", current: current)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil; cfg.httpShouldSetCookies = false; cfg.timeoutIntervalForRequest = 8
        cfg.httpAdditionalHeaders = ["User-Agent": "browser-update-check", "Accept": "application/vnd.github+json"]
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/oven-sh/bun/releases/latest")!); req.timeoutInterval = 8
        URLSession(configuration: cfg).dataTask(with: req) { data, resp, err in
            info.checkedAt = Date()
            if let err = err { info.error = err.localizedDescription }
            else if let h = resp as? HTTPURLResponse, h.statusCode != 200 { info.error = h.statusCode == 403 ? L("upd.rate_limit") : L("upd.github_status", ["code": h.statusCode]) }
            else if let d = data, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let tag = o["tag_name"] as? String {
                info.latest = tag.replacingOccurrences(of: "bun-v", with: "")
                info.notes = (o["html_url"] as? String).flatMap { URL(string: $0) }
            } else { info.error = L("upd.unexpected") }
            DispatchQueue.main.async { done(info) }
        }.resume()
    }
    /// GitHub releases page of origin, or nil when origin is not on github.com. Never invents a URL.
    static func releasesURL(root: String) -> URL? {
        let o = runTool("/usr/bin/git", ["-C", root, "remote", "get-url", "origin"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let r = o.range(of: #"github\.com[:/]([^/\s]+/[^/\s]+?)(\.git)?$"#, options: .regularExpression) else { return nil }
        let path = o[r].dropFirst("github.com/".count).replacingOccurrences(of: ".git", with: "")
        return URL(string: "https://github.com/\(path)/releases")
    }
    func checkApp(current: String, done: @escaping (UpdateInfo) -> Void) {
        var info = UpdateInfo(name: "Browser", current: current)
        DispatchQueue.global(qos: .utility).async {
            if !UpdateChecker.hasGit { info.error = L("upd.no_git") }
            else {
                let root = UpdateChecker.repoRoot.path
                _ = runTool("/usr/bin/git", ["-C", root, "fetch", "--quiet"], timeout: 15)
                let n = runTool("/usr/bin/git", ["-C", root, "rev-list", "--count", "HEAD..@{u}"]).trimmingCharacters(in: .whitespacesAndNewlines)
                if let k = Int(n) { info.behind = k; info.latest = k > 0 ? L("upd.commits", ["n": k]) : nil; info.notes = UpdateChecker.releasesURL(root: root) } else { info.error = L("upd.no_upstream") }
            }
            info.checkedAt = Date()
            DispatchQueue.main.async { done(info) }
        }
    }
}

// MARK: connections snapshot (built on a background queue while the Connections popover is open)

struct ConnSnapshot { var engineUp = false, engineHeldBy: String?, mcpAgents = 0 }
enum ConnState { case ok, warn, off, error, unavailable }
struct ConnectionRow {
    let id: String; let title: String; let detail: String; let state: ConnState
    let action: (title: String, run: () -> Void)?
}

final class Box<T> { var v: T; init(_ v: T) { self.v = v } }

extension App {
    /// TCP connect to the engine port, 300 ms cap. Background only.
    static func probeEngine() -> Bool {
        let c = NWConnection(host: "127.0.0.1", port: 7777, using: .tcp)
        let sem = DispatchSemaphore(value: 0), ok = Box(false)
        c.stateUpdateHandler = { s in
            switch s { case .ready: ok.v = true; sem.signal(); case .failed, .cancelled, .waiting: sem.signal(); default: break }
        }
        c.start(queue: DispatchQueue.global(qos: .utility))
        _ = sem.wait(timeout: .now() + 0.3); c.cancel()
        return ok.v
    }
    static func countMCP() -> Int {
        runTool("/bin/ps", ["-axo", "pid=,command="]).split(separator: "\n").filter {
            $0.contains("engine/mcp.ts") && !$0.contains("ps -axo") }.count
    }
    func probeConnections(done: @escaping () -> Void) {
        let eng = engine?.isRunning == true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let up = App.probeEngine()
            let mcp = App.countMCP()
            var held: String?
            if !eng {
                let ls = PortScanner.parse(lsof: runTool("/usr/sbin/lsof", ["-nP", "-iTCP:7777", "-sTCP:LISTEN", "-F", "pcn"]))
                if let l = ls.first { held = "\(l.command) (pid \(l.pid))" }
            }
            DispatchQueue.main.async { self?.connSnap = ConnSnapshot(engineUp: up, engineHeldBy: held, mcpAgents: mcp); done() }
        }
    }
    func mcpConfigJSON() -> String {
        let script = engineDir().appendingPathComponent("mcp.ts").path
        return "{\"mcpServers\":{\"browser\":{\"command\":\"bun\",\"args\":[\"\(script)\"]}}}"
    }
    func connectionRows() -> [ConnectionRow] {
        var rows: [ConnectionRow] = []
        let running = engine?.isRunning == true, s = connSnap
        if running && s.engineUp {
            rows.append(ConnectionRow(id: "engine", title: L("conn.engine"), detail: L("conn.engine_up", ["pid": engine!.processIdentifier]) + (bunMode && tabs.indices.contains(cur) && tab.fellBack ? " · " + L("conn.last_needed_webkit") : ""),
                                      state: bunMode && tabs.indices.contains(cur) && tab.fellBack ? .warn : .ok,
                                      action: (L("conn.stop"), { [weak self] in self?.stopEngine() })))
        } else if running {
            rows.append(ConnectionRow(id: "engine", title: L("conn.engine"), detail: L("conn.engine_noanswer"), state: .warn, action: (L("conn.restart"), { [weak self] in self?.restartEngine() })))
        } else if let h = s.engineHeldBy {
            rows.append(ConnectionRow(id: "engine", title: L("conn.engine"), detail: L("conn.port_busy", ["holder": h]), state: .error, action: (L("conn.start"), { [weak self] in self?.restartEngine() })))
        } else {
            rows.append(ConnectionRow(id: "engine", title: L("conn.engine"), detail: engineExit.map { L("conn.stopped", ["why": $0]) } ?? L("conn.off"), state: .off, action: (L("conn.start"), { [weak self] in self?.restartEngine() })))
        }
        if let p = term.proc, p.isRunning {
            rows.append(ConnectionRow(id: "terminal", title: L("conn.terminal"), detail: L("conn.shell_running", ["pid": p.processIdentifier]), state: .ok, action: (L("conn.restart"), { [weak self] in self?.term.terminate(); self?.term.launch(); self?.refreshChrome() })))
        } else {
            rows.append(ConnectionRow(id: "terminal", title: L("conn.terminal"), detail: term.shown ? L("conn.stopped_plain") : L("conn.not_started"), state: .off, action: (L("conn.start"), { [weak self] in self?.term.launch(); self?.refreshChrome() })))
        }
        rows.append(ConnectionRow(id: "mcp", title: L("conn.mcp"), detail: s.mcpAgents == 0 ? L("conn.mcp_none") : L("conn.mcp_n", ["n": s.mcpAgents]),
                                  state: s.mcpAgents == 0 ? .off : .ok,
                                  action: (L("conn.copy_config"), { [weak self] in
                                      guard let s = self else { return }
                                      NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s.mcpConfigJSON(), forType: .string)
                                      ToastCenter.show(ToastSpec(body: L("toast.mcp_copied"), id: "conn")) })))
        return rows
    }
    var connOKCount: Int { connectionRows().filter { $0.state == .ok }.count }

    @objc func stopEngine() { engine?.terminate(); refreshChrome() }
    func restartEngine() {
        engine?.terminate(); engine = nil; engineExit = nil
        bunMode = true; startEngine(); pollEngine(); refreshChrome()
    }

    // MARK: chips (cheap in-process state only; no polling)
    func refreshChips() {
        let c = statusBar.chips
        guard c.count == 8 else { return }
        refreshUsageChip(c["usage"]!)
        let a = keepAwake
        let awakeText = a.isOn ? (a.remaining ?? L("awake.on")) : L("awake.off")
        c["keepAwake"]!.set(count: nil, text: awakeText,
                            tip: a.isOn ? L("tip.awake_on", ["left": a.remaining.map { L("awake.left", ["t": $0]) } ?? L("tip.awake_on_plain")]) : L("tip.awake_off"),
                            active: a.isOn, badge: false)
        c["keepAwake"]!.icon.image = sym(a.isOn ? "cup.and.saucer.fill" : "cup.and.saucer", 12, .medium, desc: L("chip.keepAwake"))
        c["keepAwake"]!.dotColor = a.isOn ? Theme.ok : Theme.text3

        let known = updateInfos.filter { $0.available }.count
        let v = updateVersions
        c["updates"]!.set(count: known > 0 ? known : nil, text: nil,
                          tip: L("tip.updates", ["bun": v.bun, "app": v.app]), active: updatesPop.open, badge: known > 0)

        c["resources"]!.set(count: nil, text: nil, tip: resSummary.map { L("tip.res_sum", ["sum": $0]) } ?? L("tip.res_idle"), active: resourcesPop.open, badge: false)

        let shell = term.proc?.isRunning == true
        c["terminal"]!.set(count: shell ? 1 : nil, text: nil, tip: L("tip.terminal", ["keys": "\u{2318}J", "state": shell ? L("st.shell_running") : L("st.not_started")]), active: term.shown, badge: false)

        let o = portsOurs.map { $0 } ?? (engine?.isRunning == true ? 1 : 0)
        c["ports"]!.set(count: o, text: nil,
                        tip: L("tip.ports_chip", ["n": o, "other": portsOther.map { L("tip.ports_other", ["n": $0]) } ?? ""]), active: portsPop.open, badge: false)

        c["remote"]!.set(count: nil, text: nil, tip: L("tip.remote"), active: remotePop.open, badge: false)

        let ok = connOKCount
        let rows = connectionRows()
        let desc = rows.map { r -> String in
            switch r.id { case "engine": return L("conn.d_engine", ["state": r.state == .ok ? L("conn.up") : r.state == .error ? L("conn.blocked") : L("conn.off_short")])
            case "terminal": return L("conn.d_terminal", ["state": r.state == .ok ? L("conn.up") : L("conn.off_short")])
            case "mcp": return L("conn.d_mcp", ["n": connSnap.mcpAgents])
            default: return "" } }.filter { !$0.isEmpty }.joined(separator: ", ")
        c["connections"]!.set(count: ok, text: nil, tip: L("tip.conn", ["desc": desc]), active: connectionsPop.open, badge: false)
    }
    // MARK: usage chip: today's page loads, counted from stats.jsonl. Read when the chip is first drawn, on Refresh,
    // after each recorded load and when its popover opens. Never polled. There is no target or budget: the chip shows
    // what was counted.
    /// Today's counts from stats.jsonl, or .failed when the file exists but cannot be read. A missing file is zero.
    func readUsage() -> Usage {
        let p = statsURL.path
        if FileManager.default.fileExists(atPath: p), !FileManager.default.isReadableFile(atPath: p) { return .failed }   // a cheap check: DayStats.today does the counting
        return .today(DayStats.today(from: statsURL, blocked: blockedCounter.today))
    }
    func refreshUsageChip(_ chip: StatusChip) {
        if usage == nil { usage = readUsage() }
        switch usage! {
        case .today(let s):
            chip.set(count: s.loads, text: nil, tip: L("usage.tip"), active: usagePop.open, badge: false)
            chip.icon.image = sym("gauge.with.dots.needle.33percent", 12, .medium, desc: L("chip.usage"))
            chip.dotColor = s.errors > 0 ? Theme.warn : nil
        case .failed:
            chip.set(count: nil, text: "!", tip: L("tip.usage_failed"), active: usagePop.open, badge: true)
            chip.icon.image = sym("exclamationmark.triangle", 12, .medium, desc: L("usage.failed"))
            chip.dotColor = nil
        }
    }
    @objc func refreshUsage() { usage = nil; refreshChips() }
    @objc func toggleUsage() { if let c = statusBar.chips["usage"] { usagePop.toggle(from: c) } }
    var statusChipList: [(String, StatusChip)] { ["usage", "keepAwake", "updates", "resources", "terminal", "ports", "remote", "connections"].compactMap { k in statusBar.chips[k].map { (k, $0) } } }

    func awakeTick() {
        awakeTimer?.invalidate(); awakeTimer = nil
        guard keepAwake.isOn, keepAwake.until != nil else { return }
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.refreshChips() }
        t.tolerance = 5; RunLoop.main.add(t, forMode: .common); awakeTimer = t
    }
    @objc func toggleKeepAwake() { if keepAwake.isOn { keepAwake.stop() } else { keepAwake.start(.untilOff) } }
    @objc func togglePorts() { if let c = statusBar.chips["ports"] { portsPop.toggle(from: c) } }
    @objc func toggleConnections() { if let c = statusBar.chips["connections"] { connectionsPop.toggle(from: c) } }
    @objc func toggleResources() { if let c = statusBar.chips["resources"] { resourcesPop.toggle(from: c) } }
    @objc func toggleRemote() { if let c = statusBar.chips["remote"] { remotePop.toggle(from: c) } }
    @objc func toggleUpdates() { if let c = statusBar.chips["updates"] { updatesPop.toggle(from: c) } }
    func keepAwakeMenu(from chip: StatusChip) {
        let m = NSMenu()
        let off = m.addItem(withTitle: L("awake.off"), action: #selector(awakeOff), keyEquivalent: ""); off.target = self; off.state = keepAwake.isOn ? .off : .on
        for (i, s) in KeepAwake.Span.allCases.enumerated() {
            let it = m.addItem(withTitle: s.title, action: #selector(awakeSpan(_:)), keyEquivalent: ""); it.target = self; it.tag = i
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: chip.bounds.height + 4), in: chip)
    }
    @objc func awakeOff() { keepAwake.stop() }
    @objc func awakeSpan(_ s: NSMenuItem) { keepAwake.start(KeepAwake.Span.allCases[s.tag]) }

    // MARK: discard (WebKit has no discard API: the web view is destroyed and rebuilt on demand)
    @discardableResult func discard(_ t: Tab) -> Bool {
        guard t !== tab, !t.isDiscarded, !t.shown.isEmpty, let w = t.webIfLoaded, !w.isLoading,
              w.cameraCaptureState == .none, w.microphoneCaptureState == .none else { return false }
        t.pending = URL(string: t.shown)
        t.discard()
        reloadSidebar(); refreshChips()
        return true
    }
    func isIdle(_ t: Tab, over s: TimeInterval) -> Bool { t !== tab && !t.pinned && Date().timeIntervalSince(t.lastUsed) > s }
    @discardableResult func discardIdle(olderThan s: TimeInterval = 600) -> Int {
        var n = 0
        for t in tabs where isIdle(t, over: s) && discard(t) { n += 1 }
        return n
    }
}
