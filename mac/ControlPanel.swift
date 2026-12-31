import Cocoa
import WebKit

// Control's panel: the waveform button in the toolbar opens it over the page. Press the microphone (or Control+Option+Space)
// once and talk, or type. Spoken words go to Flisk to become text. Simple commands ("scroll down", "click Archive",
// "open github.com") need no AI. For everything else the open page is sent, as text, to the AI chosen in the panel's menu:
// Flisk's free one unless the person picks another service or model. A private window uses neither the microphone nor an AI.

// MARK: which AI

enum ControlAI: String, CaseIterable {
    case off, flisk, login, claude, openai, openrouter, zen, go, fireworks, bedrock, ollama
    static let aiKey = "control.ai", ollamaKey = "control.ollamaModel"

    static var chosen: ControlAI {
        get { ControlAI(rawValue: UserDefaults.standard.string(forKey: aiKey) ?? "") ?? .flisk }   // works for everyone, no key
        set { UserDefaults.standard.set(newValue.rawValue, forKey: aiKey) }
    }
    var title: String { L("control.ai_\(rawValue)") }
    /// The service behind it, or nil for no AI and the two that are programs on this Mac.
    var provider: ControlProvider? {
        switch self {
        case .flisk: return .flisk
        case .claude: return .claude
        case .off, .login, .ollama: return nil
        default: return ControlProvider.keyed.first { $0.id == rawValue }
        }
    }

    /// The same files the Flisk Control app uses, so a key added in one is there in the other. Folder 0700, files 0600.
    private static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".flisk-control")
    private var keyFile: URL? {
        provider == nil ? nil : ControlAI.dir.appendingPathComponent(self == .flisk ? "key" : rawValue + "-key")
    }
    func removeKey() {
        if let f = keyFile { try? FileManager.default.removeItem(at: f) }
        if self == .flisk { model = ControlModelConfig.fliskModel }   // the other Flisk models need the key
    }
    var key: String {
        keyFile.flatMap { try? String(contentsOf: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    func save(_ value: String) -> Bool {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = keyFile else { return false }
        try? FileManager.default.createDirectory(at: ControlAI.dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = Darwin.open(u.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        fchmod(fd, 0o600)
        return Array(v.utf8).withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) } == v.utf8.count
    }
    private var fliskKey: String { ControlAI.flisk.key }
    /// Keys saved here move to Flisk when there is a Flisk key. A key leaves this Mac's disk only when Flisk took it.
    static func handOver() async {
        let flisk = ControlAI.flisk.key
        if flisk.isEmpty { return }
        for a in ControlAI.allCases where a != .flisk {
            let own = a.key
            guard let p = a.provider, !own.isEmpty else { continue }
            if await ControlAccounts.save(p.account, key: own, flisk: flisk), a.key == own { a.removeKey() }
        }
    }
    /// Suggested models. The service's own list is added when it answers.
    var suggested: [String] { self == .login ? ControlProvider.claudeLoginModels : provider?.models ?? [] }
    private var modelKey: String { self == .ollama ? ControlAI.ollamaKey : "control.model.\(rawValue)" }
    /// The model picked, or the usual one. Empty when the person has to pick.
    var model: String {
        get {
            let saved = UserDefaults.standard.string(forKey: modelKey)?.trimmingCharacters(in: .whitespaces) ?? ""
            return saved.isEmpty ? suggested.first ?? "" : saved
        }
        nonmutating set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: modelKey) }
    }
    /// BROWSER_CONTROL_OLLAMA_PORT is for tests and for an Ollama on another port. Always this Mac.
    static var ollamaURL: URL {
        let port = Int(ProcessInfo.processInfo.environment["BROWSER_CONTROL_OLLAMA_PORT"] ?? "") ?? 11434
        return URL(string: "http://127.0.0.1:\(port)") ?? URL(string: "http://127.0.0.1:11434")!
    }
    var config: ControlModelConfig? {
        let model = model, key = key
        switch self {
        case .off: return nil
        case .login: return .claudeLogin(model: model)
        case .flisk:   // no key: the free AI. Only the agent model takes Anthropic Messages, the others go over chat completions.
            let agent = model == ControlModelConfig.fliskModel
            if key.isEmpty { return agent ? ControlModelConfig(baseURL: ControlModelConfig.fliskGuestURL, model: model, key: "") : nil }
            return ControlModelConfig(baseURL: agent ? ControlModelConfig.fliskBaseURL : URL(string: ControlProvider.flisk.base)!, model: model, key: key, chat: !agent)
        case .claude:
            if key.isEmpty { return fliskKey.isEmpty ? nil : ControlModelConfig(baseURL: ControlProvider.claude.through, model: model, key: fliskKey, chat: true) }
            return ControlModelConfig(baseURL: URL(string: "https://api.anthropic.com")!, model: model, key: key)
        case .ollama: return model.isEmpty ? nil : ControlModelConfig(baseURL: ControlAI.ollamaURL, model: model, key: "")
        default:
            guard !model.isEmpty, let p = provider else { return nil }
            if key.isEmpty { return fliskKey.isEmpty ? nil : ControlModelConfig(baseURL: p.through, model: model, key: fliskKey, chat: true) }
            guard let base = URL(string: p.base) else { return nil }
            return ControlModelConfig(baseURL: base, model: model, key: key, chat: true)
        }
    }
    /// Where this one says which models it has, and the key to ask with. nil when there is nothing to ask.
    var modelList: (URL, String)? {
        if self == .ollama { return (ControlAI.ollamaURL.appendingPathComponent("api/tags"), "") }
        guard let p = provider, self != .flisk else { return nil }
        let through = key.isEmpty && !fliskKey.isEmpty
        let ask = through ? fliskKey : key
        guard !ask.isEmpty || self == .openrouter, let url = URL(string: (through ? p.through.absoluteString : p.base) + "/models") else { return nil }
        return (url, ask)
    }
}

/// Stands in when no AI may be used: says why, sends nothing.
struct ControlNoAI: ControlPlanner {
    let why: String
    func next(request: String, screen: ControlScreen, history: [ControlStep]) async throws -> [ControlAction] { throw ControlError(why) }
}

// MARK: microphone button: one click to listen, one to stop

final class ControlMic: Surface {
    var onPress: (() -> Void)?
    private let icon = NSImageView()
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
        onPress?()
    }
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }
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
    private lazy var ear: ControlHearing = ControlPanel.testEar ?? ControlVoice()
    let fix = pill(L("control.open_settings"), height: 28, size: 13, radius: 8)
    private var fixURL: URL?, windowWatch: [NSObjectProtocol] = []
    /// The person wants to talk: listen again after each request, until they stop it.
    private(set) var handsFree = false
    private var task: Task<Void, Never>?
    private var answer: ((Bool) -> Void)?
    private var keys: Any?, focusWatch: NSKeyValueObservation?, hadFocus = false
    private var planned = false   // this request went to an AI
    private var askingMac = false
    private var page: ControlPage?   // of the last request: it knows which other app this conversation is in
    private var fromVoice = false    // the words in the field came from the microphone, not the keyboard
    private var ignored = 0          // things heard in the other app that were no request
    private var round = 0         // each request gets one: what an older one still reports is dropped
    private var talk: [ControlTalk] = []   // this conversation, forgotten when the panel closes
    private(set) var lines: [String] = []
    var isRunning: Bool { task != nil }
    var isAsking: Bool { answer != nil }
    /// Self-test only: a planner in place of the person's AI.
    static var testPlanner: ControlPlanner?
    /// Self-test only: hears what the test says, never the microphone.
    static var testEar: ControlHearing?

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
        stop.onClick = { [weak self] in self?.stopAll() }; stop.isHidden = true
        let row = NSStackView(views: [mic, box, stop]); row.spacing = 8
        mic.onPress = { [weak self] in self?.micPressed() }
        fix.isHidden = true
        fix.onClick = { [weak self] in if let u = self?.fixURL { NSWorkspace.shared.open(u) } }

        let all = NSStackView(views: [head, log, fix, askRow, row]); all.orientation = .vertical; all.alignment = .leading; all.spacing = 10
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
        add(app.isPrivate ? L("control.private_mic") : L("control.hello", ["ai": ControlAI.chosen.title]), Theme.text2)
        watchKeys()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let k = keys { NSEvent.removeMonitor(k) }; windowWatch.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) } }
    override var mouseDownCanMoveWindow: Bool { false }

    /// Once per window, over the page card. It is not inside the card, because a tab switch empties that.
    func install(in root: NSView, over card: NSView) {
        root.addSubview(self)
        focusWatch = root.window?.observe(\.firstResponder, options: [.new]) { [weak self] w, _ in self?.keepFocus(w.firstResponder) }
        // The microphone is on only while this window is the one in use. Coming back, for example from System Settings, listens again.
        let nc = NotificationCenter.default
        windowWatch = [nc.addObserver(forName: NSWindow.didResignKeyNotification, object: root.window, queue: .main) { [weak self] _ in self?.leftWindow(true) },
                       nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: root.window, queue: .main) { [weak self] _ in self?.listen() },
                       NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.leftWindow() }]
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

    func toggle() { if isHidden { open() } else { hide() } }
    /// Shows the panel and listens.
    func open() {
        show(); handsFree = true
        // Only when the person opens Control, never at startup: saved keys move to Flisk, and the speech model downloads.
        if ControlPanel.testEar == nil { Task { await ControlAI.handOver() }; if app?.isPrivate != true { ControlLocalVoice.prepare() } }
        listen()
    }
    func show() {
        isHidden = false
        app?.toolbar.control.contentTintColor = Theme.ok
        window?.makeFirstResponder(field)
    }
    func hide() {
        handsFree = false; mute(); cancel(); fix.isHidden = true; talk = []; page = nil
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
        let heard = controlTidy(words.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !heard.isEmpty, let app = app else { return }
        mute(); cancel(); fix.isHidden = true
        log.arrangedSubviews.forEach { log.removeArrangedSubview($0); $0.removeFromSuperview() }; lines = []; planned = false
        add("\u{201C}" + heard + "\u{201D}", Theme.text2)
        let page = ControlPage(app: app, stay: page?.stay)
        self.page = page
        round += 1; let mine = round
        let loop = ControlLoop(reader: page, runner: page, brain: planner(app), confirm: { [weak self] q in await self?.ask(q, mine) ?? false },
                               onEvent: { [weak self] e in DispatchQueue.main.async { if self?.round == mine { self?.show(e, page) } } })
        talk = talk.suffix(4) + [ControlTalk(said: heard, outcome: "not finished")]
        stop.isHidden = false
        task = Task { [weak self] in
            await loop.handle(heard)
            await MainActor.run { if !Task.isCancelled { self?.ended() } }
        }
        listen()   // go on listening, so the person can add something or say stop
    }
    private func planner(_ app: App) -> ControlPlanner {
        if app.isPrivate { return ControlNoAI(why: L("control.private")) }
        if let t = ControlPanel.testPlanner { return t }
        guard let c = ControlAI.chosen.config else { return ControlNoAI(why: L("control.needs_ai")) }
        return ControlModel(config: c, before: talk)
    }
    private func ended() {
        task = nil; stop.isHidden = true; askRow.isHidden = true
        if !isHidden { window?.makeFirstResponder(field) }
        DispatchQueue.main.async { [weak self] in self?.listen() }
    }
    /// Escape and the stop button: the work stops and the microphone goes off.
    private func stopAll() { handsFree = false; mute(); cancel() }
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
        case .said(let t): add(t); ended(with: t)
        case .finished(let t): ended(with: t); if lines.last != t { add("\u{2713} " + t, Theme.ok) }
        case .failed(let t): add(t, Theme.bad); ended(with: t)
        case .stopped: break   // cancel() already said so
        }
    }
    private func ended(with t: String) { if !talk.isEmpty { talk[talk.count - 1].outcome = t } }
    private func isStopped(_ e: ControlEvent) -> Bool { e == .stopped }

    // MARK: yes or no

    private func ask(_ q: String, _ mine: Int) async -> Bool {
        await withCheckedContinuation { c in
            DispatchQueue.main.async { [self] in
                guard task != nil, round == mine else { return c.resume(returning: false) }
                answer = { c.resume(returning: $0) }
                question.stringValue = q; askRow.isHidden = false
                if followed { NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil) }   // a question must be seen
                window?.makeFirstResponder(no)   // Return must not say yes by accident
                NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [.announcement: q, .priority: NSAccessibilityPriorityLevel.high.rawValue])
                listen()
            }
        }
    }
    private func reply(_ ok: Bool) {
        guard let a = answer else { return }
        mute(); answer = nil; askRow.isHidden = true; a(ok); listen()
    }

    // MARK: voice

    /// The person asked for another app, and that app is in front: "open Chrome", then "open docs.new". Then it goes on listening.
    static var inFront: () -> URL? = { NSWorkspace.shared.frontmostApplication?.bundleURL }
    private var followed: Bool { page?.stay.map { $0.standardizedFileURL == ControlPanel.inFront()?.standardizedFileURL } ?? false }
    /// In any other app, and in any other window, the microphone is off.
    private func leftWindow(_ sure: Bool = false) {
        guard sure || window?.isKeyWindow != true else { return }
        guard page?.stay != nil else { return mute() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in   // the other app needs a moment to come to the front
            guard let self = self, self.window?.isKeyWindow != true else { return }
            if self.followed { self.listen() } else { self.mute() }
        }
    }
    /// A film or a talk in the other app is not for Control: there it only takes what starts like a request.
    private static let requests = #"^\W*(?:(?:please|now|and|then|ok|okay|так|а|і|тепер|теперь|и)\W+)*(?:open|go|new|search|find|look|show|play|close|stop|docs|відкр|знайд|перейд|покаж|пошук|нов|закр|стоп|зупин|проклад|додай|откр|найд|пока|добав)"#

    private func micPressed() {
        if mic.live {   // done talking: hear the rest, then act on it
            if ear.hasSpeech { handsFree = false; return ear.finish() }
            let t = field.stringValue
            handsFree = false; mute(); field.stringValue = ""
            if !t.isEmpty { turn(t) }
        } else { handsFree = true; field.stringValue = ""; listen() }
    }
    private func listen() {
        // Nothing said or read in a private window is sent anywhere, and hearing needs Flisk.
        if handsFree, app?.isPrivate == true { handsFree = false; if lines.last != L("control.private_mic") { add(L("control.private_mic"), Theme.text2) }; return }
        guard ControlPanel.testEar != nil || window?.isKeyWindow == true || followed else { return }
        guard handsFree, !isHidden, !mic.live, !askingMac, field.stringValue.isEmpty else { return }
        if ControlPanel.testEar == nil, !ControlVoice.asked {   // the first time, macOS asks the person
            askingMac = true
            Task { @MainActor in
                let ok = await ControlVoice.allowed()
                askingMac = false
                if ok { listen() } else { micOff(L("control.mic_off")) }
            }
            return
        }
        if ControlAI.chosen == .login, ControlPanel.testPlanner == nil { ControlModel.warmClaude(model: ControlAI.login.model) }
        do {
            try ear.start(onPartial: { [weak self] t in self?.fromVoice = true; self?.field.stringValue = t },
                          onTurn: { [weak self] t in guard let s = self else { return }; s.mute(); s.field.stringValue = ""; s.turn(t) },
                          onDeaf: { [weak self] d in self?.deaf(d) })
        } catch { return micOff((error as? ControlError)?.message ?? L("control.mic_off")) }
        mic.set(live: true); field.placeholderString = L("control.listening"); fix.isHidden = true
        quietPages(true)
    }
    private func mute() {
        guard mic.live else { return }
        ear.cancel(); mic.set(live: false); field.placeholderString = L("control.placeholder")
        if fromVoice { field.stringValue = ""; fromVoice = false }   // half a sentence left there would keep the microphone off
        quietPages(false)
    }
    /// A page must not be able to speak to Control, or answer its questions: sound in pages pauses while it listens.
    private func quietPages(_ on: Bool) { app?.tabs.forEach { $0.webIfLoaded?.setAllMediaPlaybackSuspended(on) } }

    /// The person said something and paused. It always counts: as an answer, as stop, or as the next request, also while the last one is still at work.
    private func turn(_ t: String) {
        if followed, window?.isKeyWindow != true, !isAsking, t.range(of: ControlPanel.requests, options: [.regularExpression, .caseInsensitive]) == nil {
            ignored += 1
            if ignored < 3 { return listen() }
            handsFree = false; return add(L("control.paused"), Theme.text2)
        }
        ignored = 0
        let w = t.lowercased().split { !$0.isLetter && $0 != "'" }.joined(separator: " ")
        if isAsking, ControlPanel.yesWords.contains(w) { return reply(true) }
        if isAsking, ControlPanel.noWords.contains(w) || ControlPanel.stopWords.contains(w) { return reply(false) }
        if isAsking, ControlPanel.vagueWords.contains(w) { return listen() }   // too casual for a yes: the question stays
        guard ControlPanel.stopWords.contains(w) || (isRunning && w == "cancel") else { return run(t) }   // a question that is still open is dropped: nothing is done without a yes
        if isRunning { cancel(); return listen() }
        handsFree = false; add(L("control.paused"), Theme.text2)
    }
    private static let yesWords: Set<String> = ["yes", "yeah", "yep", "yes please", "yes do it", "do it", "yes send it", "так", "так так", "так давай", "так роби", "так відправ", "так надішли", "да", "да да", "да отправь", "да давай", "ja", "oui", "sí"]
    private static let noWords: Set<String> = ["no", "nope", "no thanks", "cancel", "don't", "ні", "не треба", "скасуй", "нет", "не надо", "nee", "nein", "non"]
    private static let vagueWords: Set<String> = ["ok", "okay", "sure", "alright", "all right", "fine", "si", "добре", "гаразд", "давай", "ага", "угу", "хорошо", "ладно"]
    private static let stopWords: Set<String> = ["stop", "stop listening", "never mind", "стоп", "зупинись", "досить", "годі", "хватит", "остановись", "stopp"]
    private func deaf(_ d: ControlDeaf) {
        mute(); field.stringValue = ""
        switch d {
        case .quiet: handsFree = false; add(L("control.paused"), Theme.text2)
        case .limit: handsFree = false; add(L("control.voice_limit"), Theme.bad)
        case .failed(let why): handsFree = false; add(L("control.voice_failed", ["why": why]), Theme.bad)
        }
    }
    private func micOff(_ why: String) { add(why, Theme.bad); offer("com.apple.settings.PrivacySecurity.extension?Privacy_Microphone") }
    private func offer(_ pane: String) { fixURL = URL(string: "x-apple.systempreferences:" + pane); fix.isHidden = false }
    /// Typing takes over from talking.
    func controlTextDidChange(_ n: Notification) { fromVoice = false; handsFree = false; mute() }

    // MARK: keys: Control+Option+Space starts and stops listening, Escape stops everything

    private func watchKeys() {
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self = self, let w = self.window, e.window === w || (e.window == nil && w.isKeyWindow) else { return e }
            let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
            // With Command too, for Macs where Control+Option+Space switches the keyboard language.
            if e.keyCode == 49, mods == [.control, .option] || mods == [.control, .option, .command] {
                if !e.isARepeat { if self.isHidden { self.open() } else { self.micPressed() } }
                return nil
            }
            if e.keyCode == 53, self.isRunning || self.mic.live {
                let ours = self.isRunning || self.field.currentEditor() != nil   // else the page's own dialog gets it too
                self.stopAll(); return ours ? nil : e
            }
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
        let speak = m.addItem(withTitle: L("control.i_speak"), action: nil, keyEquivalent: "")
        let languages = NSMenu()
        for code in [""] + ControlVoicePack.languages {
            let name = code.isEmpty ? L("control.any_language") : Locale.current.localizedString(forLanguageCode: code) ?? code
            let i = languages.addItem(withTitle: name, action: #selector(pickLanguage(_:)), keyEquivalent: ""); i.target = self
            i.representedObject = code; i.state = code == ControlLocalVoice.language ? .on : .off
        }
        speak.submenu = languages
        m.addItem(withTitle: L("control.privacy"), action: nil, keyEquivalent: "")
        return m
    }
    @objc private func pickLanguage(_ i: NSMenuItem) {
        guard let code = i.representedObject as? String else { return }
        ControlLocalVoice.language = code
        ControlLocalVoice.prepare()
    }
    /// A box for the model: type any name, or pick one. The list grows when the service says what it has.
    private func modelBox(_ a: ControlAI) -> NSComboBox {
        let box = NSComboBox(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        box.addItems(withObjectValues: a.suggested); box.stringValue = a.model
        box.placeholderString = L("control.model_hint"); box.numberOfVisibleItems = 14
        if let (url, key) = a.modelList {
            Task { @MainActor [weak box] in
                let found = await ControlProvider.list(url, key: key)
                box?.addItems(withObjectValues: found.filter { !a.suggested.contains($0) })
            }
        }
        return box
    }
    /// Claude with the sign-in it already has on this Mac: no key, only which model.
    private func pickLogin(_ w: NSWindow) {
        let alert = NSAlert()
        alert.messageText = ControlAI.login.title; alert.informativeText = L("control.setup_login")
        alert.addButton(withTitle: L("control.use")); alert.addButton(withTitle: L("dlg.cancel"))
        let box = modelBox(.login); alert.accessoryView = box
        alert.beginSheetModal(for: w) { [weak self] r in
            guard r == .alertFirstButtonReturn else { return }
            ControlAI.login.model = box.stringValue
            Task { @MainActor in
                switch await ClaudeLogin.shared.state() {
                case .missing: self?.add(ClaudeLogin.missing, Theme.bad)
                case .signedOut: self?.add(ClaudeLogin.signedOut, Theme.bad)
                case .ready: ControlAI.chosen = .login; self?.add(L("control.ai_on", ["name": ControlAI.login.title]), Theme.ok)
                }
            }
        }
    }
    @objc private func pickAI(_ i: NSMenuItem) {
        guard let a = (i.representedObject as? String).flatMap(ControlAI.init(rawValue:)), let w = window else { return }
        if a == .off { ControlAI.chosen = .off; return }
        if a == .login { pickLogin(w); return }
        let alert = NSAlert()
        alert.messageText = a.title
        alert.informativeText = ControlProvider.keyed.contains { $0.id == a.rawValue }
            ? L("control.setup_key", ["name": a.provider?.title ?? "", "page": a.provider?.keyPage ?? ""]) : L("control.setup_\(a.rawValue)")
        alert.addButton(withTitle: L("control.use")); alert.addButton(withTitle: L("dlg.cancel"))
        let box = modelBox(a)
        var field: NSSecureTextField?
        if a.provider != nil {
            let f = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            f.placeholderString = L(!a.key.isEmpty ? "control.key_saved" : a == .flisk ? "control.key_optional" : "control.key_hint")
            box.setFrameOrigin(NSPoint(x: 0, y: 32))
            let both = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 58))
            both.addSubview(box); both.addSubview(f); alert.accessoryView = both
            field = f
        } else { alert.accessoryView = box }
        alert.window.initialFirstResponder = field ?? box
        if !a.key.isEmpty { alert.addButton(withTitle: L("control.remove_key")) }
        // Flisk keeps the account: connect it with a sign-in, or take it away (flisk-sh/control ADR 0019).
        var account: [String] = []
        if a != .flisk, let p = a.provider, !ControlAI.flisk.key.isEmpty, a.key.isEmpty {
            if p.signsIn { account.append("connect"); alert.addButton(withTitle: L("control.connect", ["name": p.title])) }
            account.append("disconnect"); alert.addButton(withTitle: L("control.disconnect"))
        }
        alert.beginSheetModal(for: w) { [weak self] r in
            let extra = r.rawValue - NSApplication.ModalResponse.alertThirdButtonReturn.rawValue
            if !a.key.isEmpty, extra == 0 { a.removeKey(); self?.add(L("control.key_removed"), Theme.ok); return }
            if let p = a.provider, account.indices.contains(extra) {
                let connect = account[extra] == "connect"
                if connect { ControlAI.chosen = a; a.model = box.stringValue }
                Task { @MainActor in
                    if connect, let page = await ControlAccounts.connectPage(p.account, flisk: ControlAI.flisk.key) { self?.app?.addTab(url: page) }
                    else if !connect, await ControlAccounts.remove(p.account, flisk: ControlAI.flisk.key) { self?.add(L("control.disconnected"), Theme.ok) }
                    else { self?.add(L("control.flisk_silent"), Theme.bad) }
                }
                return
            }
            guard r == .alertFirstButtonReturn else { return }
            if let typed = field?.stringValue, !typed.isEmpty, !a.save(typed) { self?.add(L("control.key_failed"), Theme.bad); return }
            a.model = box.stringValue
            guard a.config != nil else {
                // The list of models needs the key, so it is only there now: show the box again.
                if !a.key.isEmpty, a.model.isEmpty { self?.add(L("control.pick_model"), Theme.text2); DispatchQueue.main.async { self?.pickAI(i) }; return }
                self?.add(L("control.key_missing"), Theme.bad); return
            }
            ControlAI.chosen = a
            self?.add(L("control.ai_on", ["name": a.title]), Theme.ok)
        }
    }
}

extension App {
    @objc func toggleControl() { control.toggle() }
}
