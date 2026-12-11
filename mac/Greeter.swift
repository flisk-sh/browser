import Cocoa

// Welcome greeter and language picker. One overlay: a greeting that cycles through languages ("Hello", "Вітаємо", "مرحبا", ...),
// a search field, and a grid of languages. Picking one applies it live (Localizer.choose) and says honestly what you got:
// a catalog, the nearest catalog, or English. Everything is local; nothing is sent anywhere.

/// First strong script of a string, used so two neighbouring greetings never share a script.
private func scriptBucket(_ s: String) -> Int {
    for u in s.unicodeScalars where u.properties.isAlphabetic { return u.value < 0x250 ? 0 : Int(u.value >> 7) }
    return 0
}

final class LangCell: Pressable {
    let g: Greeting
    init(_ g: Greeting, tier: String?, isCurrent: Bool, fallbackName: String?) {
        self.g = g
        super.init()
        radius = 10; stroke = isCurrent ? Theme.ok : Theme.cardBorder; strokeWidth = isCurrent ? 2 : 1; rest = Theme.cardBGAlt
        let rtl = g.rtl
        let native = label(g.native, size: 15, weight: .semibold); native.alignment = rtl ? .right : .left
        native.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
        let hello = label(g.greeting, size: 13, color: Theme.text2); hello.alignment = rtl ? .right : .left
        hello.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
        let en = label(g.name, size: 11, color: Theme.text3)
        let iconName = tier == "reviewed" ? "checkmark.seal" : (tier != nil ? "gearshape" : "globe")
        let icon = NSImageView(image: sym(iconName, 11, .regular) ?? NSImage()); icon.contentTintColor = Theme.text3; icon.translatesAutoresizingMaskIntoConstraints = false
        let tipKey = tier == "reviewed" ? "lang.tip_reviewed" : (tier != nil ? "lang.tip_machine" : (fallbackName != nil ? "lang.tip_nearest" : "lang.tip_greeting_only"))
        toolTip = L(tipKey, ["name": fallbackName ?? ""])
        [native, hello, en, icon].forEach(addSubview)
        NSLayoutConstraint.activate([
            native.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), native.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -26),
            native.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            hello.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), hello.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            hello.topAnchor.constraint(equalTo: native.bottomAnchor, constant: 1),
            en.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), en.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            en.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            icon.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9), icon.topAnchor.constraint(equalTo: topAnchor, constant: 10),
        ])
        setAccessibilityRole(.button); setAccessibilityLabel("\(g.native), \(g.name)")
    }
    required init?(coder: NSCoder) { fatalError() }
}

final class Flip2: NSView { override var isFlipped: Bool { true } }

final class LanguagePicker: Surface, NSTextFieldDelegate {
    static weak var current: LanguagePicker?
    weak var app: App?
    var onDone: (() -> Void)?
    private var timer: Timer?
    private var order: [Greeting] = []
    private var pos = 0
    private var paused = false { didSet { pauseBtn.setSymbol(paused ? "play.fill" : "pause.fill", L(paused ? "lang.play" : "lang.pause"), size: 12) } }
    private let hello = NSTextField(labelWithString: "")
    private let caption = label("", size: 13, color: Theme.text2)
    private let heading = label("", size: 13, weight: .semibold, color: Theme.text2)
    private let search = NSTextField()
    private let scroll = NSScrollView()
    private let doc = Flip2()
    private let foot = label("", size: 11, color: Theme.text3)
    private let pauseBtn = HoverButton(symbol: "pause.fill", key: "lang.pause", size: 12, box: 26)
    private let nextBtn = HoverButton(symbol: "arrow.right", key: "lang.next", size: 12, box: 26)
    private let closeBtn = HoverButton(symbol: "xmark", key: "tip.close", size: 13, box: 26)
    private var cells: [LangCell] = [], headers: [NSTextField] = []
    private weak var card: Surface?
    private var currentCode = ""
    private var obs: NSObjectProtocol?

    // MARK: show

    static func show(in root: NSView, app: App, onDone: (() -> Void)? = nil) {
        if let c = current { c.dismiss(animated: false) }
        let p = LanguagePicker(); current = p; p.app = app; p.onDone = onDone
        if let t = TipModal.current { t.dismiss(animated: false) }
        root.addSubview(p)
        NSLayoutConstraint.activate([p.leadingAnchor.constraint(equalTo: root.leadingAnchor), p.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                                     p.topAnchor.constraint(equalTo: root.topAnchor), p.bottomAnchor.constraint(equalTo: root.bottomAnchor)])
        root.layoutSubtreeIfNeeded()
        p.alphaValue = 0
        root.window?.makeFirstResponder(p.search)
        NSAnimationContext.runAnimationGroup { $0.duration = reduceMotion ? 0 : 0.15; p.animator().alphaValue = 1 }
        p.startCycle()
    }

    override init() {
        super.init()
        fill = Theme.scrim
        let card = Surface(); card.fill = Theme.cardBG; card.stroke = Theme.cardBorder; card.radius = 16; card.drop = (0.5, 30, -10); self.card = card
        addSubview(card)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor), card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 760),
            card.heightAnchor.constraint(equalToConstant: 580),
            card.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 20), card.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -20),
        ])
        heading.alignment = .center; LocalizedTip.text(heading, "lang.title")
        hello.font = .systemFont(ofSize: 56, weight: .light); hello.textColor = Theme.text; hello.alignment = .center
        hello.translatesAutoresizingMaskIntoConstraints = false; hello.lineBreakMode = .byTruncatingTail; hello.maximumNumberOfLines = 1
        hello.setAccessibilityElement(false)       // would announce every 1.4 s otherwise
        caption.alignment = .center; caption.setAccessibilityElement(false)
        search.isBordered = false; search.drawsBackground = false; search.focusRingType = .none; search.font = .systemFont(ofSize: 14)
        search.placeholderString = L("lang.search"); search.delegate = self; search.translatesAutoresizingMaskIntoConstraints = false
        search.setAccessibilityLabel(L("lang.search"))
        let sbox = Surface(); sbox.fill = Theme.fieldBG; sbox.stroke = Theme.cardBorder; sbox.radius = 9
        let mag = NSImageView(image: sym("magnifyingglass", 13) ?? NSImage()); mag.contentTintColor = Theme.text2; mag.translatesAutoresizingMaskIntoConstraints = false
        sbox.addSubview(mag); sbox.addSubview(search)
        scroll.documentView = doc; scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        foot.alignment = .center
        pauseBtn.onClick = { [weak self] in self?.paused.toggle() }
        nextBtn.onClick = { [weak self] in self?.advance(manual: true) }
        closeBtn.onClick = { [weak self] in self?.dismiss() }
        let ctrls = NSStackView(views: [pauseBtn, nextBtn]); ctrls.spacing = 4; ctrls.translatesAutoresizingMaskIntoConstraints = false
        [heading, hello, caption, ctrls, sbox, scroll, foot, closeBtn].forEach { card.addSubview($0) }
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: card.topAnchor, constant: 20), heading.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            closeBtn.topAnchor.constraint(equalTo: card.topAnchor, constant: 14), closeBtn.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            hello.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 10), hello.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 40),
            hello.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -40), hello.heightAnchor.constraint(equalToConstant: 76),
            caption.topAnchor.constraint(equalTo: hello.bottomAnchor, constant: 0), caption.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            ctrls.centerYAnchor.constraint(equalTo: caption.centerYAnchor), ctrls.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -24),
            sbox.topAnchor.constraint(equalTo: caption.bottomAnchor, constant: 16), sbox.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 24),
            sbox.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -24), sbox.heightAnchor.constraint(equalToConstant: 34),
            mag.leadingAnchor.constraint(equalTo: sbox.leadingAnchor, constant: 12), mag.centerYAnchor.constraint(equalTo: sbox.centerYAnchor),
            search.leadingAnchor.constraint(equalTo: mag.trailingAnchor, constant: 8), search.trailingAnchor.constraint(equalTo: sbox.trailingAnchor, constant: -12),
            search.centerYAnchor.constraint(equalTo: sbox.centerYAnchor),
            scroll.topAnchor.constraint(equalTo: sbox.bottomAnchor, constant: 10), scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 24),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -24), scroll.bottomAnchor.constraint(equalTo: foot.topAnchor, constant: -8),
            foot.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 24), foot.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -24),
            foot.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
        ])
        setAccessibilityRole(.group); setAccessibilityLabel(L("lang.title"))
        currentCode = Localizer.shared.code
        buildOrder(); rebuildGrid(filter: "")
        obs = NotificationCenter.default.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.startCycle() }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with e: NSEvent) {
        if let c = card, c.frame.contains(convert(e.locationInWindow, from: nil)) { return }
        dismiss()
    }

    // MARK: greeting cycle

    /// System language first, English second, then a stable shuffle (seeded by the day) that never puts two entries of one script side by side.
    private func buildOrder() {
        let all = Localizer.shared.greetings
        guard !all.isEmpty else { return }
        var rng = SeededRNG(seed: UInt64(Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 1))
        var rest = all.shuffled(using: &rng)
        var out: [Greeting] = []
        func take(_ code: String) { if let i = rest.firstIndex(where: { $0.code.lowercased() == code.lowercased() }) { out.append(rest.remove(at: i)) } }
        let sys = Locale.preferredLanguages.first.map { $0.replacingOccurrences(of: "_", with: "-") } ?? "en"
        if let r = Localizer.shared.resolve(sys) ?? Optional(String(sys.prefix(while: { $0 != "-" }))) { take(r) }
        take("en")
        while !rest.isEmpty {
            let last = out.last.map { scriptBucket($0.greeting) } ?? -1
            let i = rest.firstIndex { scriptBucket($0.greeting) != last } ?? 0
            out.append(rest.remove(at: i))
        }
        order = out; pos = 0
    }
    private func show(_ g: Greeting, animated: Bool) {
        let apply = { [self] in
            hello.stringValue = g.greeting
            hello.baseWritingDirection = g.rtl ? .rightToLeft : .leftToRight
            // shrink to fit: 56 pt down to 28 pt
            var size: CGFloat = 56; hello.font = .systemFont(ofSize: size, weight: .light)
            let maxW = (card?.bounds.width ?? 760) - 80
            while size > 28, (g.greeting as NSString).size(withAttributes: [.font: hello.font!]).width > maxW { size -= 4; hello.font = .systemFont(ofSize: size, weight: .light) }
            // glyph check: a greeting the system cannot draw shows its Latin form instead of empty boxes
            if !Self.canDraw(g.greeting, font: hello.font!), let l = g.latin { hello.stringValue = l }
            caption.stringValue = g.native == g.name ? g.name : "\(g.native) · \(g.name)"
            caption.baseWritingDirection = .natural
            highlight(code: g.code)
        }
        if animated && !reduceMotion {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.22; hello.animator().alphaValue = 0 }) {
                apply(); NSAnimationContext.runAnimationGroup { $0.duration = 0.3; self.hello.animator().alphaValue = 1 }
            }
        } else { apply() }
    }
    private static func canDraw(_ s: String, font: NSFont) -> Bool {
        let f = CTFontCreateForString(font as CTFont, s as CFString, CFRange(location: 0, length: (s as NSString).length))
        return (CTFontCopyFullName(f) as String) != "LastResort"
    }
    func startCycle() {
        timer?.invalidate(); timer = nil
        guard !order.isEmpty else { return }
        if reduceMotion {   // one static greeting, manual next button only
            show(order[pos], animated: false); return
        }
        show(order[pos], animated: false)
        let t = Timer(timeInterval: 1.4, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.2; RunLoop.main.add(t, forMode: .common); timer = t
    }
    private func tick() {
        guard !paused, window?.isKeyWindow == true, window?.occlusionState.contains(.visible) == true else { return }
        if !search.stringValue.isEmpty { return }
        if scroll.isMouseInside || hello.isMouseInside || caption.isMouseInside { return }   // hovering the greeting or the grid pauses it
        advance(manual: false)
    }
    private func advance(manual: Bool) {
        guard !order.isEmpty else { return }
        pos = (pos + 1) % order.count
        show(order[pos], animated: !manual)
    }
    private func highlight(code: String) {
        for c in cells { c.stroke = c.g.code == code ? Theme.ok : (c.g.code == currentCode ? Theme.ok.withAlphaComponent(0.55) : Theme.cardBorder); c.strokeWidth = c.g.code == code ? 2 : 1 }
    }

    // MARK: grid

    private func fold(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }
    private func rebuildGrid(filter q: String) {
        cells.forEach { $0.removeFromSuperview() }; headers.forEach { $0.removeFromSuperview() }; cells = []; headers = []
        let L_ = Localizer.shared
        let needle = fold(q.trimmingCharacters(in: .whitespaces))
        let all = L_.greetings.filter { g in
            needle.isEmpty || [g.code, g.name, g.native, g.greeting, g.latin ?? ""].contains { fold($0).contains(needle) }
        }
        func hasCatalog(_ g: Greeting) -> Bool { L_.catalogs.contains { $0.code.lowercased() == g.code.lowercased() } }
        let withUI = all.filter(hasCatalog).sorted { $0.name < $1.name }
        let nearest = all.filter { !hasCatalog($0) && L_.resolve($0.code).map { $0 != "en" } == true }.sorted { $0.name < $1.name }
        let nearestSet = Set(nearest.map { $0.code })
        let only = all.filter { !hasCatalog($0) && !nearestSet.contains($0.code) }.sorted { $0.name < $1.name }
        let gap: CGFloat = 8, cw: CGFloat = 172, ch: CGFloat = 72, cols: CGFloat = 4
        var y: CGFloat = 0
        func section(_ titleKey: String, _ items: [Greeting]) {
            guard !items.isEmpty else { return }
            let h = label(Localizer.shared.caps(L(titleKey, ["n": items.count])), size: 11, weight: .semibold, color: Theme.text3)
            h.translatesAutoresizingMaskIntoConstraints = true; h.frame = NSRect(x: 2, y: y, width: 600, height: 16); doc.addSubview(h); headers.append(h); y += 22
            for (i, g) in items.enumerated() {
                let tier = L_.tierFor(g.code)
                let fb = hasCatalog(g) ? nil : L_.resolve(g.code).flatMap { c in L_.catalogs.first { $0.code == c }?.native }
                let cell = LangCell(g, tier: tier, isCurrent: g.code.lowercased() == currentCode.lowercased(), fallbackName: fb)
                cell.translatesAutoresizingMaskIntoConstraints = true
                let col = CGFloat(i % Int(cols)), row = CGFloat(i / Int(cols))
                cell.frame = NSRect(x: col * (cw + gap), y: y + row * (ch + gap), width: cw, height: ch)
                cell.onClick = { [weak self] in self?.pick(g) }
                doc.addSubview(cell); cells.append(cell)
            }
            y += CGFloat((items.count + Int(cols) - 1) / Int(cols)) * (ch + gap) + 8
        }
        section("lang.sec_ui", withUI); section("lang.sec_nearest", nearest); section("lang.sec_greeting", only)
        doc.frame = NSRect(x: 0, y: 0, width: cols * (cw + gap) - gap, height: max(y, 10))
        let nUI = L_.catalogs.count, nG = L_.greetings.count
        foot.stringValue = L("lang.footer", ["a": nUI, "b": nG]) + (all.isEmpty ? "" : "")
        if all.isEmpty { let n = label(L("lang.none"), size: 13, color: Theme.text3); n.frame = NSRect(x: 2, y: 4, width: 500, height: 18); n.translatesAutoresizingMaskIntoConstraints = true; doc.addSubview(n); headers.append(n) }
        highlight(code: order.indices.contains(pos) ? order[pos].code : "")
    }
    override var acceptsFirstResponder: Bool { true }
    /// Esc closes the picker wherever focus is; the search field also handles it through its delegate.
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 { dismiss(); return }
        super.keyDown(with: e)
    }
    func controlTextDidChange(_ n: Notification) { rebuildGrid(filter: search.stringValue) }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.insertNewline(_:)) { if let f = cells.first { pick(f.g) }; return true }
        if sel == #selector(NSResponder.cancelOperation(_:)) { dismiss(); return true }
        return false
    }

    // MARK: choosing

    private func pick(_ g: Greeting) {
        let L_ = Localizer.shared
        let own = L_.catalogs.first { $0.code.lowercased() == g.code.lowercased() }
        L_.choose(g.code)
        currentCode = g.code
        (app ?? NSApp.delegate as? App)?.applyDirection()
        let shown = L_.info
        if let o = own {
            if o.tier != "reviewed" && !UserDefaults.standard.bool(forKey: "lang.notice." + o.code) {
                UserDefaults.standard.set(true, forKey: "lang.notice." + o.code)
                ToastCenter.show(ToastSpec(title: L("lang.machine"), body: L_.english("lang.machine") ?? "", id: "lang"))
            } else { ToastCenter.show(ToastSpec(body: L("lang.applied", ["native": o.native]), id: "lang")) }
        } else if let s = shown, s.code != "en" {
            ToastCenter.show(ToastSpec(body: L("lang.fallback", ["requested": g.native, "shown": s.native]), id: "lang"))
        } else {
            ToastCenter.show(ToastSpec(body: L("lang.unavailable", ["requested": g.native]), id: "lang"))
        }
        if own == nil { offerTranslation(g) }
        UserDefaults.standard.set(true, forKey: "greeter.seen")
        dismiss()
    }

    /// Only where macOS reports the pair as supported. Nothing leaves this Mac except the system's own language-pack download, after the person agrees.
    private func offerTranslation(_ g: Greeting) {
        guard let root = window?.contentView else { return }
        OnDeviceTranslate.availability(g.code) { offer in
            guard offer != .none else { return }
            let body = L(offer == .download ? "lang.translate_offer_dl" : "lang.translate_offer", ["requested": g.native])
            var spec = ToastSpec(body: body, id: "lang-translate")
            spec.actionTitle = L("lang.translate_action"); spec.sticky = true
            spec.action = {
                ToastCenter.show(ToastSpec(body: L("lang.translating", ["requested": g.native]), id: "lang-translate"))
                OnDeviceTranslate.run(code: g.code, g: g, in: root) { ok in
                    if ok { Localizer.shared.choose(g.code); (NSApp.delegate as? App)?.applyDirection()
                        ToastCenter.show(ToastSpec(title: L("lang.machine"), body: Localizer.shared.english("lang.machine") ?? "", id: "lang-translate"))
                    } else { ToastCenter.show(ToastSpec(body: L("lang.translate_failed", ["requested": g.native]), id: "lang-translate")) }
                }
            }
            ToastCenter.show(spec)
        }
    }

    func dismiss(animated: Bool = true) {
        UserDefaults.standard.set(true, forKey: "greeter.seen")
        timer?.invalidate(); timer = nil
        if let o = obs { NotificationCenter.default.removeObserver(o); obs = nil }
        if LanguagePicker.current === self { LanguagePicker.current = nil }
        let end = { [weak self] in self?.removeFromSuperview(); self?.onDone?(); self?.onDone = nil }
        if animated && !reduceMotion { NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; self.animator().alphaValue = 0 }, completionHandler: end) } else { end() }
    }
}

private extension NSView {
    var isMouseInside: Bool {
        guard let w = window else { return false }
        return bounds.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil))
    }
}

struct SeededRNG: RandomNumberGenerator {
    var s: UInt64
    init(seed: UInt64) { s = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
}

// MARK: App glue

extension App {
    @objc func showLanguage() {
        guard let root = window.contentView else { return }
        LanguagePicker.show(in: root, app: self)
    }
    @objc func showWelcome() { showLanguage() }

    /// Flip the whole window's layout direction. Leading/trailing constraints mirror; hand-placed bits are adjusted here.
    func applyDirection() {
        let rtl = Localizer.shared.isRTL
        // The window frame (sidebar left, page card right) is hand-placed and stays put; the content inside each region mirrors.
        rootView?.userInterfaceLayoutDirection = .leftToRight
        let d: NSUserInterfaceLayoutDirection = rtl ? .rightToLeft : .leftToRight
        sideView?.userInterfaceLayoutDirection = d; toolbar.userInterfaceLayoutDirection = d; statusBar.userInterfaceLayoutDirection = d
        spaceLead?.constant = 76
        toolbarTrail?.constant = -10
        if !sideShown { toolbar.lead.constant = Localizer.shared.isRTL ? 12 : 116 }
        bar.baseWritingDirection = .leftToRight                // URLs are always left-to-right
        bar.alignment = rtl ? .right : .left
        rootView?.needsLayout = true
    }

    func observeLanguage() {
        applyDirection()
        NotificationCenter.default.addObserver(forName: Localizer.didChange, object: nil, queue: .main) { [weak self] _ in self?.relocalize() }
    }

    /// Re-set every string that is not rebuilt on show. Menus, sidebar, status bar, palette, popovers.
    func relocalize() {
        applyDirection()
        buildMenu()
        reloadSidebar()
        statusBar.relocalize()
        (bar.cell as? NSTextFieldCell)?.placeholderString = L("url.placeholder")
        palette.relocalize()
        refreshChrome()
        for p in [portsPop, connectionsPop, resourcesPop, updatesPop, remotePop, usagePop] as [NSPopover] where p.isShown { p.performClose(nil) }
        if plus.isShown { plus.performClose(nil) }
        if toolsPop.isShown { toolsPop.performClose(nil) }
        portsPop = PortsPopover(app: self); connectionsPop = ConnectionsPopover(app: self)
        resourcesPop = ResourcesPopover(app: self); updatesPop = UpdatesPopover(app: self); remotePop = RemotePopover(app: self); usagePop = UsagePopover(app: self)
        plus = PlusPopover(app: self)
        toolsPop = ToolsPopover(app: self)
        spaceBtn.title = curSpace.name
    }
}
