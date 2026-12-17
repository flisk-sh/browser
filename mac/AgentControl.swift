import Cocoa
import WebKit
import Darwin

// Agent Control: a local Unix domain socket that lets engine/mcp.ts drive the real pages of the main window.
//
// A process that can write to this socket can read and click inside logged-in pages, so it is OFF by default:
//   - Tools > Agent Control (checkmark, saved in UserDefaults "agentControl") starts and stops it, and
//   - BROWSER_AGENT_CONTROL=1 in the environment turns it on for one run (tests) without saving anything.
// The socket is ~/Library/Application Support/browser/control.sock, mode 0600, in a 0700 directory, and a peer whose uid is
// not ours is dropped. It only ever reaches the main window's tabs: private windows are their own App and are never listed,
// and a tab marked private is refused. While it is off the socket file does not exist and no page script is installed.
//
// Protocol: one JSON object per line in, one JSON object per line out. Requests {op, id?, tab?, ...}:
//   tabs                          -> {ok, tabs:[{id,index,current,url,title,loading,pinned}]}
//   navigate {tab?, url, timeout_ms?}  http(s) only; waits for the load to end -> {ok, url, title, loading}
//   open     {url, timeout_ms?}   new tab in the main window, waits for the load -> {ok, tab, url, title, loading}
//   settle   {tab?, timeout_ms?}  waits for the tab to stop loading
//   eval     {tab?, js}           runs js as an async function body in the page (callAsyncJavaScript), `return` a value -> {ok, result}
// `tab` is a tab id (or unique prefix) from "tabs"; omitted means the current tab.
final class AgentControl {
    static let shared = AgentControl()
    static let defaultsKey = "agentControl"
    static let envKey = "BROWSER_AGENT_CONTROL"

    static var socketURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("browser").appendingPathComponent("control.sock")
    }
    /// The saved choice. The environment flag is read once at launch (startIfRequested), never saved.
    static var savedOn: Bool { UserDefaults.standard.bool(forKey: defaultsKey) }

    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var generation = 0
    private var clients = Set<Int32>()
    /// Tabs opened by open_tab. They are not in the user's tab list or sidebar and live in an off-screen panel (AgentControlOps.swift).
    var agentTabs: [String: AgentTab] = [:]   // main thread only
    private var queueBusy = Set<String>()
    private var queued: [String: [(@escaping () -> Void) -> Void]] = [:]
    var reaper: Timer?
    static var maxTabs: Int = Int(ProcessInfo.processInfo.environment["BROWSER_AGENT_MAX_TABS"] ?? "") ?? 64
    static var idleSeconds: Double = Double(ProcessInfo.processInfo.environment["BROWSER_AGENT_IDLE_SEC"] ?? "") ?? 600
    var isOn: Bool { lock.lock(); defer { lock.unlock() }; return listenFD >= 0 }

    /// The main window's App. Private windows have their own App instances and are never reachable from here.
    static var mainApp: App? { NSApp.delegate as? App }

    // MARK: switch

    /// Called once after the main window exists.
    func startIfRequested() {
        if AgentControl.savedOn || ProcessInfo.processInfo.environment[AgentControl.envKey] == "1" { start() }
    }

    func setEnabled(_ on: Bool, persist: Bool) {
        if persist { UserDefaults.standard.set(on, forKey: AgentControl.defaultsKey) }
        if on { start() } else { stop() }
    }

    static func install(in u: WKUserContentController) {
        u.addUserScript(WKUserScript(source: AgentControlJS.helpers, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    private func start() {
        guard !isOn, let app = AgentControl.mainApp, !app.isPrivate else { return }
        let url = AgentControl.socketURL, path = url.path
        guard path.utf8.count < 100 else { NSLog("agent control: socket path too long"); return }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(dir.path, 0o700)
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutablePointer(to: &addr.sun_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: 104) { p in _ = path.withCString { strncpy(p, $0, 103) } }
        }
        let old = umask(0o177)   // the socket is created 0600
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(old)
        guard bound == 0, listen(fd, 1024) == 0 else { close(fd); unlink(path); NSLog("agent control: cannot listen"); return }
        chmod(path, 0o600)
        lock.lock(); listenFD = fd; generation += 1; let gen = generation; lock.unlock()
        AgentControl.install(in: app.config.userContentController)   // pages loaded from now on record console and network
        DispatchQueue.main.async {   // an agent must not read a password that autofill already put in a page
            for t in app.tabs { t.webIfLoaded?.evaluateJavaScript("document.querySelectorAll('input[type=password]').forEach(i => i.value = '')", completionHandler: nil) }
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in self?.acceptLoop(fd, gen) }
        DispatchQueue.main.async { [self] in startReaper() }
    }

    private func stop() {
        lock.lock()
        let fd = listenFD; listenFD = -1; generation += 1
        let open = clients; clients = []
        lock.unlock()
        guard fd >= 0 else { return }
        DispatchQueue.main.async { [self] in closeAllAgentTabs() }
        open.forEach { shutdown($0, SHUT_RDWR) }
        close(fd)
        unlink(AgentControl.socketURL.path)
        if let app = AgentControl.mainApp {   // take the helper script out again: the other scripts stay
            let u = app.config.userContentController
            u.removeAllUserScripts()
            u.addUserScript(TrackerCounter.script(domains: App.trackerDomains))
            u.addUserScript(MobileShim.script())
            u.addUserScript(Passkeys.script())
            u.addUserScript(Autofill.script())
            u.addUserScript(FixInCode.userScript())
            // anything an agent planted in an open page (a listener on a password field) goes with the page
            DispatchQueue.main.async { app.tabs.forEach { $0.webIfLoaded?.reload() } }
        }
    }

    // MARK: server

    private func acceptLoop(_ fd: Int32, _ gen: Int) {
        while true {
            lock.lock(); let live = generation == gen; lock.unlock()
            if !live { return }
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&p, 1, 250) <= 0 { continue }
            let c = accept(fd, nil, nil)
            if c < 0 { continue }
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(c, &uid, &gid) == 0, uid == getuid() else { close(c); continue }
            lock.lock(); clients.insert(c); lock.unlock()
            DispatchQueue.global(qos: .utility).async { [weak self] in self?.serve(c) }
        }
    }

    private func serve(_ c: Int32) {
        var buf = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        outer: while true {
            let n = read(c, &chunk, chunk.count)
            if n <= 0 { break }
            buf.append(chunk, count: n)
            if buf.count > 8_000_000 { break }   // no request is that large
            while let nl = buf.firstIndex(of: 10) {
                let line = buf.subdata(in: buf.startIndex..<nl)
                buf.removeSubrange(buf.startIndex...nl)
                if line.isEmpty { continue }
                var reply: [String: Any] = ["ok": false, "error": "bad request"]
                if let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] {
                    let sema = DispatchSemaphore(value: 0)
                    var got: [String: Any]?
                    DispatchQueue.main.async {
                        AgentControl.perform(o) { r in got = r; sema.signal() }
                    }
                    if sema.wait(timeout: .now() + 75) == .timedOut { reply = ["ok": false, "error": "timed out waiting for the page"] }
                    else if let g = got { reply = g }
                    if let id = o["id"] { reply["id"] = id }
                }
                guard var out = try? JSONSerialization.data(withJSONObject: reply, options: [.fragmentsAllowed]) else { break outer }
                out.append(10)
                var sent = 0
                while sent < out.count {
                    let w = out.withUnsafeBytes { write(c, $0.baseAddress! + sent, out.count - sent) }
                    if w <= 0 { break outer }
                    sent += w
                }
            }
        }
        lock.lock(); clients.remove(c); lock.unlock()
        close(c)
    }

    // MARK: per-key serial queue (main thread): ops on one tab run one at a time, in order; different tabs run in parallel

    func enqueue(_ key: String, _ job: @escaping (@escaping () -> Void) -> Void) {
        queued[key, default: []].append(job); pump(key)
    }
    private func pump(_ key: String) {
        guard !queueBusy.contains(key), var q = queued[key], !q.isEmpty else { return }
        let job = q.removeFirst(); queued[key] = q.isEmpty ? nil : q
        queueBusy.insert(key)
        var finished = false
        job { [self] in
            guard !finished else { return }
            finished = true; queueBusy.remove(key); pump(key)
        }
    }

    // MARK: ops (main thread)

    static func fail(_ msg: String) -> [String: Any] { ["ok": false, "error": msg] }

    static func resolveTab(_ app: App, _ id: String?) -> (Tab?, String?) {
        if app.isPrivate { return (nil, "Agent Control does not work in private windows") }
        guard !app.tabs.isEmpty else { return (nil, "no tabs") }
        let t: Tab
        if let id = id, !id.isEmpty {
            let q = id.lowercased()
            let m = (app.tabs + shared.agentTabs.values.map { $0.tab }).filter { $0.id.uuidString.lowercased().hasPrefix(q) }
            if m.count > 1 { return (nil, "tab id \(id) is ambiguous") }
            guard let f = m.first else { return (nil, "unknown tab \(id); use list_tabs") }
            t = f
        } else {
            guard app.tabs.indices.contains(app.cur) else { return (nil, "no current tab") }
            t = app.tabs[app.cur]
        }
        if t.isPrivate { return (nil, "Agent Control does not work in private windows") }
        return (t, nil)
    }

    static func url(of t: Tab, _ app: App) -> String { t.webIfLoaded?.url?.absoluteString ?? app.tabURL(t) }

    /// Entry for every request: tab ops queue per tab (race-free, in order), app ops queue together, open_tab and tabs run at once.
    static func perform(_ o: [String: Any], _ done: @escaping ([String: Any]) -> Void) {
        guard let app = mainApp, shared.isOn else { return done(fail("Agent Control is off")) }
        let op = o["op"] as? String ?? ""
        if ["tabs", "open", "open_tab"].contains(op) { return performCore(o, done) }
        let key: String
        if ["app_state", "list_controls", "press_control", "menu", "select_pins", "click_pin", "click_row", "context_menu", "click_nav", "type_keys"].contains(op) { key = "app" }
        else {
            let (t, err) = resolveTab(app, o["tab"] as? String)
            guard let tab = t else { return done(fail(err ?? "no tab")) }
            key = tab.id.uuidString
            shared.agentTabs.values.first { $0.tab === tab }?.lastUsed = Date()
        }
        shared.enqueue(key) { fin in performCore(o) { r in fin(); done(r) } }
    }

    static func performCore(_ o: [String: Any], _ done: @escaping ([String: Any]) -> Void) {
        guard let app = mainApp, shared.isOn else { return done(fail("Agent Control is off")) }
        let op = o["op"] as? String ?? ""
        if op == "tabs" {
            let rows: [[String: Any]] = app.tabs.enumerated().filter { !$0.element.isPrivate }.map { i, t in
                ["id": String(t.id.uuidString.lowercased().prefix(8)), "index": i, "current": i == app.cur, "url": url(of: t, app),
                 "title": t.title, "loading": t.webIfLoaded?.isLoading ?? false, "pinned": t.pinned, "loaded": t.webIfLoaded != nil && t.pending == nil]
            }
            var agent: [[String: Any]] = []
            for a in shared.agentTabs.values {
                let w = a.tab.webIfLoaded
                var row: [String: Any] = ["id": a.id, "index": -1, "current": false, "url": url(of: a.tab, app), "title": w?.title ?? ""]
                row["loading"] = w?.isLoading ?? false; row["pinned"] = false; row["loaded"] = true
                row["agent"] = true; row["isolated"] = a.isolated
                agent.append(row)
            }
            return done(["ok": true, "tabs": rows + agent])
        }
        let openTimeout = min(max((o["timeout_ms"] as? Double) ?? 15000, 100), 60000) / 1000
        if op == "open" {
            guard !app.isPrivate, let s = o["url"] as? String, let u = URL(string: s), ["http", "https"].contains(u.scheme?.lowercased() ?? ""), u.host != nil else {
                return done(fail("url must be an absolute http(s) URL"))
            }
            app.addTab(url: u)
            let t = app.tab
            return waitLoaded(t, app, timeout: openTimeout, grace: 0.3, done)
        }
        if performAppOp(op, o, app, done) { return }
        let (tabOpt, err) = resolveTab(app, o["tab"] as? String)
        guard let t = tabOpt else { return done(fail(err ?? "no tab")) }
        let timeout = min(max((o["timeout_ms"] as? Double) ?? 15000, 100), 60000) / 1000

        switch op {
        case "navigate":
            guard let s = o["url"] as? String, let u = URL(string: s), ["http", "https"].contains(u.scheme?.lowercased() ?? ""), u.host != nil else {
                return done(fail("url must be an absolute http(s) URL"))
            }
            if shared.agentTabs.values.contains(where: { $0.tab === t }) { t.web.load(URLRequest(url: u)) }
            else {
                if let i = app.tabs.firstIndex(where: { $0 === t }), i != app.cur { app.show(i) }
                app.load(u)
            }
            waitLoaded(t, app, timeout: timeout, grace: 0.3, done)
        case "settle":
            waitLoaded(t, app, timeout: timeout, grace: 0.3, done)   // a click's navigation starts a moment later
        case "eval":
            guard let js = o["js"] as? String, !js.isEmpty else { return done(fail("js is empty")) }
            guard t.pending == nil, let w = t.webIfLoaded else { return done(fail("tab is not loaded yet; navigate it or select it first")) }
            ensureHelpers(w) {
                w.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { r in
                    switch r {
                    case .success(let v):
                        if v is NSNull { return done(["ok": true, "result": NSNull()]) }
                        if JSONSerialization.isValidJSONObject(["v": v]) { done(["ok": true, "result": v]) }
                        else { done(["ok": true, "result": String(describing: v)]) }
                    case .failure(let e):
                        let ns = e as NSError
                        let m = (ns.userInfo["WKJavaScriptExceptionMessage"] as? String) ?? ns.localizedDescription
                        done(["ok": false, "error": m, "navigated": ns.domain == "WKErrorDomain" && ns.code == 4 || m.lowercased().contains("navigat")])
                    }
                }
            }
        default:
            done(fail("unknown op \(op)"))
        }
    }

    static func ensureHelpers(_ w: WKWebView, _ then: @escaping () -> Void) {
        w.evaluateJavaScript("!!window.__fb") { v, _ in
            if (v as? Bool) == true { return then() }
            w.evaluateJavaScript(AgentControlJS.helpers) { _, _ in then() }
        }
    }

    static func waitLoaded(_ t: Tab, _ app: App, timeout: TimeInterval, grace: TimeInterval, _ done: @escaping ([String: Any]) -> Void) {
        let start = Date()
        func tick() {
            let loading = t.webIfLoaded?.isLoading ?? false
            if (!loading && Date().timeIntervalSince(start) >= grace) || Date().timeIntervalSince(start) >= timeout {
                done(["ok": true, "tab": String(t.id.uuidString.lowercased().prefix(8)), "url": url(of: t, app), "title": t.webIfLoaded?.title ?? t.title, "loading": loading])
            } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: tick) }
        }
        tick()
    }

    // MARK: client (self-test only)

    /// Sends one request over the socket and returns the reply. Blocks: call it off the main thread, which serves the op.
    static func call(_ req: [String: Any], timeout: TimeInterval = 20) -> [String: Any]? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutablePointer(to: &addr.sun_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: 104) { p in _ = socketURL.path.withCString { strncpy(p, $0, 103) } }
        }
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0, var data = try? JSONSerialization.data(withJSONObject: req) else { return nil }
        data.append(10)
        _ = data.withUnsafeBytes { write(fd, $0.baseAddress!, data.count) }
        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var buf = Data(), chunk = [UInt8](repeating: 0, count: 65536)
        while !buf.contains(10) {
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            buf.append(chunk, count: n)
        }
        guard let nl = buf.firstIndex(of: 10) else { return nil }
        return (try? JSONSerialization.jsonObject(with: buf.subdata(in: buf.startIndex..<nl))) as? [String: Any]
    }
}

// MARK: menu

extension App {
    @objc func toggleAgentControl() {
        guard !isPrivate else { return }
        let on = !AgentControl.shared.isOn
        AgentControl.shared.setEnabled(on, persist: true)
        ToastCenter.show(ToastSpec(body: L(on ? "toast.agent_control.on" : "toast.agent_control.off"), id: "agentcontrol"))
        buildMenu()
    }
}

// MARK: asking the user (flisk-browser://agent-control?enable=1)

extension AgentControl {
    /// Set to a future date after "Don't allow": further requests are ignored until then.
    static var denyUntil = Date.distantPast
    static var asking = false
    static weak var currentAlert: NSAlert?

    /// A cold launch by the URL has no window yet: wait for the first tab (up to 30 s), then ask.
    static func requestEnableWhenReady(tries: Int = 0) {
        if let a = mainApp, a.window != nil, !a.tabs.isEmpty { return requestEnable() }
        if tries < 60 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { requestEnableWhenReady(tries: tries + 1) } }
    }

    /// Shows ONE confirmation sheet on the main window. The URL never enables anything: only a click on Allow does.
    /// Ignored while a sheet is up, for 10 min after "Don't allow", and when it is already on.
    static func requestEnable() {
        guard let app = mainApp, !app.isPrivate, !shared.isOn, !asking, Date() >= denyUntil, let win = app.window else { return }
        asking = true
        let a = NSAlert()
        a.messageText = L("agent.allow.title")
        a.informativeText = L("agent.allow.body")
        a.addButton(withTitle: L("agent.allow.always"))
        a.addButton(withTitle: L("agent.allow.session"))
        a.addButton(withTitle: L("agent.allow.deny"))
        a.buttons[0].keyEquivalent = ""       // Return selects "Don't allow", not "Allow always"
        a.buttons[2].keyEquivalent = "\r"
        currentAlert = a
        NSApp.activate(ignoringOtherApps: true)
        a.beginSheetModal(for: win) { r in
            asking = false
            switch r {
            case .alertFirstButtonReturn: shared.setEnabled(true, persist: true)
            case .alertSecondButtonReturn: shared.setEnabled(true, persist: false)
            default: denyUntil = Date().addingTimeInterval(600)
            }
            app.buildMenu()
        }
    }
}
