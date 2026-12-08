import Cocoa

// Layouts A to I: which panes (browser, terminal, side chat) are visible and where.
// The browser pane is always in the view tree, so switching layouts never tears down a tab.
// Terminal and chat are created lazily and kept alive when hidden. Everything here is local UI;
// only the side chat (once opened) talks to the network.

enum Pane: String { case browser, terminal, chat }
enum Side { case left, right, bottom }

enum LayoutID: String, CaseIterable {
    case A, B, C, D, E, F, G, H, I
    /// Home-row key that switches to this layout with cmd+opt (plain cmd+A/S/D/F/G are Select All, Sidebar, Pin, Find...).
    /// Layouts are keyed in order: A S D F G H J K L.
    var key: String { String(Array("ASDFGHJKL")[LayoutID.allCases.firstIndex(of: self)!]) }
    var shortcut: String { "\u{2325}\u{2318}" + key }
    static func forKey(_ k: String) -> LayoutID? { allCases.first { $0.key == k.uppercased() } }
    var spec: LayoutSpec {
        switch self {
        case .A: return LayoutSpec(id: self, title: L("layout.A.title"), blurb: L("layout.A.blurb"), term: nil, chat: nil, sidebar: true)
        case .B: return LayoutSpec(id: self, title: L("layout.B.title"), blurb: L("layout.B.blurb"), term: .bottom, chat: nil, sidebar: true)
        case .C: return LayoutSpec(id: self, title: L("layout.C.title"), blurb: L("layout.C.blurb"), term: nil, chat: .right, sidebar: true)
        case .D: return LayoutSpec(id: self, title: L("layout.D.title"), blurb: L("layout.D.blurb"), term: .bottom, chat: .right, sidebar: true)
        case .E: return LayoutSpec(id: self, title: L("layout.E.title"), blurb: L("layout.E.blurb"), term: .left, chat: nil, sidebar: true)
        case .F: return LayoutSpec(id: self, title: L("layout.F.title"), blurb: L("layout.F.blurb"), term: nil, chat: .left, sidebar: true)
        case .G: return LayoutSpec(id: self, title: L("layout.G.title"), blurb: L("layout.G.blurb"), term: nil, chat: nil, sidebar: false)
        case .H: return LayoutSpec(id: self, title: L("layout.H.title"), blurb: L("layout.H.blurb"), term: nil, chat: nil, sidebar: true, split: true)
        case .I: return LayoutSpec(id: self, title: L("layout.I.title"), blurb: L("layout.I.blurb"), term: nil, chat: nil, sidebar: false, media: true)
        }
    }
    /// Closest named layout for a set of visible panes (used by the Tools menu and cmd+J / cmd+;).
    static func match(terminal: Bool, chat: Bool) -> LayoutID {
        switch (terminal, chat) { case (false, false): return .A; case (true, false): return .B; case (false, true): return .C; case (true, true): return .D }
    }
}

struct LayoutSpec {
    let id: LayoutID, title: String, blurb: String
    let term: Side?, chat: Side?, sidebar: Bool
    var split = false   // two pages side by side (Mail + News)
    var media = false   // one big page for video and music, minimal chrome
    var hasTerminal: Bool { term != nil }
    var hasChat: Bool { chat != nil }
}

/// Time-of-day slots (local clock). Pure: the same hour and minute always give the same slot.
/// 06:00-11:00 morning (Mail + News), 12:00-13:30 lunch (Media), 19:00-06:00 night (Browser + Terminal); otherwise none.
enum AutoSlot: String {
    case morning, lunch, night, none
    static func at(hour: Int, minute: Int) -> AutoSlot {
        let m = hour * 60 + minute
        if m >= 19 * 60 || m < 6 * 60 { return .night }
        if m >= 6 * 60 && m < 11 * 60 { return .morning }
        if m >= 12 * 60 && m < 13 * 60 + 30 { return .lunch }
        return .none
    }
    var layout: LayoutID? { switch self { case .morning: return .H; case .lunch: return .I; case .night: return .B; case .none: return nil } }
    var name: String { L("auto.slot." + rawValue) }
}

// MARK: App integration

extension App {
    static let layoutKey = "layout.id", chosenKey = "layout.chosen", showOnLaunchKey = "layout.showOnLaunch"
    static var storedLayout: LayoutID { LayoutID(rawValue: UserDefaults.standard.string(forKey: layoutKey) ?? "") ?? .A }
    var visibleTerminal: Bool { curLayout.spec.hasTerminal }
    var visibleChat: Bool { curLayout.spec.hasChat }

    /// Applies a layout. Asking for the layout already shown does nothing (auto slots, New Agent), except when `force`
    /// (manual chooser, menu) or on the first call at launch (layoutC is still empty).
    func applyLayout(_ id: LayoutID, force: Bool = false) {
        guard let root = rootView else { return }
        if id == curLayout && !force && !layoutC.isEmpty { return }
        let was = curLayout, spec = id.spec
        curLayout = id
        if ProcessInfo.processInfo.environment["BROWSER_DEMO"] == nil, UserDefaults.standard.string(forKey: App.layoutKey) != id.rawValue { UserDefaults.standard.set(id.rawValue, forKey: App.layoutKey) }   // demo launches never change the saved layout; write only on change
        // sidebar + status bar: only the layouts without a sidebar (Focus, Media) hide them, and leaving them restores them
        let hide = !spec.sidebar, wasHidden = !was.spec.sidebar
        if hide && !wasHidden { sidebarBeforeFocus = sideShown; if sideShown { toggleSidebar() } }
        else if !hide && wasHidden && sidebarBeforeFocus && !sideShown { toggleSidebar() }
        statusBar.isHidden = hide
        statusBar.hC.constant = hide ? 0 : Theme.statusH

        term.setDock(spec.term == .left ? .left : .bottom)
        chat.isHidden = !spec.hasChat
        // constraints depend only on the terminal and chat sides (not on sidebar or split): rebuild only when those change
        if layoutC.isEmpty || was.spec.term != spec.term || was.spec.chat != spec.chat {
            NSLayoutConstraint.deactivate(layoutC)
            layoutC = buildConstraints(root, spec)
            NSLayoutConstraint.activate(layoutC)
        }
        if spec.hasChat {
            chat.ensureLoaded()
            let avail = root.bounds.width - (sideShown ? SB.width : 0) - 10
            chat.sizeC.constant = spec.chat == .left ? max(300, (avail * 0.62).rounded()) : chat.width
        } else { chat.sizeC.constant = 0 }
        term.setVisible(spec.hasTerminal)
        root.layoutSubtreeIfNeeded()
        prepareTabs(for: id)
        arrangeSplit()
        refreshChrome()
        // focus: the pane the layout is about
        if spec.chat == .left { chat.focus() }
        else if spec.term == .left { term.focus() }
        else if !spec.hasTerminal || !term.shown, tabs.indices.contains(cur) { window.makeFirstResponder(tab.web) }
    }

    private func buildConstraints(_ root: NSView, _ spec: LayoutSpec) -> [NSLayoutConstraint] {
        let top = toolbar.bottomAnchor, bottom = statusBar.topAnchor
        let R = root.trailingAnchor
        var c: [NSLayoutConstraint] = []
        func pri(_ x: NSLayoutConstraint, _ p: NSLayoutConstraint.Priority = .defaultHigh) -> NSLayoutConstraint { x.priority = p; return x }
        // chat
        c += [chat.topAnchor.constraint(equalTo: top), chat.bottomAnchor.constraint(equalTo: bottom, constant: -8)]
        switch spec.chat {
        case .left?: c.append(chat.leadingAnchor.constraint(equalTo: sideView.trailingAnchor))
        default: c.append(chat.trailingAnchor.constraint(equalTo: R, constant: -10))
        }
        // container edges
        let leftEdge: NSLayoutXAxisAnchor, rightEdge: NSLayoutXAxisAnchor
        if spec.chat == .left { leftEdge = chat.trailingAnchor; c.append(container.leadingAnchor.constraint(equalTo: leftEdge, constant: 8)) }
        else if spec.term == .left { c.append(container.leadingAnchor.constraint(equalTo: term.trailingAnchor)) }
        else { c.append(container.leadingAnchor.constraint(equalTo: sideView.trailingAnchor)) }
        if spec.chat == .right { rightEdge = chat.leadingAnchor; c.append(container.trailingAnchor.constraint(equalTo: rightEdge, constant: -8)) }
        else { c.append(container.trailingAnchor.constraint(equalTo: R, constant: -10)) }
        c.append(container.topAnchor.constraint(equalTo: top))
        c.append(container.widthAnchor.constraint(greaterThanOrEqualToConstant: 280))
        // terminal
        if spec.term == .left {
            c += [term.leadingAnchor.constraint(equalTo: sideView.trailingAnchor), term.topAnchor.constraint(equalTo: top),
                  term.bottomAnchor.constraint(equalTo: bottom, constant: -8), container.bottomAnchor.constraint(equalTo: bottom, constant: -8)]
        } else {
            c += [term.leadingAnchor.constraint(equalTo: container.leadingAnchor), term.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                  term.bottomAnchor.constraint(equalTo: bottom, constant: -8), container.bottomAnchor.constraint(equalTo: term.topAnchor)]
        }
        return c.map { $0 }
    }

    // MARK: tabs a layout needs, split view

    static let mailURL = "https://mail.google.com/", newsURL = "https://news.ycombinator.com/", mediaURL = "https://www.youtube.com/"
    private func hostMatches(_ t: Tab, _ host: String) -> Bool {
        guard let h = URL(string: tabURL(t))?.host?.lowercased() else { return false }
        return h == host || h.hasSuffix("." + host)
    }
    /// A tab for `url` in this space: reuses one on the same host, otherwise adds it (loaded when first shown).
    @discardableResult private func ensureTab(_ url: String, pinned: Bool) -> Tab? {
        guard let u = URL(string: url), let host = u.host else { return nil }
        let t: Tab
        if let found = visible.first(where: { hostMatches($0, host) }) { t = found }
        else {
            t = makeTab(space: curSpace.id); t.pending = u; t.shown = url; t.title = host
            tabs.append(t)
        }
        if pinned && !t.pinned { t.pinned = true; t.pinnedURL = u; t.folder = nil }
        return t
    }
    /// Mail + News pins both sites and shows mail; Media opens a video site when none is open.
    func prepareTabs(for id: LayoutID) {
        guard !tabs.isEmpty else { return }   // at launch the tabs come later (see finishLaunchLayout)
        switch id {
        case .H:
            let mail = ensureTab(App.mailURL, pinned: true), news = ensureTab(App.newsURL, pinned: true)
            reloadSidebar(); save()
            if !(hostMatches(tab, "mail.google.com") || hostMatches(tab, "news.ycombinator.com")), let m = mail, let i = idx(m.id) { show(i) }
            _ = news
        case .I:
            let known = ["youtube.com", "music.youtube.com", "open.spotify.com", "spotify.com"]
            if !known.contains(where: { hostMatches(tab, $0) }) {
                if let t = visible.first(where: { t in known.contains { hostMatches(t, $0) } }), let i = idx(t.id) { show(i) }
                else { addTab(url: URL(string: App.mediaURL)) }
            }
        default: break
        }
    }
    /// The page shown next to the current one in a split layout: news, or mail when news is the current page.
    private func splitCompanion() -> Tab? {
        guard curLayout.spec.split, deviceStage == nil, tabs.indices.contains(cur) else { return nil }
        for h in ["news.ycombinator.com", "mail.google.com"] { if let t = visible.first(where: { $0 !== tab && hostMatches($0, h) }) { return t } }
        return nil
    }
    /// Lays the current page and its companion side by side in the container, or restores the single page.
    func arrangeSplit() {
        guard tabs.indices.contains(cur) else { return }
        let comp = splitCompanion()
        if let old = splitTab, old !== comp { old.webIfLoaded?.removeFromSuperview(); splitTab = nil }
        guard deviceStage == nil else { return }
        guard let c = comp else { tab.web.frame = container.bounds; return }
        if let u = c.pending {
            c.pending = nil; c.t0 = Date()
            if let st = c.savedState { c.savedState = nil; c.web.interactionState = st } else { c.web.load(URLRequest(url: u)) }
        }
        let b = container.bounds, w = (b.width * 0.58).rounded()
        tab.web.frame = NSRect(x: 0, y: 0, width: w - 1, height: b.height)
        c.web.frame = NSRect(x: w, y: 0, width: b.width - w, height: b.height)
        if c.web.superview !== container { container.addSubview(c.web) }
        splitTab = c
    }

    // MARK: switching: shortcuts, toast, time-of-day auto layout

    /// Manual switch (shortcut, menu, chooser). An auto switch only happens when the time slot changes, so a manual
    /// switch holds until the next slot.
    func switchLayout(_ id: LayoutID, auto: AutoSlot? = nil, force: Bool = false) {
        applyLayout(id, force: force)
        let t = auto.map { L("toast.layout_auto", ["key": id.key, "title": id.spec.title, "slot": $0.name]) } ?? L("toast.layout", ["key": id.key, "title": id.spec.title])
        ToastCenter.show(ToastSpec(body: t, id: "layout"))
    }
    @objc func pickLayout(_ s: NSMenuItem) { if LayoutID.allCases.indices.contains(s.tag) { switchLayout(LayoutID.allCases[s.tag], force: true) } }

    static let autoKey = "layout.auto"
    static var autoOn: Bool { UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true }
    /// BROWSER_HOUR=<0-23> pins the clock for testing.
    static func clock() -> (hour: Int, minute: Int) {
        if let h = ProcessInfo.processInfo.environment["BROWSER_HOUR"].flatMap({ Int($0) }), (0..<24).contains(h) { return (h, 0) }
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return (c.hour ?? 12, c.minute ?? 0)
    }
    @objc func toggleAutoLayout() {
        UserDefaults.standard.set(!App.autoOn, forKey: App.autoKey)
        ToastCenter.show(ToastSpec(body: L(App.autoOn ? "toast.auto.on" : "toast.auto.off"), id: "auto"))
        buildMenu(); lastSlot = nil; autoTick()   // turning it on applies the current slot at once
        toolsPop.reload()
    }
    /// Runs at launch and every 30 s: applies the layout of a slot once, when the slot changes.
    func autoTick() {
        let c = App.clock(), slot = AutoSlot.at(hour: c.hour, minute: c.minute)
        guard slot != lastSlot else { return }
        lastSlot = slot
        guard App.autoOn, let id = slot.layout, id != curLayout else { return }
        switchLayout(id, auto: slot)
    }
    func startAutoLayout() {
        let env = ProcessInfo.processInfo.environment
        let pinned = env["BROWSER_LAYOUT"] != nil || env["BROWSER_DEMO"] != nil
        if !pinned || env["BROWSER_HOUR"] != nil { autoTick() } else { lastSlot = AutoSlot.at(hour: App.clock().hour, minute: App.clock().minute) }
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.autoTick() }
        t.tolerance = 5; RunLoop.main.add(t, forMode: .common); autoTimer = t
    }
    /// After the tabs exist at launch: pages the restored layout needs.
    func finishLaunchLayout() { prepareTabs(for: curLayout); arrangeSplit() }

    func setPane(_ p: Pane, on: Bool) {
        var t = visibleTerminal, ch = visibleChat
        switch p { case .terminal: t = on; case .chat: ch = on; case .browser: break }
        if p == .browser { return }
        applyLayout(LayoutID.match(terminal: t, chat: ch))
    }
    @objc func toggleTerminal() {
        if visibleTerminal && term.shown && !term.isFocused { term.focus(); return }
        setPane(.terminal, on: !visibleTerminal)
    }
    @objc func toggleChat() {
        if visibleChat, let w = chat.web, let r = window.firstResponder as? NSView, !r.isDescendant(of: w) { chat.focus(); return }
        setPane(.chat, on: !visibleChat)
    }
    @objc func focusBrowser() { if tabs.indices.contains(cur) { window.makeFirstResponder(tab.web) } }
    /// The browser's data folder (stats, favicons, blocked counter). Created on demand so Finder has something to open.
    func appDataFolder() -> URL {
        let d = statsURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    @objc func revealFiles() { FinderReveal.show([appDataFolder()]) }

    @objc func showChooser() {
        guard let root = window.contentView else { return }
        if let t = TipModal.current { t.dismiss(animated: false) }
        LayoutChooser.show(in: root, app: self)
    }
    /// First launch: chooser first, then the cmd+K tip. Later launches: chooser only when the user asked for it.
    func showFirstRunUI(in root: NSView) {
        let d = UserDefaults.standard
        if !d.bool(forKey: "greeter.seen") && ProcessInfo.processInfo.environment["BROWSER_DEMO"] == nil && LanguagePicker.current == nil {
            LanguagePicker.show(in: root, app: self) { [weak self] in self?.showFirstRunUI(in: root) }   // greeter first, then the layout chooser and the tip
            return
        }
        if !d.bool(forKey: App.chosenKey) || d.bool(forKey: App.showOnLaunchKey) {
            if LayoutChooser.current == nil {
                LayoutChooser.show(in: root, app: self) { TipModal.showIfFirstRun(in: root) }
            }
        } else { TipModal.showIfFirstRun(in: root) }
    }
}

// MARK: chooser

final class LayoutThumb: NSView {
    var spec: LayoutSpec
    init(_ s: LayoutSpec) { spec = s; super.init(frame: .zero); translatesAutoresizingMaskIntoConstraints = false }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func draw(_ r: NSRect) {
        let frame = bounds
        func rr(_ rect: NSRect, _ rad: CGFloat, _ c: NSColor) { c.setFill(); NSBezierPath(roundedRect: rect, xRadius: rad, yRadius: rad).fill() }
        rr(frame, 6, dyn(0xE9E9EE, 0x232323))
        var inner = frame.insetBy(dx: 5, dy: 5)
        if spec.sidebar {
            rr(NSRect(x: inner.minX, y: inner.minY, width: 14, height: inner.height), 3, dyn(0xC9C9D0, 0x3A3A3A))
            inner = NSRect(x: inner.minX + 17, y: inner.minY, width: inner.width - 17, height: inner.height)
        }
        let g: CGFloat = 3
        var main = inner
        var chatR: NSRect?, termR: NSRect?
        if let s = spec.chat {
            let w = s == .left ? inner.width * 0.58 : inner.width * 0.32
            if s == .left { chatR = NSRect(x: inner.minX, y: inner.minY, width: w, height: inner.height); main = NSRect(x: inner.minX + w + g, y: inner.minY, width: inner.width - w - g, height: inner.height) }
            else { chatR = NSRect(x: inner.maxX - w, y: inner.minY, width: w, height: inner.height); main = NSRect(x: inner.minX, y: inner.minY, width: inner.width - w - g, height: inner.height) }
        }
        if let s = spec.term {
            if s == .left { let w = main.width * 0.45; termR = NSRect(x: main.minX, y: main.minY, width: w, height: main.height); main = NSRect(x: main.minX + w + g, y: main.minY, width: main.width - w - g, height: main.height) }
            else { let h = main.height * 0.34; termR = NSRect(x: main.minX, y: main.maxY - h, width: main.width, height: h); main.size.height -= h + g }
        }
        if spec.split {   // two pages side by side
            let w = (main.width - g) * 0.58, second = NSRect(x: main.minX + w + g, y: main.minY, width: main.width - w - g, height: main.height)
            main.size.width = w
            rr(second, 4, dyn(0xFFFFFF, 0x4A4A4A))
            rr(NSRect(x: second.minX + 4, y: second.minY + 4, width: min(16, second.width - 8), height: 3), 1.5, Theme.text3)
            rr(NSRect(x: second.minX + 4, y: second.minY + 11, width: second.width - 8, height: 3), 1.5, Theme.text3.withAlphaComponent(0.5))
        }
        rr(main, 4, dyn(0xFFFFFF, 0x4A4A4A))
        if spec.media {   // a play button on a big page
            let c = NSPoint(x: main.midX, y: main.midY)
            let tri = NSBezierPath(); tri.move(to: NSPoint(x: c.x - 5, y: c.y - 7)); tri.line(to: NSPoint(x: c.x - 5, y: c.y + 7)); tri.line(to: NSPoint(x: c.x + 7, y: c.y)); tri.close()
            NSColor.systemRed.setFill(); tri.fill()
        }
        rr(NSRect(x: main.minX + 4, y: main.minY + 4, width: min(24, main.width - 8), height: 3), 1.5, Theme.text3)
        if let t = termR {
            rr(t, 4, NSColor(srgbRed: 0.08, green: 0.08, blue: 0.08, alpha: 1))
            ">_".draw(at: NSPoint(x: t.minX + 4, y: t.minY + 2), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 7, weight: .bold), .foregroundColor: NSColor(srgbRed: 0.3, green: 0.85, blue: 0.5, alpha: 1)])
        }
        if let c = chatR {
            rr(c, 4, dyn(0xFFF1E3, 0x3B2E22))
            rr(NSRect(x: c.minX + 4, y: c.minY + 5, width: min(c.width - 8, 26), height: 6), 3, .systemOrange)
            rr(NSRect(x: c.maxX - 4 - min(c.width - 8, 20), y: c.minY + 14, width: min(c.width - 8, 20), height: 6), 3, NSColor.systemOrange.withAlphaComponent(0.45))
        }
    }
}

final class LayoutCard: Surface {
    let id: LayoutID
    var onPick: ((LayoutID) -> Void)?
    var onHover: ((LayoutID) -> Void)?
    var selected = false { didSet { fill = selected ? Theme.hoverStrong : nil; stroke = selected ? .controlAccentColor : Theme.cardBorder; strokeWidth = selected ? 2 : 1 } }
    private var tracking: NSTrackingArea?
    init(_ s: LayoutSpec) {
        id = s.id
        super.init()
        radius = 12; stroke = Theme.cardBorder
        let thumb = LayoutThumb(s)
        let badge = Keycap(s.id.shortcut, size: 13, h: 24)
        badge.translatesAutoresizingMaskIntoConstraints = false
        // titles and blurbs wrap to two lines instead of being cut off (long translations, "Browser + Terminal + Chat")
        let t = label(s.title, size: 13, weight: .semibold); t.alignment = .center
        t.lineBreakMode = .byWordWrapping; t.maximumNumberOfLines = 2; t.preferredMaxLayoutWidth = 144; t.cell?.truncatesLastVisibleLine = true
        let b = label(s.blurb, size: 11, color: Theme.text2); b.alignment = .center
        b.lineBreakMode = .byWordWrapping; b.maximumNumberOfLines = 2; b.preferredMaxLayoutWidth = 144; b.cell?.truncatesLastVisibleLine = true
        [thumb, badge, t, b].forEach(addSubview)
        NSLayoutConstraint.activate([
            thumb.topAnchor.constraint(equalTo: topAnchor, constant: 12), thumb.centerXAnchor.constraint(equalTo: centerXAnchor),
            thumb.widthAnchor.constraint(equalToConstant: 132), thumb.heightAnchor.constraint(equalToConstant: 80),
            badge.topAnchor.constraint(equalTo: thumb.bottomAnchor, constant: 8), badge.centerXAnchor.constraint(equalTo: centerXAnchor),
            t.topAnchor.constraint(equalTo: badge.bottomAnchor, constant: 6), t.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6), t.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            b.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 1), b.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6), b.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            widthAnchor.constraint(equalToConstant: 156), heightAnchor.constraint(equalToConstant: 198),
        ])
        setAccessibilityRole(.button); setAccessibilityLabel(L("layout.card_ax", ["id": s.id.key, "title": s.title]))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t); tracking = t
    }
    override func mouseEntered(with e: NSEvent) { onHover?(id) }
    override func mouseMoved(with e: NSEvent) { onHover?(id) }
    override func mouseDown(with e: NSEvent) { onPick?(id) }
    override var mouseDownCanMoveWindow: Bool { false }
}

final class LayoutChooser: Surface {
    static weak var current: LayoutChooser?
    private weak var app: App?
    private var cards: [LayoutCard] = []
    private var hi = 0
    private var onDone: (() -> Void)?
    private weak var cardView: NSView?
    private var firstRun = false
    static let cols = 5

    static func show(in root: NSView, app: App, done: (() -> Void)? = nil) {
        guard current == nil else { return }
        let m = LayoutChooser(app: app); current = m; m.onDone = done
        root.addSubview(m)
        NSLayoutConstraint.activate([m.leadingAnchor.constraint(equalTo: root.leadingAnchor), m.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                                     m.topAnchor.constraint(equalTo: root.topAnchor), m.bottomAnchor.constraint(equalTo: root.bottomAnchor)])
        m.alphaValue = 0
        root.window?.makeFirstResponder(m)
        NSAnimationContext.runAnimationGroup { $0.duration = reduceMotion ? 0 : 0.15; m.animator().alphaValue = 1 }
    }
    override var acceptsFirstResponder: Bool { true }

    init(app: App) {
        self.app = app
        super.init()
        firstRun = !UserDefaults.standard.bool(forKey: App.chosenKey)
        fill = Theme.scrimLight
        let card = Surface(); card.drop = (0.5, 30, -10); card.radius = 16
        let body = Surface(); body.radius = 16; body.clips = true; body.fill = Theme.cardBG
        let ring = Surface(); ring.stroke = Theme.cardBorder; ring.radius = 16; ring.passthrough = true
        cardView = card
        addSubview(card); card.addSubview(body); card.addSubview(ring)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor), card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 900), card.heightAnchor.constraint(equalToConstant: 568),
        ])
        for v in [body, ring] { NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: card.leadingAnchor), v.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                                                              v.topAnchor.constraint(equalTo: card.topAnchor), v.bottomAnchor.constraint(equalTo: card.bottomAnchor)]) }
        let h = label(L("layout.heading"), size: 22, weight: .semibold)
        let sub = label(L("layout.sub", ["keys": "\u{21E7}\u{2318}L"]), size: 13, color: Theme.text2)
        body.addSubview(h); body.addSubview(sub)
        NSLayoutConstraint.activate([
            h.topAnchor.constraint(equalTo: body.topAnchor, constant: 24), h.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 28),
            sub.topAnchor.constraint(equalTo: h.bottomAnchor, constant: 4), sub.leadingAnchor.constraint(equalTo: h.leadingAnchor),
        ])
        let all = LayoutID.allCases
        hi = all.firstIndex(of: app.curLayout) ?? 0
        let gx: CGFloat = 12, gy: CGFloat = 12
        for (i, id) in all.enumerated() {
            let c = LayoutCard(id.spec)
            c.onPick = { [weak self] id in self?.choose(id) }
            c.onHover = { [weak self] id in self?.setHi(all.firstIndex(of: id) ?? 0) }
            cards.append(c); body.addSubview(c)
            let col = i % LayoutChooser.cols, row = i / LayoutChooser.cols
            NSLayoutConstraint.activate([
                c.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 28 + CGFloat(col) * (156 + gx)),
                c.topAnchor.constraint(equalTo: body.topAnchor, constant: 88 + CGFloat(row) * (198 + gy)),
            ])
        }
        let check = NSButton(checkboxWithTitle: L("layout.every_launch"), target: self, action: #selector(toggleLaunch(_:)))
        check.state = UserDefaults.standard.bool(forKey: App.showOnLaunchKey) ? .on : .off
        check.translatesAutoresizingMaskIntoConstraints = false
        let auto = NSButton(checkboxWithTitle: L("layout.auto"), target: self, action: #selector(toggleAuto(_:)))
        auto.state = App.autoOn ? .on : .off
        auto.translatesAutoresizingMaskIntoConstraints = false
        let foot = label(L("layout.foot"), size: 12, color: Theme.text3)
        body.addSubview(check); body.addSubview(auto); body.addSubview(foot)
        NSLayoutConstraint.activate([
            check.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 28), check.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -20),
            auto.leadingAnchor.constraint(equalTo: check.trailingAnchor, constant: 20), auto.centerYAnchor.constraint(equalTo: check.centerYAnchor),
            foot.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -28), foot.centerYAnchor.constraint(equalTo: check.centerYAnchor),
        ])
        setHi(hi)
        setAccessibilityRole(.group); setAccessibilityLabel(L("layout.ax"))
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setHi(_ i: Int) { hi = max(0, min(cards.count - 1, i)); for (k, c) in cards.enumerated() { c.selected = k == hi } }
    @objc private func toggleLaunch(_ b: NSButton) {
        UserDefaults.standard.set(b.state == .on, forKey: App.showOnLaunchKey)
        window?.makeFirstResponder(self)
    }
    @objc private func toggleAuto(_ b: NSButton) {
        if (b.state == .on) != App.autoOn { app?.toggleAutoLayout() }
        window?.makeFirstResponder(self)
    }
    private func choose(_ id: LayoutID) {
        UserDefaults.standard.set(true, forKey: App.chosenKey)
        app?.switchLayout(id, force: true)
        dismiss()
    }
    override func keyDown(with e: NSEvent) {
        let all = LayoutID.allCases
        switch e.keyCode {
        case 53: // esc: keep what is there (A on the very first run)
            if firstRun { UserDefaults.standard.set(true, forKey: App.chosenKey); app?.applyLayout(app?.curLayout ?? .A, force: true) }
            dismiss(); return
        case 36, 76: choose(all[hi]); return
        case 123: setHi(hi - 1); return
        case 124: setHi(hi + 1); return
        case 125: setHi(hi + LayoutChooser.cols < all.count ? hi + LayoutChooser.cols : hi); return
        case 126: setHi(hi - LayoutChooser.cols >= 0 ? hi - LayoutChooser.cols : hi); return
        default: break
        }
        if let ch = e.charactersIgnoringModifiers?.lowercased(), ch.count == 1 {
            if let l = LayoutID.forKey(ch) { choose(l); return }
            if let n = Int(ch), n >= 1, n <= all.count { choose(all[n - 1]); return }
        }
        super.keyDown(with: e)
    }
    override func mouseDown(with e: NSEvent) {
        if let c = cardView, c.frame.contains(convert(e.locationInWindow, from: nil)) { return }
        if firstRun { UserDefaults.standard.set(true, forKey: App.chosenKey) }
        dismiss()
    }
    override var mouseDownCanMoveWindow: Bool { false }

    func dismiss() {
        LayoutChooser.current = nil
        let done = onDone; onDone = nil
        let end = { [weak self] in
            if let w = self?.window, let a = self?.app, w.firstResponder === self, a.tabs.indices.contains(a.cur) { w.makeFirstResponder(a.tab.web) }
            self?.removeFromSuperview(); done?()
        }
        if !reduceMotion { NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; self.animator().alphaValue = 0 }, completionHandler: end) } else { end() }
    }
}
