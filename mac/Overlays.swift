import Cocoa

// Toasts, first-run tip, keycaps, and the cmd+K command palette. All overlays live inside the main window.

// MARK: toast

struct ToastSpec {
    var title: String? = nil
    var body: String
    var linkTitle: String? = nil, link: URL? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var sticky = false
    var id: String? = nil
}

func pill(_ title: String, height: CGFloat, size: CGFloat, radius: CGFloat) -> HoverButton {
    let b = HoverButton(frame: .zero)
    b.restFill = Theme.primaryBtnBG; b.hoverFill = Theme.primaryBtnBG.withAlphaComponent(0.85)
    b.layer?.cornerRadius = radius
    b.attributedTitle = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: Theme.primaryBtnFG])
    b.heightAnchor.constraint(equalToConstant: height).isActive = true
    b.setAccessibilityLabel(title)
    return b
}

final class ToastView: Surface {
    let spec: ToastSpec
    var onClose: () -> Void
    private var timer: Timer?
    var removed = false          // guards against double removal (timer + close button + replace-by-id)
    func stopTimer() { timer?.invalidate() }
    private var tracking: NSTrackingArea?
    init(_ s: ToastSpec, onClose: @escaping () -> Void) {
        spec = s; self.onClose = onClose
        super.init()
        fill = Theme.cardBG; stroke = Theme.cardBorder; radius = 12
        drop = (0.35, 16, -4)
        let textW: CGFloat = 340 - 32 - 24
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        if let t = s.title {
            let l = NSTextField(wrappingLabelWithString: t); l.font = .systemFont(ofSize: 15, weight: .semibold); l.textColor = Theme.text
            l.preferredMaxLayoutWidth = textW; stack.addArrangedSubview(l)
        }
        let b = NSTextField(wrappingLabelWithString: s.body); b.font = .systemFont(ofSize: 14); b.textColor = s.title == nil ? Theme.text : Theme.text2
        b.preferredMaxLayoutWidth = textW; stack.addArrangedSubview(b)
        if let lt = s.linkTitle, let url = s.link {
            let l = HoverButton(frame: .zero); l.hoverFill = nil
            l.attributedTitle = NSAttributedString(string: lt, attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: Theme.text2, .underlineStyle: NSUnderlineStyle.single.rawValue])
            l.onClick = { NSWorkspace.shared.open(url) }
            stack.addArrangedSubview(l); stack.setCustomSpacing(12, after: b)
        }
        if let at = s.actionTitle {
            let p = pill(at, height: 34, size: 14, radius: 8)
            p.onClick = { [weak self] in s.action?(); self?.onClose() }
            stack.addArrangedSubview(p); stack.setCustomSpacing(16, after: stack.arrangedSubviews[stack.arrangedSubviews.count - 2])
            p.widthAnchor.constraint(equalToConstant: 340 - 32).isActive = true
        }
        let x = HoverButton(symbol: "xmark", key: "tip.dismiss", size: 11, weight: .semibold, box: 20)
        x.onClick = { [weak self] in self?.onClose() }
        addSubview(stack); addSubview(x)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 340),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 16), stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16), stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            x.topAnchor.constraint(equalTo: topAnchor, constant: 12), x.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
        setAccessibilityRole(.group); setAccessibilityLabel(s.title ?? s.body)
        arm()
    }
    required init?(coder: NSCoder) { fatalError() }
    func arm() {
        timer?.invalidate()
        if spec.sticky || spec.action != nil { return }
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in self?.onClose() }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
        addTrackingArea(t); tracking = t
    }
    override func mouseEntered(with e: NSEvent) { timer?.invalidate() }
    override func mouseExited(with e: NSEvent) { arm() }
    deinit { timer?.invalidate() }
}

/// Tells VoiceOver about a transient message. `announce` is the seam self-tests swap. The same text within 2 s is spoken once.
enum A11y {
    static var announce: (String) -> Void = { text in
        guard let app = NSApp else { return }
        NSAccessibility.post(element: app, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
    private static var last = "", lastAt = Date.distantPast
    static func say(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return }
        let now = Date()
        if t == last && now.timeIntervalSince(lastAt) < 2 { return }
        last = t; lastAt = now
        announce(t)
    }
}

enum ToastCenter {
    static weak var host: NSView?
    static weak var statusBar: NSView?
    private static var stack: NSStackView?
    private static var byID: [String: ToastView] = [:]

    private static func ensureStack() -> NSStackView? {
        if let s = stack { return s }
        guard let h = host else { return nil }
        let s = NSStackView(); s.orientation = .vertical; s.alignment = .trailing; s.spacing = 8
        s.translatesAutoresizingMaskIntoConstraints = false
        h.addSubview(s)
        var cs = [s.trailingAnchor.constraint(equalTo: h.trailingAnchor, constant: -14)]
        cs.append(statusBar.map { s.bottomAnchor.constraint(equalTo: $0.topAnchor, constant: -14) } ?? s.bottomAnchor.constraint(equalTo: h.bottomAnchor, constant: -14))
        NSLayoutConstraint.activate(cs)
        stack = s; return s
    }
    static func show(_ spec: ToastSpec) {
        guard let s = ensureStack() else { return }
        A11y.say([spec.title, spec.body].compactMap { $0 }.joined(separator: ". "))
        if let id = spec.id, let old = byID[id] { remove(old, animated: false) }
        var tv: ToastView!
        tv = ToastView(spec) { [weak s] in if let t = tv, s != nil { remove(t, animated: true) } }
        if let id = spec.id { byID[id] = tv }
        tv.alphaValue = 0
        s.addArrangedSubview(tv)
        host?.addSubview(s, positioned: .above, relativeTo: nil)
        NSAnimationContext.runAnimationGroup { $0.duration = reduceMotion ? 0 : 0.18; tv.animator().alphaValue = 1 }
    }
    static func isShowing(id: String) -> Bool { byID[id].map { !$0.removed } ?? false }
    static func dismiss(id: String) { if let t = byID[id] { remove(t, animated: true) } }
    private static func remove(_ t: ToastView, animated: Bool) {
        guard !t.removed else { return }
        t.removed = true; t.stopTimer()
        if let id = t.spec.id, byID[id] === t { byID[id] = nil }
        let done = { if let s = stack, s.arrangedSubviews.contains(t) { s.removeArrangedSubview(t) }; t.removeFromSuperview() }
        if !animated { done(); return }
        NSAnimationContext.runAnimationGroup({ $0.duration = reduceMotion ? 0 : 0.14; t.animator().alphaValue = 0 }, completionHandler: done)
    }
}

// MARK: keycap

final class Keycap: Surface {
    init(_ text: String, size: CGFloat = 15, h: CGFloat = 30) {
        super.init()
        fill = Theme.keycapBG; radius = h > 25 ? 7 : 5
        let l = label(text, size: size, weight: .medium)
        addSubview(l)
        NSLayoutConstraint.activate([
            l.centerXAnchor.constraint(equalTo: centerXAnchor), l.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: h), widthAnchor.constraint(greaterThanOrEqualToConstant: h),
            leadingAnchor.constraint(lessThanOrEqualTo: l.leadingAnchor, constant: -8),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

// MARK: palette data

struct PaletteItem {
    enum Kind { case tab, command, create }
    var id: String, kind: Kind
    var title: String, subtitle: String? = nil
    var symbol: String? = nil, shortcut: String? = nil
    var keywords: [String] = []
    var isCurrent = false, isPinned = false
    var used = Date.distantPast
    var run: () -> Void = {}
}

enum Fuzzy {
    static func score(_ q: String, in s: String) -> Int? {
        let qc = Array(q.lowercased()), sc = Array(s.lowercased())
        if qc.isEmpty { return 0 }
        var qi = 0, score = 0, prev = -2, skipped = 0
        for i in 0..<sc.count {
            if qi == qc.count { break }
            if sc[i] == qc[qi] {
                if prev == i - 1 { score += 5 }
                if i == 0 || " -/.".contains(sc[i - 1]) { score += 10 }
                prev = i; qi += 1
            } else { skipped += 1 }
        }
        if qi < qc.count { return nil }
        if sc.starts(with: qc) { score += 15 }
        return score - skipped
    }
}

/// Draws a palette row: glyph column, title, subtitle, shortcut. Draw-based so the selection and dashed border follow appearance.
final class PaletteRow: NSView {
    static let reuseID = NSUserInterfaceItemIdentifier("palette.row")
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // the first click on an inactive window must work, not just activate it

    var item: PaletteItem?
    var selected = false { didSet { needsDisplay = true } }
    var onHover: (() -> Void)?, onClick: (() -> Void)?
    var mock = false
    private var tracking: NSTrackingArea?
    func configure(_ it: PaletteItem, selected: Bool) { item = it; self.selected = selected; needsDisplay = true }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { mock ? nil : super.hitTest(p) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
        addTrackingArea(t); tracking = t
    }
    override func mouseMoved(with e: NSEvent) { onHover?() }
    override func mouseEntered(with e: NSEvent) { onHover?() }
    override func mouseDown(with e: NSEvent) { onClick?() }
    override func draw(_ r: NSRect) {
        guard let it = item else { return }
        let box = bounds.insetBy(dx: 8, dy: 1)
        let path = NSBezierPath(roundedRect: box, xRadius: 9, yRadius: 9)
        if selected { Theme.fieldRowSel.setFill(); path.fill() }
        if it.kind == .create {
            let p = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
            p.lineWidth = 1; p.setLineDash([4, 3], count: 2, phase: 0); Theme.cardBorder.setStroke(); p.stroke()
        }
        // glyph, centered in a 36pt column
        let rtl = Localizer.shared.isRTL
        let cx = rtl ? box.maxX - 22 : box.minX + 22, cy = bounds.midY
        switch it.kind {
        case .tab:
            let d = NSRect(x: cx - 4, y: cy - 4, width: 8, height: 8)
            if it.isCurrent { Theme.ok.setFill(); NSBezierPath(ovalIn: d).fill() }
            else if it.isPinned { let o = NSBezierPath(ovalIn: d.insetBy(dx: 0.75, dy: 0.75)); o.lineWidth = 1.5; Theme.warn.setStroke(); o.stroke() }
            else { Theme.text3.setFill(); NSBezierPath(ovalIn: d).fill() }
        case .command:
            if let n = it.symbol, let img = sym(n, 14) {
                let tinted = img.tinted(Theme.text2)
                tinted.draw(in: NSRect(x: cx - 9, y: cy - 9, width: 18, height: 18).fitting(tinted.size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        case .create:
            let c = NSBezierPath(ovalIn: NSRect(x: cx - 11, y: cy - 11, width: 22, height: 22).insetBy(dx: 0.5, dy: 0.5))
            c.lineWidth = 1; c.setLineDash([3, 2], count: 2, phase: 0); Theme.text3.setStroke(); c.stroke()
            if let img = sym("plus", 11, .semibold)?.tinted(Theme.text2) {
                img.draw(in: NSRect(x: cx - 6, y: cy - 6, width: 12, height: 12).fitting(img.size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
        var lo = rtl ? box.minX + 14 : box.minX + 48, hi = rtl ? box.maxX - 48 : box.maxX - 14
        if let sc = it.shortcut {   // shortcuts stay left-to-right; in a right-to-left layout they sit at the left edge
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: Theme.text3]
            let s = NSAttributedString(string: sc, attributes: a), w = s.size().width
            if rtl { s.draw(at: NSPoint(x: lo, y: cy - s.size().height / 2)); lo += w + 10 } else { s.draw(at: NSPoint(x: hi - w, y: cy - s.size().height / 2)); hi -= w + 10 }
        }
        let tx = lo
        let w = max(20, hi - lo)
        let ta: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14.5, weight: .medium), .foregroundColor: Theme.text]
        let sa: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.text3]
        let ps = NSMutableParagraphStyle(); ps.lineBreakMode = .byTruncatingTail; ps.alignment = .natural; ps.baseWritingDirection = .natural
        let t = NSAttributedString(string: it.title, attributes: ta.merging([.paragraphStyle: ps]) { $1 })
        if let sub = it.subtitle, !sub.isEmpty {
            let s = NSAttributedString(string: sub, attributes: sa.merging([.paragraphStyle: ps]) { $1 })
            t.draw(in: NSRect(x: tx, y: cy - 19, width: w, height: 19)); s.draw(in: NSRect(x: tx, y: cy + 2, width: w, height: 16))
        } else { t.draw(in: NSRect(x: tx, y: cy - 9, width: w, height: 19)) }
    }
}

extension NSImage {
    func tinted(_ c: NSColor) -> NSImage {
        let i = NSImage(size: size, flipped: false) { r in
            self.draw(in: r); c.set(); r.fill(using: .sourceAtop); return true
        }
        return i
    }
}
extension NSRect {
    func fitting(_ s: NSSize) -> NSRect {
        let k = min(width / max(s.width, 1), height / max(s.height, 1), 1.4)
        let w = s.width * k, h = s.height * k
        return NSRect(x: midX - w / 2, y: midY - h / 2, width: w, height: h)
    }
}

final class PaletteTable: NSTableView { override var acceptsFirstResponder: Bool { false }; override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

final class PaletteView: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    enum Entry { case header(String), item(PaletteItem) }
    let panel = Surface()
    let field = NSTextField()
    let table = PaletteTable()
    let scroll = NSScrollView()
    var provider: ((String) -> [PaletteItem])!
    var onClose: (() -> Void)?
    private var entries: [Entry] = []
    private var sel = 0
    private var panelH: NSLayoutConstraint!, panelTop: NSLayoutConstraint!, listH: NSLayoutConstraint!
    var isOpen: Bool { superview != nil }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true; layer?.backgroundColor = Theme.scrimLight.cgColor
        panel.fill = Theme.fieldBG; panel.stroke = Theme.cardBorder; panel.radius = 14
        panel.drop = (0.45, 28, -12)
        let mag = NSImageView(image: sym("magnifyingglass", 15) ?? NSImage()); mag.contentTintColor = Theme.text2
        mag.translatesAutoresizingMaskIntoConstraints = false
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = .systemFont(ofSize: 17); field.placeholderAttributedString = NSAttributedString(
            string: L("pal.search"), attributes: [.font: NSFont.systemFont(ofSize: 17), .foregroundColor: Theme.text3])
        field.textColor = Theme.text; field.delegate = self; field.translatesAutoresizingMaskIntoConstraints = false
        field.setAccessibilityLabel(L("pal.search_ax"))
        let esc = Keycap("esc", size: 11, h: 22); esc.widthAnchor.constraint(equalToConstant: 38).isActive = true
        let line = Surface(); line.fill = Theme.hairline
        table.addTableColumn(NSTableColumn(identifier: .init("p"))); table.headerView = nil
        table.dataSource = self; table.delegate = self
        table.backgroundColor = .clear; table.selectionHighlightStyle = .none; table.intercellSpacing = .zero; table.style = .plain
        scroll.documentView = table; scroll.drawsBackground = false; scroll.hasVerticalScroller = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        [mag, field, esc, line, scroll].forEach { panel.addSubview($0) }
        addSubview(panel)
        panelH = panel.heightAnchor.constraint(equalToConstant: 100)
        panelTop = panel.topAnchor.constraint(equalTo: topAnchor, constant: 100)
        NSLayoutConstraint.activate([
            panel.centerXAnchor.constraint(equalTo: centerXAnchor), panel.widthAnchor.constraint(equalToConstant: 640),
            panelTop, panelH,
            mag.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 18), mag.topAnchor.constraint(equalTo: panel.topAnchor, constant: 18),
            field.leadingAnchor.constraint(equalTo: mag.trailingAnchor, constant: 12), field.centerYAnchor.constraint(equalTo: mag.centerYAnchor),
            field.trailingAnchor.constraint(equalTo: esc.leadingAnchor, constant: -12),
            esc.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -14), esc.centerYAnchor.constraint(equalTo: mag.centerYAnchor),
            line.topAnchor.constraint(equalTo: panel.topAnchor, constant: 52), line.heightAnchor.constraint(equalToConstant: 1),
            line.leadingAnchor.constraint(equalTo: panel.leadingAnchor), line.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -4),
        ])
        setAccessibilityRole(.group); setAccessibilityLabel(L("pal.ax"))
    }
    func relocalize() {
        field.placeholderAttributedString = NSAttributedString(string: L("pal.search"), attributes: [.font: NSFont.systemFont(ofSize: 17), .foregroundColor: Theme.text3])
        field.setAccessibilityLabel(L("pal.search_ax")); setAccessibilityLabel(L("pal.ax"))
    }
    required init?(coder: NSCoder) { fatalError() }

    func present(in root: NSView, focus w: NSWindow) {
        guard superview == nil else { return }
        root.addSubview(self)
        NSLayoutConstraint.activate([leadingAnchor.constraint(equalTo: root.leadingAnchor), trailingAnchor.constraint(equalTo: root.trailingAnchor),
                                     topAnchor.constraint(equalTo: root.topAnchor), bottomAnchor.constraint(equalTo: root.bottomAnchor)])
        panelTop.constant = min(120, root.bounds.height * 0.14)
        field.stringValue = ""; refilter()
        root.layoutSubtreeIfNeeded()
        alphaValue = 0
        w.makeFirstResponder(field)
        NSAnimationContext.runAnimationGroup { $0.duration = reduceMotion ? 0 : 0.12; self.animator().alphaValue = 1 }
    }
    func close() {
        guard superview != nil else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = reduceMotion ? 0 : 0.08; self.animator().alphaValue = 0 }) {
            self.removeFromSuperview(); self.onClose?()
        }
    }
    override func mouseDown(with e: NSEvent) { close() }
    override func mouseDragged(with e: NSEvent) {}
    override var mouseDownCanMoveWindow: Bool { false }

    func controlTextDidChange(_ n: Notification) { refilter() }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)): move(1); return true
        case #selector(NSResponder.moveUp(_:)): move(-1); return true
        case #selector(NSResponder.insertNewline(_:)): runSelected(); return true
        case #selector(NSResponder.cancelOperation(_:)): close(); return true
        default: return false
        }
    }
    private func itemRows() -> [Int] { entries.indices.filter { if case .item = entries[$0] { return true }; return false } }
    private func move(_ d: Int) {
        let r = itemRows(); guard !r.isEmpty else { return }
        let p = r.firstIndex(of: sel) ?? 0
        select(r[(p + d + r.count) % r.count], scroll: true)
    }
    private func select(_ i: Int, scroll doScroll: Bool) {
        guard i != sel || entries.indices.contains(i) else { return }
        let old = sel; sel = i
        table.reloadData(forRowIndexes: IndexSet([old, i].filter { entries.indices.contains($0) }), columnIndexes: IndexSet(integer: 0))
        if doScroll { table.scrollRowToVisible(i) }
    }
    private func runSelected() {
        guard entries.indices.contains(sel), case .item(let it) = entries[sel] else { return }
        close(); DispatchQueue.main.async { it.run() }
    }

    private func refilter() {
        let q = field.stringValue.trimmingCharacters(in: .whitespaces)
        let all = provider(q)
        entries = []
        if q.isEmpty {
            let tabs = all.filter { $0.kind == .tab }, cmds = all.filter { $0.kind == .command }
            if !tabs.isEmpty { entries.append(.header(L("pal.tabs"))); entries += tabs.map { .item($0) } }
            if !cmds.isEmpty { entries.append(.header(L("pal.commands"))); entries += cmds.map { .item($0) } }
        } else {
            var scored: [(PaletteItem, Int)] = []
            for it in all where it.kind != .create {
                let cands: [Int?] = [Fuzzy.score(q, in: it.title), Fuzzy.score(q, in: it.keywords.joined(separator: " ")).map { $0 - 3 },
                                     it.subtitle.flatMap { Fuzzy.score(q, in: $0) }.map { $0 - 5 }]
                guard let s = cands.compactMap({ $0 }).max() else { continue }
                scored.append((it, s + (it.isCurrent ? 3 : 0)))
            }
            scored.sort { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.used > $1.0.used }
            entries = scored.map { .item($0.0) } + all.filter { $0.kind == .create }.map { .item($0) }
        }
        sel = itemRows().first ?? 0
        table.reloadData()
        var h: CGFloat = 0
        for i in entries.indices { h += rowHeight(i) }
        let lh = min(max(h, 40), 364)
        panelH.constant = 52 + 1 + 4 + lh + 4
        table.scrollRowToVisible(0)
    }
    private func rowHeight(_ i: Int) -> CGFloat {
        switch entries[i] {
        case .header: return 28
        case .item(let it): return (it.subtitle?.isEmpty == false) ? 52 : 40
        }
    }
    func numberOfRows(in t: NSTableView) -> Int { entries.count }
    func tableView(_ t: NSTableView, heightOfRow r: Int) -> CGFloat { rowHeight(r) }
    func tableView(_ t: NSTableView, shouldSelectRow r: Int) -> Bool { false }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        switch entries[row] {
        case .header(let s):
            let v = NSView(); let l = label(s.uppercased(), size: 11, weight: .semibold, color: Theme.text3)
            v.addSubview(l)
            NSLayoutConstraint.activate([l.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 24), l.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -4)])
            return v
        case .item(let it):
            // reuse a row that scrolled off, as NSTableView intends; every field is set again below
            let r = (t.makeView(withIdentifier: PaletteRow.reuseID, owner: self) as? PaletteRow) ?? PaletteRow()
            r.identifier = PaletteRow.reuseID
            r.configure(it, selected: row == sel)
            r.onHover = { [weak self, weak r] in guard let s = self, r != nil, s.sel != row else { return }; s.select(row, scroll: false) }
            r.onClick = { [weak self] in self?.sel = row; self?.runSelected() }
            return r
        }
    }
}

// MARK: first-run tip

final class TipModal: Surface {
    static let seenKey = "tip.cmdk.seen"
    static weak var current: TipModal?
    private var timer: Timer?
    private var typed = 0, tick = 0
    private let query = label("", size: 14)
    var onDismiss: (() -> Void)?
    private weak var cardView: NSView?

    static func showIfFirstRun(in root: NSView) {
        if UserDefaults.standard.bool(forKey: seenKey) { return }
        show(in: root)
    }
    static func show(in root: NSView) {
        guard current == nil else { return }
        let m = TipModal(); current = m
        root.addSubview(m)
        NSLayoutConstraint.activate([m.leadingAnchor.constraint(equalTo: root.leadingAnchor), m.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                                     m.topAnchor.constraint(equalTo: root.topAnchor), m.bottomAnchor.constraint(equalTo: root.bottomAnchor)])
        m.alphaValue = 0
        root.window?.makeFirstResponder(m)
        NSAnimationContext.runAnimationGroup { $0.duration = reduceMotion ? 0 : 0.15; m.animator().alphaValue = 1 }
        m.timer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: true) { [weak m] _ in m?.step() }
    }
    override var acceptsFirstResponder: Bool { true }

    override init() {
        super.init()
        fill = Theme.scrim
        let card = Surface(); card.drop = (0.5, 30, -10); card.radius = 14
        let body = Surface(); body.radius = 14; body.clips = true; body.fill = Theme.cardBG
        let right = Surface(); right.fill = Theme.cardBGAlt
        let divider = Surface(); divider.fill = Theme.cardBorder
        let ring = Surface(); ring.stroke = Theme.cardBorder; ring.radius = 14; ring.passthrough = true
        cardView = card
        addSubview(card); card.addSubview(body); card.addSubview(ring); body.addSubview(right); body.addSubview(divider)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor), card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 760), card.heightAnchor.constraint(equalToConstant: 372),
        ])
        for v in [body, ring] { NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: card.leadingAnchor), v.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                                                              v.topAnchor.constraint(equalTo: card.topAnchor), v.bottomAnchor.constraint(equalTo: card.bottomAnchor)]) }
        NSLayoutConstraint.activate([
            right.trailingAnchor.constraint(equalTo: body.trailingAnchor), right.topAnchor.constraint(equalTo: body.topAnchor),
            right.bottomAnchor.constraint(equalTo: body.bottomAnchor), right.widthAnchor.constraint(equalToConstant: 380),
            divider.leadingAnchor.constraint(equalTo: right.leadingAnchor), divider.widthAnchor.constraint(equalToConstant: 1),
            divider.topAnchor.constraint(equalTo: body.topAnchor), divider.bottomAnchor.constraint(equalTo: body.bottomAnchor),
        ])
        // left pane
        let bulb = NSImageView(image: sym("lightbulb", 14) ?? NSImage()); bulb.contentTintColor = Theme.text2; bulb.translatesAutoresizingMaskIntoConstraints = false
        let tip = label(L("tip.label"), size: 13, color: Theme.text2)
        let t1 = label(L("tip.title"), size: 28, weight: .semibold)
        let with = label(L("tip.with"), size: 28, weight: .semibold)
        let chip = Surface(); chip.fill = Theme.inlineKeyBG; chip.radius = 8
        let chipL = label("⌘K", size: 15, weight: .semibold, color: .white); chip.addSubview(chipL)
        func para(_ s: String, _ size: CGFloat) -> NSTextField {
            let l = NSTextField(wrappingLabelWithString: s); l.font = .systemFont(ofSize: size); l.textColor = Theme.text2
            l.preferredMaxLayoutWidth = 308; l.translatesAutoresizingMaskIntoConstraints = false; return l
        }
        let p1 = para(L("tip.p1"), 15)
        let p2 = para(L("tip.p2"), 14)
        let got = pill(L("tip.got_it"), height: 38, size: 15, radius: 9)
        got.onClick = { [weak self] in self?.dismiss() }
        let x = HoverButton(symbol: "xmark", key: "tip.close", size: 14, box: 24)
        x.onClick = { [weak self] in self?.dismiss() }
        [bulb, tip, t1, with, chip, p1, p2, got].forEach { body.addSubview($0) }
        body.addSubview(x)
        NSLayoutConstraint.activate([
            bulb.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 36), bulb.topAnchor.constraint(equalTo: body.topAnchor, constant: 40),
            tip.leadingAnchor.constraint(equalTo: bulb.trailingAnchor, constant: 6), tip.centerYAnchor.constraint(equalTo: bulb.centerYAnchor),
            t1.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 36), t1.topAnchor.constraint(equalTo: bulb.bottomAnchor, constant: 16),
            with.leadingAnchor.constraint(equalTo: t1.leadingAnchor), with.topAnchor.constraint(equalTo: t1.bottomAnchor, constant: 6),
            chip.leadingAnchor.constraint(equalTo: with.trailingAnchor, constant: 10), chip.centerYAnchor.constraint(equalTo: with.centerYAnchor),
            chip.heightAnchor.constraint(equalToConstant: 34), chipL.centerYAnchor.constraint(equalTo: chip.centerYAnchor),
            chipL.leadingAnchor.constraint(equalTo: chip.leadingAnchor, constant: 10), chip.trailingAnchor.constraint(equalTo: chipL.trailingAnchor, constant: 10),
            p1.leadingAnchor.constraint(equalTo: t1.leadingAnchor), p1.topAnchor.constraint(equalTo: chip.bottomAnchor, constant: 18), p1.widthAnchor.constraint(equalToConstant: 308),
            p2.leadingAnchor.constraint(equalTo: t1.leadingAnchor), p2.topAnchor.constraint(equalTo: p1.bottomAnchor, constant: 10), p2.widthAnchor.constraint(equalToConstant: 308),
            got.leadingAnchor.constraint(equalTo: t1.leadingAnchor), got.widthAnchor.constraint(equalToConstant: 308), got.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -36),
            x.topAnchor.constraint(equalTo: body.topAnchor, constant: 18), x.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -18),
        ])
        // right pane: keycaps and mock palette
        let k1 = Keycap("⌘"), plus = label("+", size: 15, color: Theme.text2), k2 = Keycap("K")
        let caps = NSStackView(views: [k1, plus, k2]); caps.spacing = 12; caps.alignment = .centerY; caps.translatesAutoresizingMaskIntoConstraints = false
        let mock = Surface(); mock.fill = Theme.fieldBG; mock.stroke = Theme.cardBorder; mock.radius = 12; mock.passthrough = true
        let mag = NSImageView(image: sym("magnifyingglass", 13) ?? NSImage()); mag.contentTintColor = Theme.text2; mag.translatesAutoresizingMaskIntoConstraints = false
        let items = [PaletteItem(id: "m1", kind: .tab, title: "git workflow notes", subtitle: "github.com", isCurrent: true),
                     PaletteItem(id: "m2", kind: .tab, title: "Git - Documentation", subtitle: "git-scm.com"),
                     PaletteItem(id: "m3", kind: .create, title: L("cmd.open_q", ["q": "git"]))]
        var rowViews: [PaletteRow] = []
        for it in items { let r = PaletteRow(); r.mock = true; r.configure(it, selected: it.id == "m1"); r.translatesAutoresizingMaskIntoConstraints = false; rowViews.append(r) }
        let rows = NSStackView(views: rowViews); rows.orientation = .vertical; rows.spacing = 0; rows.translatesAutoresizingMaskIntoConstraints = false
        let mline = Surface(); mline.fill = Theme.hairline
        mock.addSubview(mag); mock.addSubview(query); mock.addSubview(mline); mock.addSubview(rows)
        right.addSubview(caps); right.addSubview(mock)
        NSLayoutConstraint.activate([
            caps.centerXAnchor.constraint(equalTo: right.centerXAnchor), caps.topAnchor.constraint(equalTo: right.topAnchor, constant: 56),
            mock.centerXAnchor.constraint(equalTo: right.centerXAnchor), mock.widthAnchor.constraint(equalToConstant: 330),
            mock.topAnchor.constraint(equalTo: caps.bottomAnchor, constant: 24),
            mag.leadingAnchor.constraint(equalTo: mock.leadingAnchor, constant: 14), mag.topAnchor.constraint(equalTo: mock.topAnchor, constant: 13),
            query.leadingAnchor.constraint(equalTo: mag.trailingAnchor, constant: 8), query.centerYAnchor.constraint(equalTo: mag.centerYAnchor),
            mline.topAnchor.constraint(equalTo: mock.topAnchor, constant: 40), mline.heightAnchor.constraint(equalToConstant: 1),
            mline.leadingAnchor.constraint(equalTo: mock.leadingAnchor), mline.trailingAnchor.constraint(equalTo: mock.trailingAnchor),
            rows.topAnchor.constraint(equalTo: mline.bottomAnchor, constant: 4), rows.leadingAnchor.constraint(equalTo: mock.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: mock.trailingAnchor), rows.bottomAnchor.constraint(equalTo: mock.bottomAnchor, constant: -6),
            rowViews[0].heightAnchor.constraint(equalToConstant: 52), rowViews[1].heightAnchor.constraint(equalToConstant: 52), rowViews[2].heightAnchor.constraint(equalToConstant: 40),
        ])
        setAccessibilityRole(.group); setAccessibilityLabel(L("tip.ax"))
    }
    required init?(coder: NSCoder) { fatalError() }

    private func step() {
        tick += 1
        let cycle = 3 + 8 + 1
        let p = tick % cycle
        typed = p <= 3 ? p : (p < 11 ? 3 : 0)
        query.stringValue = String("git".prefix(typed))
    }
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 || e.keyCode == 36 { dismiss() } else { super.keyDown(with: e) }
    }
    override func mouseDown(with e: NSEvent) {
        if let c = cardView, c.frame.contains(convert(e.locationInWindow, from: nil)) { return }
        dismiss()
    }
    override var mouseDownCanMoveWindow: Bool { false }

    func dismiss(animated: Bool = true) {
        UserDefaults.standard.set(true, forKey: TipModal.seenKey)
        timer?.invalidate(); timer = nil
        TipModal.current = nil
        let end = { [weak self] in self?.removeFromSuperview(); self?.onDismiss?() }
        if animated && !reduceMotion { NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; self.animator().alphaValue = 0 }, completionHandler: end) } else { end() }
    }
}
