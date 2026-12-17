import Cocoa
import WebKit

// Control's panel: the waveform button in the toolbar opens it over the page. Hold the microphone (or Control+Option+Space)
// and talk, or type. Simple commands ("scroll down", "click Archive", "open github.com") never use an AI and nothing leaves
// the Mac. For everything else the person picks an AI in the panel's menu; only then is the open page sent to it, as text.
// No AI is chosen until the person does that, and a private window never uses one.

// MARK: which AI

enum ControlAI: String, CaseIterable {
    case off, flisk, claude, ollama
    static let aiKey = "control.ai", ollamaKey = "control.ollamaModel"
    static let claudeModel = "claude-haiku-5-5"

    static var chosen: ControlAI {
        get { ControlAI(rawValue: UserDefaults.standard.string(forKey: aiKey) ?? "") ?? .off }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: aiKey) }
    }
    var title: String { L("control.ai_\(rawValue)") }

    /// The same files the Flisk Control app uses, so a key added in one is there in the other. Folder 0700, files 0600.
    private static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".flisk-control")
    private var keyFile: URL? {
        switch self { case .flisk: return ControlAI.dir.appendingPathComponent("key"); case .claude: return ControlAI.dir.appendingPathComponent("claude-key"); default: return nil }
    }
    /// What the person saved: a key, or the model name for Ollama.
    var secret: String {
        if self == .ollama { return UserDefaults.standard.string(forKey: ControlAI.ollamaKey) ?? "" }
        return keyFile.flatMap { try? String(contentsOf: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    func save(_ value: String) -> Bool {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = keyFile else { UserDefaults.standard.set(v, forKey: ControlAI.ollamaKey); return true }
        try? FileManager.default.createDirectory(at: ControlAI.dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = Darwin.open(u.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        fchmod(fd, 0o600)
        return Array(v.utf8).withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) } == v.utf8.count
    }
    var config: ControlModelConfig? {
        let s = secret
        guard self != .off, !s.isEmpty else { return nil }
        switch self {
        case .off: return nil
        case .flisk: return ControlModelConfig(baseURL: ControlModelConfig.fliskBaseURL, model: ControlModelConfig.fliskModel, key: s)
        case .claude: return ControlModelConfig(baseURL: URL(string: "https://api.anthropic.com")!, model: ControlAI.claudeModel, key: s)
        case .ollama:   // always this Mac; BROWSER_CONTROL_OLLAMA_PORT is for tests and for an Ollama on another port
            let port = Int(ProcessInfo.processInfo.environment["BROWSER_CONTROL_OLLAMA_PORT"] ?? "") ?? 11434
            return ControlModelConfig(baseURL: URL(string: "http://127.0.0.1:\(port)") ?? URL(string: "http://127.0.0.1:11434")!, model: s, key: "")
        }
    }
}

/// Stands in when no AI may be used: says why, sends nothing.
struct ControlNoAI: ControlPlanner {
    let why: String
    func next(request: String, screen: ControlScreen, history: [ControlStep]) async throws -> [ControlAction] { throw ControlError(why) }
}

// MARK: microphone button: hold it and talk, or click once to start and once to stop

final class ControlMic: Surface {
    var onDown: (() -> Void)?, onUp: (() -> Void)?
    private let icon = NSImageView()
    private var downAt = Date.distantPast
    private(set) var live = false
    override init() {
        super.init()
        radius = 18
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 36), heightAnchor.constraint(equalToConstant: 36),
                                     icon.centerXAnchor.constraint(equalTo: centerXAnchor), icon.centerYAnchor.constraint(equalTo: centerYAnchor)])
        setAccessibilityElement(true); setAccessibilityRole(.button)
        LocalizedTip.bind(self, "control.mic")
        set(live: false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ p: NSPoint) -> NSView? { super.hitTest(p) == nil ? nil : self }
    func set(live on: Bool) {
        live = on
        fill = on ? Theme.bad : Theme.ok
        icon.image = sym(on ? "waveform" : "mic.fill", 15, .semibold); icon.contentTintColor = .white
    }
    override func mouseDown(with e: NSEvent) {
        if live { onUp?(); downAt = .distantPast; return }
        downAt = Date(); onDown?()
    }
    override func mouseUp(with e: NSEvent) { if live, Date().timeIntervalSince(downAt) > 0.35, downAt != .distantPast { onUp?() } }
    override func accessibilityPerformPress() -> Bool { if live { onUp?() } else { onDown?() }; return true }
}

// MARK: panel

/// Says when it gets the keyboard. The shared text editor takes over right after that, before it knows which field it works for.
final class ControlField: NSTextField {
    var onFocus: (() -> Void)?
    override func becomeFirstResponder() -> Bool { let ok = super.becomeFirstResponder(); if ok { onFocus?() }; return ok }
}

final class ControlPanel: Surface, NSTextFieldDelegate {
    private weak var app: App?
    let field = ControlField()
    let mic = ControlMic()
    let question = label("", size: 13, weight: .semibold)
    let yes = pill(L("control.yes"), height: 28, size: 13, radius: 8)
    let no = HoverButton(frame: .zero)
    private let stop = HoverButton(symbol: "stop.fill", key: "control.stop", size: 12, box: 28)
    private let log = NSStackView(), askRow = NSStackView()
    private lazy var voice = ControlVoice(locale: ControlPanel.voiceLocale)
    private var task: Task<Void, Never>?
    private var answer: ((Bool) -> Void)?
    private var keys: Any?, focusWatch: NSKeyValueObservation?, hadFocus = false
    private var planned = false   // this request went to an AI
    private var talkKeyDown = false, startingVoice = false, wantsVoice = false
    private(set) var lines: [String] = []
    var isRunning: Bool { task != nil }
    var isAsking: Bool { answer != nil }
    /// Self-test only: a planner in place of the person's AI.
    static var testPlanner: ControlPlanner?

    private static var voiceLocale: Locale {
        let l = Locale.current
        return ControlVoice.hears(l) ? l : Locale(identifier: "en_US")
    }

    init(app: App) {
        self.app = app
        super.init()
        fill = Theme.cardBG; stroke = Theme.cardBorder; radius = 16; drop = (0.3, 20, -6)
        isHidden = true

        let mark = NSImageView(image: sym("waveform", 14, .semibold) ?? NSImage()); mark.contentTintColor = Theme.ok
        let title = label("", size: 13, weight: .semibold); LocalizedTip.text(title, "control.title")
        let gear = HoverButton(symbol: "gearshape", key: "control.settings", size: 12, box: 24)
        gear.onClick = { [weak self, weak gear] in if let g = gear { self?.menu().popUp(positioning: nil, at: NSPoint(x: 0, y: g.bounds.height + 4), in: g) } }
        let close = HoverButton(symbol: "xmark", key: "control.close", size: 11, weight: .semibold, box: 24)
        close.onClick = { [weak self] in self?.hide() }
        let gap = NSView(); gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let head = NSStackView(views: [mark, title, gap, gear, close]); head.spacing = 6

        log.orientation = .vertical; log.alignment = .leading; log.spacing = 4

        question.lineBreakMode = .byWordWrapping; question.maximumNumberOfLines = 3; question.preferredMaxLayoutWidth = 388
        no.restFill = Theme.hover; no.hoverFill = Theme.hoverStrong; no.layer?.cornerRadius = 8
        no.attributedTitle = NSAttributedString(string: L("control.no"), attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: Theme.text])
        no.setAccessibilityLabel(L("control.no"))
        no.heightAnchor.constraint(equalToConstant: 28).isActive = true
        for b in [yes, no] { b.widthAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true }
        yes.onClick = { [weak self] in self?.reply(true) }
        no.onClick = { [weak self] in self?.reply(false) }
        let buttons = NSStackView(views: [no, yes]); buttons.spacing = 8
        askRow.orientation = .vertical; askRow.alignment = .leading; askRow.spacing = 8
        askRow.addArrangedSubview(question); askRow.addArrangedSubview(buttons)
        askRow.isHidden = true

        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = .systemFont(ofSize: 14); field.textColor = Theme.text
        field.placeholderString = L("control.placeholder"); field.setAccessibilityLabel(L("control.placeholder"))
        field.onFocus = { [weak self] in self?.hadFocus = true }
        field.delegate = self; field.lineBreakMode = .byTruncatingTail; field.cell?.isScrollable = true
        field.translatesAutoresizingMaskIntoConstraints = false
        let box = Surface(); box.fill = Theme.fieldBG; box.stroke = Theme.cardBorder; box.radius = 10
        box.addSubview(field)
        stop.onClick = { [weak self] in self?.cancel() }; stop.isHidden = true
        let row = NSStackView(views: [mic, box, stop]); row.spacing = 8
        mic.onDown = { [weak self] in self?.startVoice() }
        mic.onUp = { [weak self] in self?.endVoice() }

        let all = NSStackView(views: [head, log, askRow, row]); all.orientation = .vertical; all.alignment = .leading; all.spacing = 10
        all.translatesAutoresizingMaskIntoConstraints = false
        addSubview(all)
        NSLayoutConstraint.activate([
            all.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14), all.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            all.topAnchor.constraint(equalTo: topAnchor, constant: 10), all.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            head.widthAnchor.constraint(equalTo: all.widthAnchor), row.widthAnchor.constraint(equalTo: all.widthAnchor),
            log.widthAnchor.constraint(equalTo: all.widthAnchor), askRow.widthAnchor.constraint(equalTo: all.widthAnchor),
            box.heightAnchor.constraint(equalToConstant: 36),
            field.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10), field.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
            field.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        ])
        setAccessibilityRole(.group); setAccessibilityLabel(L("control.title"))
        add(L("control.hello"), Theme.text2)
        watchKeys()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let k = keys { NSEvent.removeMonitor(k) } }
    override var mouseDownCanMoveWindow: Bool { false }

    /// Once per window, over the page card. It is not inside the card, because a tab switch empties that.
    func install(in root: NSView, over card: NSView) {
        root.addSubview(self)
        focusWatch = root.window?.observe(\.firstResponder, options: [.new]) { [weak self] w, _ in self?.keepFocus(w.firstResponder) }
        let w = widthAnchor.constraint(equalToConstant: 420); w.priority = .defaultHigh
        NSLayoutConstraint.activate([w, centerXAnchor.constraint(equalTo: card.centerXAnchor), bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
                                     widthAnchor.constraint(lessThanOrEqualTo: card.widthAnchor, constant: -24)])
    }

    /// A page that focuses its own search box on load would otherwise get the person's next words. The keyboard comes back
    /// here unless the person moved it with a click or Tab, or Control itself is working in the page.
    private func keepFocus(_ r: NSResponder?) {
        if let t = r as? NSText, t.isFieldEditor { if let d = t.delegate, d !== field { hadFocus = false }; return }
        guard hadFocus, !isHidden, !isRunning, r is WKWebView else { return }
        hadFocus = false
        if let e = NSApp.currentEvent, ProcessInfo.processInfo.systemUptime - e.timestamp < 0.3, e.type == .leftMouseDown || (e.type == .keyDown && e.keyCode == 48) { return }
        DispatchQueue.main.async { [weak self] in if let s = self, !s.isHidden, !s.isRunning { s.window?.makeFirstResponder(s.field) } }
    }

    // MARK: show and hide

    func toggle() { if isHidden { show() } else { hide() } }
    func show() {
        isHidden = false
        app?.toolbar.control.contentTintColor = Theme.ok
        window?.makeFirstResponder(field)
    }
    func hide() {
        cancel(); voice.cancel(); mic.set(live: false); wantsVoice = false
        isHidden = true
        app?.toolbar.control.contentTintColor = Theme.text2
        if let a = app, a.tabs.indices.contains(a.cur) { window?.makeFirstResponder(a.tab.web) }
    }

    // MARK: log

    private func add(_ s: String, _ color: NSColor = Theme.text) {
        if lines.last == L("control.thinking"), let l = log.arrangedSubviews.last { lines.removeLast(); log.removeArrangedSubview(l); l.removeFromSuperview() }
        lines.append(s)
        let l = NSTextField(wrappingLabelWithString: s); l.font = .systemFont(ofSize: 13); l.textColor = color
        l.preferredMaxLayoutWidth = 388; l.maximumNumberOfLines = 6
        log.addArrangedSubview(l)
        while log.arrangedSubviews.count > 5 { let f = log.arrangedSubviews[0]; log.removeArrangedSubview(f); f.removeFromSuperview() }
        if window != nil { NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [.announcement: s, .priority: NSAccessibilityPriorityLevel.medium.rawValue]) }
    }

    // MARK: one request

    func run(_ words: String) {
        let heard = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !heard.isEmpty, let app = app else { return }
        cancel()
        log.arrangedSubviews.forEach { log.removeArrangedSubview($0); $0.removeFromSuperview() }; lines = []; planned = false
        add("\u{201C}" + heard + "\u{201D}", Theme.text2)
        let page = ControlPage(app: app)
        let loop = ControlLoop(reader: page, runner: page, brain: planner(app), confirm: { [weak self] q in await self?.ask(q) ?? false },
                               onEvent: { [weak self] e in DispatchQueue.main.async { self?.show(e, page) } })
        stop.isHidden = false
        task = Task { [weak self] in
            await loop.handle(heard)
            await MainActor.run { if !Task.isCancelled { self?.ended() } }
        }
    }
    private func planner(_ app: App) -> ControlPlanner {
        if app.isPrivate { return ControlNoAI(why: L("control.private")) }
        if let t = ControlPanel.testPlanner { return t }
        guard let c = ControlAI.chosen.config else { return ControlNoAI(why: L("control.needs_ai")) }
        return ControlModel(config: c)
    }
    private func ended() {
        task = nil; stop.isHidden = true; askRow.isHidden = true
        if !isHidden { window?.makeFirstResponder(field) }
    }
    func cancel() {
        guard task != nil else { return }
        let open = answer; answer = nil
        task?.cancel(); open?(false); ended()
        add(L("control.stopped"), Theme.text2)
    }
    private func show(_ e: ControlEvent, _ page: ControlPage) {
        guard task != nil || !isStopped(e) else { return }
        switch e {
        case .thinking: planned = true; add(L("control.thinking"), Theme.text2)
        case .asking(let a): page.point(at: a)
        case .acting(let a): if planned, let s = page.words(for: a) { add(s, Theme.text2) }   // a simple command only needs its result line
        case .said(let t): add(t)
        case .finished(let t): if lines.last != t { add("\u{2713} " + t, Theme.ok) }
        case .failed(let t): add(t, Theme.bad)
        case .stopped: break   // cancel() already said so
        }
    }
    private func isStopped(_ e: ControlEvent) -> Bool { e == .stopped }

    // MARK: yes or no

    private func ask(_ q: String) async -> Bool {
        await withCheckedContinuation { c in
            DispatchQueue.main.async { [self] in
                guard task != nil else { return c.resume(returning: false) }
                answer = { c.resume(returning: $0) }
                question.stringValue = q; askRow.isHidden = false
                window?.makeFirstResponder(no)   // Return must not say yes by accident
                NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [.announcement: q, .priority: NSAccessibilityPriorityLevel.high.rawValue])
            }
        }
    }
    private func reply(_ ok: Bool) {
        guard let a = answer else { return }
        answer = nil; askRow.isHidden = true; a(ok)
    }

    // MARK: voice

    private func startVoice() {
        guard !startingVoice, !mic.live else { return }
        cancel(); wantsVoice = true
        guard ControlVoice.asked else {
            // the first press only asks macOS for the microphone; the system questions take the focus, so nothing is recorded
            startingVoice = true
            Task { @MainActor in
                let ok = await ControlVoice.allowed()
                startingVoice = false; wantsVoice = false
                add(L(ok ? "control.mic_ready" : "control.mic_off"), ok ? Theme.ok : Theme.bad)
            }
            return
        }
        do {
            try voice.start { [weak self] t in self?.field.stringValue = t }
            mic.set(live: true); field.stringValue = ""; field.placeholderString = L("control.listening")
        } catch { wantsVoice = false; add((error as? ControlError)?.message ?? L("control.mic_off"), Theme.bad) }
    }
    private func endVoice() {
        guard mic.live, wantsVoice else { return }
        wantsVoice = false
        mic.set(live: false); field.placeholderString = L("control.placeholder")
        Task { @MainActor in
            let t = (try? await voice.stop()) ?? ""
            field.stringValue = ""
            if t.isEmpty { add(L("control.heard_nothing"), Theme.text2) } else { run(t) }
        }
    }

    // MARK: keys: hold Control+Option+Space to talk, tap it to type, Escape stops

    private func watchKeys() {
        keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] e in
            guard let self = self, let w = self.window, e.window === w || (e.window == nil && w.isKeyWindow) else { return e }
            let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
            if e.type == .keyDown, e.keyCode == 49, mods == [.control, .option] {
                if !self.talkKeyDown {
                    self.talkKeyDown = true; self.show()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { if self.talkKeyDown { self.startVoice() } }
                }
                return nil
            }
            if self.talkKeyDown, (e.type == .keyUp && e.keyCode == 49) || (e.type == .flagsChanged && mods != [.control, .option]) {
                self.talkKeyDown = false; self.endVoice()
                return e.type == .keyUp ? nil : e
            }
            if e.type == .keyDown, e.keyCode == 53, self.isRunning { self.cancel(); return nil }
            return e
        }
    }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.insertNewline(_:)): let t = field.stringValue; field.stringValue = ""; run(t); return true
        case #selector(NSResponder.cancelOperation(_:)): hide(); return true
        default: return false
        }
    }

    // MARK: menu: which AI

    func menu() -> NSMenu {
        let m = NSMenu()
        if app?.isPrivate == true { m.addItem(withTitle: L("control.private"), action: nil, keyEquivalent: ""); return m }
        for a in ControlAI.allCases {
            let i = m.addItem(withTitle: a.title, action: #selector(pickAI(_:)), keyEquivalent: ""); i.target = self
            i.representedObject = a.rawValue; i.state = a == ControlAI.chosen ? .on : .off
        }
        m.addItem(.separator())
        m.addItem(withTitle: L("control.privacy"), action: nil, keyEquivalent: "")
        return m
    }
    @objc private func pickAI(_ i: NSMenuItem) {
        guard let a = (i.representedObject as? String).flatMap(ControlAI.init(rawValue:)), let w = window else { return }
        if a == .off { ControlAI.chosen = .off; return }
        let alert = NSAlert()
        alert.messageText = a.title; alert.informativeText = L("control.setup_\(a.rawValue)")
        alert.addButton(withTitle: L("control.use")); alert.addButton(withTitle: L("dlg.cancel"))
        let f = a == .ollama ? NSTextField(string: a.secret) : NSSecureTextField(string: "")
        f.placeholderString = a == .ollama ? L("control.ollama_hint") : L(a.secret.isEmpty ? "control.key_hint" : "control.key_saved")
        f.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
        alert.accessoryView = f; alert.window.initialFirstResponder = f
        alert.beginSheetModal(for: w) { [weak self] r in
            guard r == .alertFirstButtonReturn else { return }
            if !f.stringValue.isEmpty, !a.save(f.stringValue) { self?.add(L("control.key_failed"), Theme.bad); return }
            guard !a.secret.isEmpty else { self?.add(L("control.key_missing"), Theme.bad); return }
            ControlAI.chosen = a
            self?.add(L("control.ai_on", ["name": a.title]), Theme.ok)
        }
    }
}

extension App {
    @objc func toggleControl() { control.toggle() }
}
