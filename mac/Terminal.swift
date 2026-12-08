import Cocoa
import WebKit

// Bottom terminal pane (cmd+J). The shell runs in engine/term.ts; there is NO listening port:
// Swift relays base64 NDJSON over the child's stdin/stdout to xterm.js in a private WKWebView.
// That web view has its own non-persistent data store, no tracker rules, a single script handler,
// and refuses every navigation except its own local page, so no tab page can ever reach the shell.

/// engine/ next to the repo, found from the real executable path (argv[0] can be a bare name or a relative path).
func engineDir() -> URL {
    let exe = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath()
    return exe.deletingLastPathComponent().appendingPathComponent("../../../../../engine").standardized
}

final class TermWebView: WKWebView {
    weak var pane: TerminalPane?
    // Edit > Paste sends the clipboard to the shell directly, as keystrokes, rather than relying on the page's paste path.
    @objc func paste(_ sender: Any?) {
        guard let s = NSPasteboard.general.string(forType: .string), !s.isEmpty else { return }
        // Paste goes through xterm's own paste(), which wraps the text in bracketed-paste markers only when the shell asked for them
        // (so a shell that has not enabled it shows no stray escape codes) and normalises newlines. ESC is dropped first so the
        // text cannot end a bracketed paste early.
        let clean = s.replacingOccurrences(of: "\u{1b}", with: "")
        guard let d = try? JSONSerialization.data(withJSONObject: [clean]), let arr = String(data: d, encoding: .utf8) else { return }
        evaluateJavaScript("window.__term&&window.__term.paste(\(arr)[0])")
    }
    // xterm keeps its selection internally, so route Edit > Copy through the page.
    @objc func copy(_ sender: Any?) {
        evaluateJavaScript("window.__term && window.__term.sel()") { r, _ in
            if let s = r as? String, !s.isEmpty { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }
        }
    }
}

final class TerminalPane: NSView, WKScriptMessageHandler, WKNavigationDelegate {
    static let minH: CGFloat = 120, defaultH: CGFloat = 260, gap: CGFloat = 8
    weak var app: App?
    let web: TermWebView
    let card = Surface()
    let grip = NSView()
    enum Dock { case bottom, left }
    var dock = Dock.bottom
    var sizeC: NSLayoutConstraint!
    var cardTopC: NSLayoutConstraint!, cardTrailC: NSLayoutConstraint!
    var paneH: CGFloat
    var paneW: CGFloat = 460
    var curSize: CGFloat { dock == .bottom ? paneH : paneW }
    var shown = false
    var proc: Process?
    var stdin: FileHandle?
    var pageReady = false
    /// A line to type into a fresh shell once the page reports ready (see typeWhenReady).
    var whenReady: String?
    var pending = Data()
    /// Page JavaScript (shell output) produced before the page reports ready; run in order once it does (see runJS).
    var queuedJS: [String] = []
    /// The terminal page loads once per app run; later shells reuse it (see loadPage).
    var pageLoaded = false
    let pageURL: URL
    /// Shown in place of the shell when Bun is missing or the shell cannot start. Selectable, so the install command can be copied.
    let problem = NSTextField(wrappingLabelWithString: "")
    static let bunInstall = "curl -fsSL https://bun.sh/install | bash"
    /// Test seams: `testNoBun` makes Bun look missing; `sentHook` receives each message instead of the shell.
    static var testNoBun = false
    static var sentHook: (([String: Any]) -> Void)?

    init(app: App) {
        self.app = app
        let h = UserDefaults.standard.double(forKey: "termHeight")
        paneH = h >= TerminalPane.minH ? CGFloat(h) : TerminalPane.defaultH
        let w = UserDefaults.standard.double(forKey: "termWidth")
        if w >= 240 { paneW = CGFloat(w) }
        let base = engineDir()
        pageURL = base.appendingPathComponent("vendor/term.html")
        let cfg = WKWebViewConfiguration()           // private: never shares the tabs' configuration
        cfg.websiteDataStore = .nonPersistent()
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = false
        web = TermWebView(frame: .zero, configuration: cfg)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        cfg.userContentController.add(self, name: "term")
        web.navigationDelegate = self
        web.translatesAutoresizingMaskIntoConstraints = false
        web.setValue(false, forKey: "drawsBackground")
        web.pane = self
        problem.translatesAutoresizingMaskIntoConstraints = false
        problem.isSelectable = true; problem.isHidden = true
        problem.font = .monospacedSystemFont(ofSize: 12, weight: .regular); problem.textColor = NSColor(white: 0.85, alpha: 1)
        card.addSubview(problem)
        NSLayoutConstraint.activate([
            problem.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            problem.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            problem.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
        ])
        card.fill = NSColor(srgbRed: 0x14/255.0, green: 0x14/255.0, blue: 0x14/255.0, alpha: 1)
        card.stroke = Theme.hairline; card.radius = 10; card.clips = true
        addSubview(card); card.addSubview(web)
        grip.translatesAutoresizingMaskIntoConstraints = false; grip.wantsLayer = true
        card.addSubview(grip)
        sizeC = heightAnchor.constraint(equalToConstant: 0)
        cardTopC = card.topAnchor.constraint(equalTo: topAnchor, constant: TerminalPane.gap)
        cardTrailC = card.trailingAnchor.constraint(equalTo: trailingAnchor)
        NSLayoutConstraint.activate([
            sizeC, cardTopC, cardTrailC,
            card.leadingAnchor.constraint(equalTo: leadingAnchor), card.bottomAnchor.constraint(equalTo: bottomAnchor),
            web.leadingAnchor.constraint(equalTo: card.leadingAnchor), web.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            web.topAnchor.constraint(equalTo: card.topAnchor), web.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            grip.leadingAnchor.constraint(equalTo: card.leadingAnchor), grip.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            grip.topAnchor.constraint(equalTo: card.topAnchor), grip.heightAnchor.constraint(equalToConstant: 6),
        ])
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Bottom dock (default) or left dock (layout E). Keeps the shown/hidden state.
    func setDock(_ d: Dock) {
        if d == dock { return }
        dock = d
        sizeC.isActive = false
        sizeC = d == .bottom ? heightAnchor.constraint(equalToConstant: 0) : widthAnchor.constraint(equalToConstant: 0)
        sizeC.constant = shown ? curSize + TerminalPane.gap : 0
        sizeC.isActive = true
        cardTopC.constant = d == .bottom ? TerminalPane.gap : 0
        cardTrailC.constant = d == .bottom ? 0 : -TerminalPane.gap
        window?.invalidateCursorRects(for: self)
    }
    var isFocused: Bool { guard let r = window?.firstResponder as? NSView else { return false }; return r.isDescendant(of: web) }
    func setVisible(_ v: Bool) { if v && !shown { show() } else if !v && shown { hide() } }

    // MARK: show / hide
    func toggle() {
        if !shown { show() }
        else if let w = window, w.firstResponder is NSView, !((w.firstResponder as? NSView)?.isDescendant(of: web) ?? false) { focus() }
        else { hide() }
    }
    func show() {
        // The shell starts on the next turn, so the pane is laid out and animated before the process spawn and page load.
        if proc == nil { DispatchQueue.main.async { [weak self] in if let s = self, s.proc == nil { s.launch() } } }
        shown = true; isHidden = false
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.18; c.allowsImplicitAnimation = true
            sizeC.animator().constant = curSize + TerminalPane.gap
            window?.contentView?.layoutSubtreeIfNeeded()
        } completionHandler: { [weak self] in self?.focus() }
    }
    func hide() {
        shown = false
        if let w = window, let r = w.firstResponder as? NSView, r.isDescendant(of: web), let a = app, a.tabs.indices.contains(a.cur) { w.makeFirstResponder(a.tab.web) }
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.15
            sizeC.animator().constant = 0
        }, completionHandler: { [weak self] in if self?.shown == false { self?.isHidden = true } })
    }
    func focus() { window?.makeFirstResponder(web); web.evaluateJavaScript("window.__term && window.__term.focus()") }

    // MARK: resize by dragging the top edge
    override func resetCursorRects() {
        if dock == .bottom { addCursorRect(NSRect(x: 0, y: bounds.height - TerminalPane.gap - 6, width: bounds.width, height: 10), cursor: .resizeUpDown) }
        else { addCursorRect(NSRect(x: bounds.width - TerminalPane.gap - 5, y: 0, width: 10, height: bounds.height), cursor: .resizeLeftRight) }
    }
    override func hitTest(_ p: NSPoint) -> NSView? {
        let local = convert(p, from: superview)
        if shown {
            if dock == .bottom, local.y >= bounds.height - TerminalPane.gap - 4, local.y <= bounds.height - TerminalPane.gap + 4 { return self }
            if dock == .left, abs(local.x - (bounds.width - TerminalPane.gap)) <= 5 { return self }
        }
        return super.hitTest(p)
    }
    override func mouseDragged(with e: NSEvent) {
        guard let s = superview else { return }
        if dock == .bottom {
            let maxH = max(TerminalPane.minH, s.bounds.height - 260)
            paneH = min(maxH, max(TerminalPane.minH, paneH - e.deltaY))
        } else {
            paneW = min(max(300, s.bounds.width - 620), max(240, paneW + e.deltaX))
        }
        sizeC.constant = curSize + TerminalPane.gap
    }
    override func mouseUp(with e: NSEvent) { UserDefaults.standard.set(Double(paneH), forKey: "termHeight"); UserDefaults.standard.set(Double(paneW), forKey: "termWidth") }

    // MARK: engine/term.ts process
    /// Starts engine/term.ts under Bun. Returns false, with the reason shown in the pane, when Bun is missing or will not start.
    @discardableResult
    func launch() -> Bool {
        guard let bun = TerminalPane.bunPath() else {
            showProblem(L("term.no_bun", ["cmd": TerminalPane.bunInstall])); return false
        }
        let script = engineDir().appendingPathComponent("term.ts").path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bun)
        p.arguments = [script]
        var env = ProcessInfo.processInfo.environment
        for k in ["BENCH", "BROWSER_DEMO", "PLUS_SNAP"] { env.removeValue(forKey: k) }
        p.environment = env
        let inP = Pipe(), outP = Pipe()
        p.standardInput = inP; p.standardOutput = outP; p.standardError = FileHandle.nullDevice
        stdin = inP.fileHandleForWriting
        outP.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.consume(d) }
        }
        p.terminationHandler = { [weak self] _ in DispatchQueue.main.async {
            self?.proc = nil; self?.stdin = nil
            let msg = (try? String(data: JSONSerialization.data(withJSONObject: [L("term.stopped")]), encoding: .utf8)).flatMap { $0 }.map { String($0.dropFirst().dropLast()) } ?? "\"\""
            self?.runJS("window.__term && window.__term.exit(\(msg))")
        } }
        do { try p.run(); proc = p } catch {
            outP.fileHandleForReading.readabilityHandler = nil
            stdin = nil
            showProblem(L("term.failed", ["error": error.localizedDescription])); return false
        }
        showShell()
        loadPage()
        flushWhenReady()   // the line typed for a new shell goes to the pty now; the shell echoes and runs it when it starts
        return true
    }

    /// Startup: starts the shell engine and loads the page before the first New Agent or cmd+J, so neither waits for them.
    /// Does nothing without Bun (the pane then shows its reason when opened).
    func warm() {
        guard proc == nil, TerminalPane.bunPath() != nil else { return }
        launch()
    }
    /// Loads the terminal page once: the WebKit content process and xterm.js. Later launches reuse the loaded page.
    func loadPage() {
        guard !pageLoaded else { return }
        pageLoaded = true
        web.loadFileURL(pageURL, allowingReadAccessTo: pageURL.deletingLastPathComponent())
    }
    /// Runs page JavaScript now, or queues it until the page reports ready (a warmed shell can print before the page is up).
    func runJS(_ js: String) {
        if pageReady { web.evaluateJavaScript(js) } else { queuedJS.append(js); if queuedJS.count > 5000 { queuedJS.removeFirst(1000) } }   // bounded: a page that never reports ready must not grow this forever
    }

    /// Bun runs the shell. Looked for where the agent launcher looks (PATH and the usual install folders). nil when there is none.
    /// The last hit is cached; a cached path that has gone is searched again.
    static var bunFound: String?
    static func bunPath() -> String? {
        if testNoBun { return nil }
        if let b = bunFound, FileManager.default.isExecutableFile(atPath: b) { return b }
        bunFound = Harness.searchDirs.map { $0 + "/bun" }.first { FileManager.default.isExecutableFile(atPath: $0) }
        return bunFound
    }
    /// Types a line into the shell when the page reports ready. A 3s fallback types it anyway, so it never waits forever.
    func typeWhenReady(_ s: String) {
        whenReady = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.flushWhenReady() }
    }
    func flushWhenReady() {
        guard let s = whenReady else { return }
        whenReady = nil
        send(["t": "in", "d": Data(s.utf8).base64EncodedString()])
    }
    func showProblem(_ text: String) { problem.stringValue = text; problem.isHidden = false; web.isHidden = true }
    func showShell() { problem.isHidden = true; web.isHidden = false }
    /// Types text into the shell, as the page does for keystrokes (base64 on the wire).
    func sendText(_ s: String) { send(["t": "in", "d": Data(s.utf8).base64EncodedString()]) }
    func consume(_ d: Data) {
        pending.append(d)
        while let i = pending.firstIndex(of: 10) {
            let line = pending.subdata(in: pending.startIndex..<i); pending.removeSubrange(pending.startIndex...i)
            guard let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let t = m["t"] as? String else { continue }
            if t == "out", let b = m["d"] as? String, b.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+/=".contains($0)) }) {
                runJS("window.__term&&window.__term.out('\(b)')")
            } else if t == "exit" {
                let c = (m["code"] as? Int) ?? 0
                runJS("window.__term&&window.__term.exit(\(c))")
            }
        }
    }
    func send(_ o: [String: Any]) {
        if let hook = TerminalPane.sentHook { hook(o); return }
        guard let h = stdin, var d = try? JSONSerialization.data(withJSONObject: o) else { return }
        d.append(10); try? h.write(contentsOf: d)
    }
    func terminate() { stdin = nil; proc?.terminate(); proc = nil }

    // MARK: WKScriptMessageHandler (only our page can post; validated)
    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
        guard m.frameInfo.isMainFrame, m.frameInfo.request.url == pageURL, let b = m.body as? [String: Any], let t = b["t"] as? String else { return }
        switch t {
        case "in": if let d = b["d"] as? String, d.count < 262144 { send(["t": "in", "d": d]) }
        case "resize": if let c = b["cols"] as? Int, let r = b["rows"] as? Int { send(["t": "resize", "cols": c, "rows": r]) }
        case "open": if let s = b["url"] as? String, let u = URL(string: s), ["http", "https"].contains(u.scheme ?? "") { app?.addTab(url: u) }
        case "ready":
            pageReady = true
            let queued = queuedJS; queuedJS = []
            queued.forEach { web.evaluateJavaScript($0) }
            flushWhenReady(); if shown { focus() }
        default: break
        }
    }
    // Refuse everything except our own page: a printed link can never navigate the pane.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(a.request.url == pageURL ? .allow : .cancel)
    }
}
