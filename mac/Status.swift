import Cocoa
import WebKit

// Status-bar cluster: seven icon chips and their popovers (Ports, Remote, Connections, Resources, Updates).
// Popovers measure only while open; closed, nothing polls. All data is local except the button-only update check.

// MARK: shared bits

func hair() -> Surface {
    let s = Surface(); s.fill = Theme.hairline; s.heightAnchor.constraint(equalToConstant: 1).isActive = true; return s
}
func capsLabel(_ s: String, size: CGFloat = 11) -> NSTextField {
    let l = label("", size: size)
    var a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: Theme.text3]
    if Localizer.shared.allowsCaps { a[.kern] = 0.6 }   // letter-spacing breaks Arabic joining and Indic conjuncts
    l.attributedStringValue = NSAttributedString(string: Localizer.shared.caps(s), attributes: a)
    return l
}
func dotView(_ c: NSColor?, hollow: Bool = false, size: CGFloat = 8) -> Surface {
    let d = Surface(); d.radius = size / 2
    if hollow { d.stroke = c ?? Theme.text3; d.strokeWidth = 1.5 } else { d.fill = c }
    d.widthAnchor.constraint(equalToConstant: size).isActive = true; d.heightAnchor.constraint(equalToConstant: size).isActive = true
    return d
}
func setBtn(_ b: HoverButton, _ t: String, size: CGFloat = 13, weight: NSFont.Weight = .medium, color: NSColor = Theme.text) {
    let a = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
    b.attributedTitle = a
    b.constraints.filter { $0.identifier == "tw" }.forEach { b.removeConstraint($0) }
    let c = b.widthAnchor.constraint(equalToConstant: ceil(a.size().width) + 16); c.identifier = "tw"; c.isActive = true
    b.setAccessibilityLabel(t)
}
func textBtn(_ title: String, size: CGFloat = 13, weight: NSFont.Weight = .medium, color: NSColor = Theme.text, height: CGFloat = 24, _ f: (() -> Void)? = nil) -> HoverButton {
    let b = HoverButton(frame: .zero); b.imagePosition = .noImage; b.onClick = f
    b.heightAnchor.constraint(equalToConstant: height).isActive = true
    setBtn(b, title, size: size, weight: weight, color: color); return b
}
func iconBtn(_ symbol: String, _ tip: String, box: CGFloat = 24, _ f: @escaping () -> Void) -> HoverButton {
    let b = HoverButton(symbol: symbol, label: tip, size: 12, box: box); b.onClick = f; return b
}
/// Outlined full-width button (36 pt) with an optional 11 pt subtitle line.
final class OutlineButton: Pressable {
    let title = label("", size: 13, weight: .medium), sub = label("", size: 11, color: Theme.text3)
    init(_ t: String, _ action: @escaping () -> Void) {
        super.init(); radius = 8; stroke = Theme.cardBorder; onClick = action
        title.stringValue = t; title.alignment = .center
        let st = NSStackView(views: [title, sub]); st.orientation = .vertical; st.spacing = 1; st.alignment = .centerX; st.translatesAutoresizingMaskIntoConstraints = false
        addSubview(st)
        NSLayoutConstraint.activate([st.centerXAnchor.constraint(equalTo: centerXAnchor), st.centerYAnchor.constraint(equalTo: centerYAnchor),
                                     st.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 8)])
        heightC = heightAnchor.constraint(equalToConstant: 36); heightC.isActive = true
        sub.isHidden = true
        setAccessibilityRole(.button); setAccessibilityLabel(t)
    }
    required init?(coder: NSCoder) { fatalError() }
    private var heightC: NSLayoutConstraint!
    func setSub(_ s: String?) { sub.stringValue = s ?? ""; sub.isHidden = (s ?? "").isEmpty; heightC.constant = sub.isHidden ? 36 : 44 }
}

final class Flipped: NSView { override var isFlipped: Bool { true } }

/// Vertical list in a scroll view whose height follows its content up to `maxH`.
final class ScrollList: NSScrollView {
    let stack = NSStackView(); let doc = Flipped()
    let maxH: CGFloat
    init(maxH: CGFloat) {
        self.maxH = maxH
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        drawsBackground = false; hasVerticalScroller = true; autohidesScrollers = true; scrollerStyle = .overlay
        stack.orientation = .vertical; stack.spacing = 0; stack.alignment = .leading; stack.translatesAutoresizingMaskIntoConstraints = false
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack); documentView = doc
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: doc.topAnchor), stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor), stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
            doc.widthAnchor.constraint(equalTo: contentView.widthAnchor),
        ])
        let h = heightAnchor.constraint(equalToConstant: 0); h.isActive = true; hRef = h
    }
    required init?(coder: NSCoder) { fatalError() }
    private var hRef: NSLayoutConstraint!
    /// Replace the rows; `heights` are their fixed heights so the scroll view can size itself.
    func setRows(_ rows: [NSView], total: CGFloat) {
        stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        for r in rows { stack.addArrangedSubview(r); r.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        hRef.constant = min(maxH, max(total, 0))
        documentView?.scroll(NSPoint(x: 0, y: 0))
    }
}

/// A rounded row: optional dot, title (+subtitle), trailing views. Rows sit in a stack inset 8 pt from the popover edge.
func makeRow(height: CGFloat, dot: Surface?, title: NSTextField, sub: NSTextField?, trailing: [NSView], leftPad: CGFloat = 10) -> Pressable {
    let r = Pressable(); r.radius = 8
    let text = NSStackView(views: [title] + (sub.map { [$0] } ?? []))
    text.orientation = .vertical; text.spacing = 1; text.alignment = .leading; text.translatesAutoresizingMaskIntoConstraints = false
    let tr = NSStackView(views: trailing); tr.orientation = .horizontal; tr.spacing = 6; tr.alignment = .centerY; tr.translatesAutoresizingMaskIntoConstraints = false
    r.addSubview(text); r.addSubview(tr)
    for v in [title] + (sub.map { [$0] } ?? []) { v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
    var c = [r.heightAnchor.constraint(equalToConstant: height), text.centerYAnchor.constraint(equalTo: r.centerYAnchor),
             tr.trailingAnchor.constraint(equalTo: r.trailingAnchor, constant: -8), tr.centerYAnchor.constraint(equalTo: r.centerYAnchor),
             text.trailingAnchor.constraint(lessThanOrEqualTo: trailing.isEmpty ? r.trailingAnchor : tr.leadingAnchor, constant: -8)]
    if let d = dot {
        r.addSubview(d)
        c += [d.leadingAnchor.constraint(equalTo: r.leadingAnchor, constant: leftPad), d.centerYAnchor.constraint(equalTo: r.centerYAnchor),
              text.leadingAnchor.constraint(equalTo: d.trailingAnchor, constant: 10)]
    } else { c.append(text.leadingAnchor.constraint(equalTo: r.leadingAnchor, constant: leftPad)) }
    NSLayoutConstraint.activate(c)
    return r
}

/// Header: 14 pt symbol, title, right-aligned summary and actions, hairline underneath (41 pt in all).
final class PopHeader: NSView {
    let summary = label("", size: 12, color: Theme.text2)
    init(symbol: String, title: String, actions: [NSView] = []) {
        super.init(frame: .zero); translatesAutoresizingMaskIntoConstraints = false
        let icon = NSImageView(image: sym(symbol, 14, .medium) ?? NSImage()); icon.contentTintColor = Theme.text2; icon.translatesAutoresizingMaskIntoConstraints = false
        let t = label(title, size: 13, weight: .semibold)
        let acts = NSStackView(views: actions); acts.orientation = .horizontal; acts.spacing = 2; acts.translatesAutoresizingMaskIntoConstraints = false
        summary.alignment = .right
        let line = hair()
        [icon, t, summary, acts, line].forEach(addSubview)
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 41),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16), icon.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -0.5),
            t.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8), t.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            acts.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), acts.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            summary.trailingAnchor.constraint(equalTo: actions.isEmpty ? trailingAnchor : acts.leadingAnchor, constant: actions.isEmpty ? -16 : -8),
            summary.centerYAnchor.constraint(equalTo: icon.centerYAnchor), summary.leadingAnchor.constraint(greaterThanOrEqualTo: t.trailingAnchor, constant: 8),
            line.leadingAnchor.constraint(equalTo: leadingAnchor), line.trailingAnchor.constraint(equalTo: trailingAnchor), line.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

// MARK: chip

/// An icon whose layout box is its frame. A symbol image carries alignment insets, so a stack laid out by them put the glyph
/// 2 pt past the chip's right padding; the chip's padding is measured on the frame, so the frame is the layout box too.
final class FlatIcon: NSImageView {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
}

/// A text label whose layout box is its frame: a label cell's inset would otherwise push the chip's count 2 pt past its padding.
final class FlatLabel: NSTextField {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
}

final class StatusChip: Pressable {
    let icon = FlatIcon()
    let text: NSTextField = {
        let t = FlatLabel(labelWithString: "")
        t.font = .systemFont(ofSize: 11.5, weight: .semibold); t.textColor = Theme.text2
        t.translatesAutoresizingMaskIntoConstraints = false; t.lineBreakMode = .byTruncatingTail
        return t
    }()
    private let dotV = dotView(nil, size: 6), badgeV = dotView(Theme.warn, size: 6)
    var onSecondary: (() -> Void)?
    var base = ""
    var dotColor: NSColor? { didSet { dotV.fill = dotColor; dotV.isHidden = dotColor == nil } }
    var active = false { didSet { rest = active ? Theme.hoverStrong : nil } }

    init(symbol: String, label l: String) {
        super.init(); radius = 5; base = l
        icon.image = sym(symbol, 12, .medium, desc: l); icon.contentTintColor = Theme.text2; icon.translatesAutoresizingMaskIntoConstraints = false
        text.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold); text.isHidden = true
        dotV.isHidden = true; badgeV.isHidden = true
        let st = NSStackView(views: [icon, dotV, text]); st.orientation = .horizontal; st.spacing = 4; st.alignment = .centerY; st.translatesAutoresizingMaskIntoConstraints = false
        st.detachesHiddenViews = true   // a hidden dot or count keeps no gap, so the chip's width is its visible content plus padding
        addSubview(st); addSubview(badgeV)
        // The chip is its content plus 5 pt on each side, so the padding is equal for every glyph. A fixed 24 pt box with the
        // content pinned to both edges left a wider glyph overhanging the right side (5 pt left, 3 pt right); the 24 pt minimum
        // is a soft preference that yields to the padding rule.
        let minW = widthAnchor.constraint(greaterThanOrEqualToConstant: 24); minW.priority = .defaultHigh
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 20), minW,
            st.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5), st.centerYAnchor.constraint(equalTo: centerYAnchor),
            widthAnchor.constraint(equalTo: st.widthAnchor, constant: 10),
            badgeV.centerXAnchor.constraint(equalTo: icon.trailingAnchor, constant: 1), badgeV.centerYAnchor.constraint(equalTo: icon.topAnchor, constant: 1),
        ])
        // Content is never squeezed below its own width: a squeezed icon or label overhangs the row and breaks the chip's equal padding.
        for v in [icon, dotV, text] as [NSView] {
            v.setContentCompressionResistancePriority(.required, for: .horizontal)
            v.setContentHuggingPriority(.required, for: .horizontal)
        }
        st.setContentCompressionResistancePriority(.required, for: .horizontal); st.setHuggingPriority(.required, for: .horizontal)
        setAccessibilityRole(.button); setAccessibilityLabel(l)
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(count: Int?, text t: String?, tip: String, active a: Bool, badge: Bool) {
        let s = t ?? count.map(String.init) ?? ""
        text.stringValue = s; text.isHidden = s.isEmpty
        toolTip = tip; setAccessibilityLabel(s.isEmpty ? base : "\(base), \(s)"); setAccessibilityHelp(tip)
        if active != a { active = a }
        badgeV.isHidden = !badge
    }
    override func mouseUp(with e: NSEvent) {
        if e.modifierFlags.contains(.option), let s = onSecondary {
            let c = onClick; onClick = s; super.mouseUp(with: e); onClick = c
        } else { super.mouseUp(with: e) }
    }
    override func rightMouseDown(with e: NSEvent) { onSecondary?() }
}

// MARK: popover base

class StatusPopover: NSPopover, NSPopoverDelegate {
    unowned let app: App
    let host = NSVisualEffectView()
    let stack = NSStackView()
    var refreshEvery: TimeInterval = 0
    private(set) var open = false
    private var timer: Timer?
    private var built = false
    weak var chip: StatusChip?

    init(app: App, width: CGFloat) {
        self.app = app
        super.init()
        behavior = .transient; animates = !reduceMotion; delegate = self
        host.material = .popover; host.blendingMode = .behindWindow; host.state = .active
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 0; stack.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(stack)
        NSLayoutConstraint.activate([
            host.widthAnchor.constraint(equalToConstant: width),
            stack.leadingAnchor.constraint(equalTo: host.leadingAnchor), stack.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            stack.topAnchor.constraint(equalTo: host.topAnchor), stack.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
        let vc = NSViewController(); vc.view = host; contentViewController = vc
    }
    required init?(coder: NSCoder) { fatalError() }

    func build() {}
    func refresh() {}
    func closed() {}
    func addFull(_ v: NSView, inset: CGFloat = 0) {
        stack.addArrangedSubview(v); v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * inset).isActive = true
        if inset > 0 { stack.setCustomSpacing(0, after: v) }
    }
    func toggle(from c: StatusChip) {
        if isShown { performClose(nil); return }
        if PopoverToggle.justClosed(self) { return }
        chip = c
        show(relativeTo: c.bounds, of: c, preferredEdge: .maxY)
    }
    func popoverWillShow(_ n: Notification) {
        if !built { build(); built = true }
        open = true
        refresh()
        if refreshEvery > 0 {
            let t = Timer(timeInterval: refreshEvery, repeats: true) { [weak self] _ in if self?.isShown == true { self?.refresh() } }
            t.tolerance = 0.4; RunLoop.main.add(t, forMode: .common); timer = t
        }
        app.refreshChips()
    }
    func popoverDidClose(_ n: Notification) {
        timer?.invalidate(); timer = nil; open = false
        closed(); app.refreshChips()
    }
}

/// Rows inside a popover sit 8 pt in from the edge.
func rowsStack() -> NSStackView {
    let s = NSStackView(); s.orientation = .vertical; s.spacing = 0; s.alignment = .leading; s.translatesAutoresizingMaskIntoConstraints = false
    s.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8); return s
}
func addRow(_ r: NSView, to s: NSStackView) { s.addArrangedSubview(r); r.widthAnchor.constraint(equalTo: s.widthAnchor, constant: -16).isActive = true }

// MARK: Ports

final class PortsPopover: StatusPopover {
    private let header = PopHeader(symbol: "powerplug", title: L("chip.ports"))
    private let oursBox = rowsStack(), othersBox = ScrollList(maxH: 216)
    private let empty = label(L("pop.ports_empty"), size: 13, color: Theme.text3)
    private let emptySub = label("", size: 12, color: Theme.text3)
    private let chevron = NSImageView(), discCount = label("", size: 12, color: Theme.text3)
    private let footer = label("", size: 11, color: Theme.text3)
    private var emptyBox: NSStackView!
    private var listeners: [Listener] = [], key = "", expanded = false, busy = false

    init(app: App) { super.init(app: app, width: 380); refreshEvery = 5 }
    required init?(coder: NSCoder) { fatalError() }

    override func build() {
        addFull(header)
        let cap = capsLabel(L("pop.ports_ours")); let capBox = NSView(); capBox.translatesAutoresizingMaskIntoConstraints = false
        capBox.addSubview(cap); NSLayoutConstraint.activate([capBox.heightAnchor.constraint(equalToConstant: 28), cap.leadingAnchor.constraint(equalTo: capBox.leadingAnchor, constant: 16), cap.centerYAnchor.constraint(equalTo: capBox.centerYAnchor)])
        addFull(capBox)
        emptyBox = NSStackView(views: [empty, emptySub]); emptyBox.orientation = .vertical; emptyBox.spacing = 2; emptyBox.alignment = .centerX; emptyBox.translatesAutoresizingMaskIntoConstraints = false
        let eb = NSView(); eb.translatesAutoresizingMaskIntoConstraints = false; eb.addSubview(emptyBox)
        NSLayoutConstraint.activate([eb.heightAnchor.constraint(equalToConstant: 64), emptyBox.centerXAnchor.constraint(equalTo: eb.centerXAnchor), emptyBox.centerYAnchor.constraint(equalTo: eb.centerYAnchor)])
        addFull(oursBox); addFull(eb); self.emptyHost = eb
        addFull(hair())
        // collapsible "other local ports"
        let disc = Pressable(); disc.radius = 8
        chevron.image = sym("chevron.right", 10, .semibold); chevron.contentTintColor = Theme.text3; chevron.translatesAutoresizingMaskIntoConstraints = false
        let dl = capsLabel(L("pop.ports_other"))
        [chevron, dl, discCount].forEach(disc.addSubview)
        NSLayoutConstraint.activate([
            disc.heightAnchor.constraint(equalToConstant: 36),
            chevron.leadingAnchor.constraint(equalTo: disc.leadingAnchor, constant: 10), chevron.centerYAnchor.constraint(equalTo: disc.centerYAnchor), chevron.widthAnchor.constraint(equalToConstant: 12),
            dl.leadingAnchor.constraint(equalTo: chevron.trailingAnchor, constant: 6), dl.centerYAnchor.constraint(equalTo: disc.centerYAnchor),
            discCount.trailingAnchor.constraint(equalTo: disc.trailingAnchor, constant: -10), discCount.centerYAnchor.constraint(equalTo: disc.centerYAnchor),
        ])
        disc.onClick = { [weak self] in self?.setExpanded(!(self?.expanded ?? false)) }
        disc.setAccessibilityRole(.disclosureTriangle); disc.setAccessibilityLabel(L("pop.ports_other"))
        let dbox = rowsStack(); addRow(disc, to: dbox); addFull(dbox)
        addFull(othersBox); othersBox.isHidden = true
        addFull(hair())
        let fb = NSView(); fb.translatesAutoresizingMaskIntoConstraints = false
        let rb = iconBtn("arrow.clockwise", L("tip.rescan"), box: 22) { [weak self] in self?.refresh() }
        fb.addSubview(footer); fb.addSubview(rb)
        NSLayoutConstraint.activate([fb.heightAnchor.constraint(equalToConstant: 30), footer.leadingAnchor.constraint(equalTo: fb.leadingAnchor, constant: 16), footer.centerYAnchor.constraint(equalTo: fb.centerYAnchor),
                                     footer.trailingAnchor.constraint(lessThanOrEqualTo: rb.leadingAnchor, constant: -8), rb.trailingAnchor.constraint(equalTo: fb.trailingAnchor, constant: -10), rb.centerYAnchor.constraint(equalTo: fb.centerYAnchor)])
        addFull(fb)
        footer.stringValue = L("pop.scanning")
    }
    private var emptyHost: NSView?

    private func setExpanded(_ on: Bool) {
        expanded = on; othersBox.isHidden = !on
        chevron.image = sym(on ? "chevron.down" : "chevron.right", 10, .semibold)
    }

    override func refresh() {
        guard !busy else { return }
        busy = true
        let e = app.engine?.isRunning == true ? app.engine?.processIdentifier : nil
        let t = app.term.proc?.isRunning == true ? app.term.proc?.processIdentifier : nil
        app.scanner.scan(engine: e, terminal: t) { [weak self] ls in
            guard let s = self else { return }
            s.busy = false
            guard s.isShown else { return }
            s.apply(ls)
        }
    }
    private func apply(_ ls: [Listener]) {
        let ours = ls.filter { $0.owner != .other }.sorted { $0.port < $1.port }
        let others = ls.filter { $0.owner == .other }.sorted { $0.port < $1.port }
        app.portsOurs = ours.count; app.portsOther = others.count; app.refreshChips()
        header.summary.stringValue = L("pop.ports_summary", ["ours": ours.count, "others": others.count])
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        footer.stringValue = L("pop.ports_footer", ["time": f.string(from: Date())])
        discCount.stringValue = "\(others.count)"
        let k = (ours + others).map { "\($0.pid):\($0.port):\($0.wildcard)" }.joined(separator: ",") + (app.engine?.isRunning == true ? "E" : "e")
        if k == key { return }          // same (pid, port) set: leave the rows alone so hover and scroll survive
        key = k; listeners = ls
        oursBox.arrangedSubviews.forEach { oursBox.removeArrangedSubview($0); $0.removeFromSuperview() }
        for l in ours { addRow(oursRow(l), to: oursBox) }
        oursBox.isHidden = ours.isEmpty; emptyHost?.isHidden = !ours.isEmpty
        emptySub.stringValue = app.engine?.isRunning == true ? "" : L("pop.ports_engine_off")
        emptySub.isHidden = emptySub.stringValue.isEmpty
        var rows: [NSView] = []
        for l in others.prefix(200) { rows.append(otherRow(l)) }
        othersBox.setRows(rows, total: CGFloat(rows.count) * 36)
    }
    private func copy(_ port: UInt16) {
        let s = "127.0.0.1:\(port)"
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
        ToastCenter.show(ToastSpec(body: L("toast.copied", ["text": s]), id: "ports"))
    }
    private func oursRow(_ l: Listener) -> NSView {
        let title = label("\(l.port)", size: 14, weight: .semibold); title.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        let subText: String
        switch l.owner { case .engine: subText = L("ports.owner_engine", ["pid": l.pid]); case .app: subText = L("ports.owner_app", ["pid": l.pid])
        default: subText = L("ports.owner_term", ["cmd": l.command, "pid": l.pid]) }
        let addr = label(l.wildcard ? L("ports.all") : "127.0.0.1", size: 11, color: l.wildcard ? Theme.warn : Theme.text3)
        var tr: [NSView] = [addr]
        if l.owner == .terminal {
            let url = "http://127.0.0.1:\(l.port)"
            tr.append(iconBtn("arrow.up.right.square", L("tip.open_url", ["url": url]), box: 24) { [weak self] in
                self?.performClose(nil); if let u = URL(string: url) { self?.app.addTab(url: u) } })
        }
        let r = makeRow(height: 52, dot: dotView(Theme.ok), title: title, sub: label(subText, size: 12, color: Theme.text2), trailing: tr)
        r.onClick = { [weak self] in self?.copy(l.port) }
        r.toolTip = L("tip.copy_addr", ["addr": "127.0.0.1:\(l.port)"])
        return r
    }
    private func otherRow(_ l: Listener) -> NSView {
        let port = label("\(l.port)", size: 13); port.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        port.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let name = label(l.command, size: 12, color: Theme.text2), pid = label(L("ports.pid", ["pid": l.pid]), size: 11, color: Theme.text3)
        let scope = label(l.wildcard ? L("ports.all") : L("ports.local"), size: 11, color: l.wildcard ? Theme.warn : Theme.text3)
        let r = Pressable(); r.radius = 8
        let mid = NSStackView(views: [port, name, pid]); mid.orientation = .horizontal; mid.spacing = 8; mid.alignment = .firstBaseline; mid.translatesAutoresizingMaskIntoConstraints = false
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        r.addSubview(mid); r.addSubview(scope)
        NSLayoutConstraint.activate([r.heightAnchor.constraint(equalToConstant: 36), mid.leadingAnchor.constraint(equalTo: r.leadingAnchor, constant: 10), mid.centerYAnchor.constraint(equalTo: r.centerYAnchor),
                                     scope.trailingAnchor.constraint(equalTo: r.trailingAnchor, constant: -10), scope.centerYAnchor.constraint(equalTo: r.centerYAnchor),
                                     mid.trailingAnchor.constraint(lessThanOrEqualTo: scope.leadingAnchor, constant: -8)])
        let m = NSMenu(); let it = m.addItem(withTitle: L("ports.copy"), action: #selector(copyPort(_:)), keyEquivalent: ""); it.target = self; it.representedObject = Int(l.port)
        r.menu = m
        r.onClick = { [weak self] in self?.copyPlain("\(l.port)") }
        r.toolTip = L("tip.ports_row", ["cmd": l.command, "pid": l.pid])
        return r
    }
    @objc private func copyPort(_ s: NSMenuItem) { if let p = s.representedObject as? Int { copyPlain("\(p)") } }
    private func copyPlain(_ s: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
        ToastCenter.show(ToastSpec(body: L("toast.copied", ["text": s]), id: "ports"))
    }
    override func closed() { busy = false }
}

// MARK: Connections

final class ConnectionsPopover: StatusPopover {
    private let rows = rowsStack()
    private var sig = "", busy = false
    init(app: App) { super.init(app: app, width: 340); refreshEvery = 3 }
    required init?(coder: NSCoder) { fatalError() }

    override func build() {
        let capBox = NSView(); capBox.translatesAutoresizingMaskIntoConstraints = false
        let cap = capsLabel(L("chip.connections"), size: 12)
        capBox.addSubview(cap)
        NSLayoutConstraint.activate([capBox.heightAnchor.constraint(equalToConstant: 36), cap.leadingAnchor.constraint(equalTo: capBox.leadingAnchor, constant: 16), cap.centerYAnchor.constraint(equalTo: capBox.centerYAnchor)])
        addFull(capBox); addFull(rows)
        addFull(hair())
        let setup = makeRow(height: 44, dot: nil, title: label(L("conn.mcp_setup"), size: 14, weight: .medium), sub: nil, trailing: [], leftPad: 14)
        setup.onClick = { [weak self] in self?.performClose(nil); self?.app.showMCP() }
        let b = rowsStack(); b.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8); addRow(setup, to: b); addFull(b)
    }
    override func refresh() {
        if busy { return }; busy = true
        render()      // immediate pass from the last snapshot, then probe
        app.probeConnections { [weak self] in
            guard let s = self else { return }
            s.busy = false
            if s.isShown { s.render(); s.app.refreshChips() }
        }
    }
    private func color(_ s: ConnState) -> Surface {
        switch s { case .ok: return dotView(Theme.ok); case .warn: return dotView(Theme.warn); case .off: return dotView(Theme.text3)
        case .error: return dotView(Theme.bad); case .unavailable: return dotView(Theme.text3, hollow: true) }
    }
    private func render() {
        let cr = app.connectionRows()
        let k = cr.map { "\($0.id)|\($0.detail)|\($0.state)|\($0.action?.title ?? "")" }.joined(separator: ";")
        if k == sig { return }; sig = k
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        for c in cr {
            var tr: [NSView] = []
            if let a = c.action { tr.append(textBtn(a.title) { [weak self] in a.run(); self?.sig = ""; self?.refresh() }) }
            let r = makeRow(height: 52, dot: color(c.state), title: label(c.title, size: 15, weight: .medium), sub: label(c.detail, size: 12, color: c.state == .error ? Theme.bad : Theme.text2), trailing: tr, leftPad: 12)
            r.toolTip = c.detail
            addRow(r, to: rows)
        }
    }
    override func closed() { busy = false; sig = "" }
}

// MARK: Usage (today's page loads, counted from stats.jsonl on open; nothing is polled)

final class UsagePopover: StatusPopover {
    private let rows = rowsStack()
    private let foot = label(L("usage.foot"), size: 11, color: Theme.text3)
    init(app: App) { super.init(app: app, width: 300) }
    required init?(coder: NSCoder) { fatalError() }

    override func build() {
        let r = iconBtn("arrow.clockwise", L("tip.refresh"), box: 22) { [weak self] in self?.refresh() }
        addFull(PopHeader(symbol: "gauge.with.dots.needle.33percent", title: L("usage.title"), actions: [r]))
        addFull(rows)
        addFull(hair())
        let fb = NSView(); fb.translatesAutoresizingMaskIntoConstraints = false; fb.addSubview(foot)
        foot.maximumNumberOfLines = 2; foot.lineBreakMode = .byWordWrapping; foot.preferredMaxLayoutWidth = 268
        NSLayoutConstraint.activate([foot.leadingAnchor.constraint(equalTo: fb.leadingAnchor, constant: 16), foot.trailingAnchor.constraint(equalTo: fb.trailingAnchor, constant: -16),
                                     foot.topAnchor.constraint(equalTo: fb.topAnchor, constant: 6), foot.bottomAnchor.constraint(equalTo: fb.bottomAnchor, constant: -10)])
        addFull(fb)
    }
    /// Re-reads stats.jsonl each time the popover opens (and on Refresh), then shows the counts as they are.
    override func refresh() {
        app.usage = app.readUsage(); app.refreshChips()
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        switch app.usage ?? .failed {
        case .today(let s):
            for (t, n) in [(L("usage.loads"), s.loads), (L("usage.errors"), s.errors), (L("usage.fast"), s.fast), (L("usage.blocked"), s.blocked)] {
                addRow(usageRow(t, "\(n)"), to: rows)
            }
        case .failed:
            let l = label(L("tip.usage_failed"), size: 12, color: Theme.bad)
            l.maximumNumberOfLines = 2; l.lineBreakMode = .byWordWrapping; l.preferredMaxLayoutWidth = 268
            let b = NSView(); b.translatesAutoresizingMaskIntoConstraints = false; b.addSubview(l)
            NSLayoutConstraint.activate([l.leadingAnchor.constraint(equalTo: b.leadingAnchor, constant: 12), l.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -12),
                                         l.topAnchor.constraint(equalTo: b.topAnchor, constant: 10), l.bottomAnchor.constraint(equalTo: b.bottomAnchor, constant: -10)])
            addRow(b, to: rows)
        }
    }
    private func usageRow(_ title: String, _ value: String) -> NSView {
        let v = label(value, size: 14, weight: .semibold)
        v.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        return makeRow(height: 36, dot: nil, title: label(title, size: 13), sub: nil, trailing: [v], leftPad: 12)
    }
}

// MARK: Updates (button-only)

final class UpdatesPopover: StatusPopover {
    private let rows = rowsStack()
    private var checking: Set<String> = []
    init(app: App) { super.init(app: app, width: 340) }
    required init?(coder: NSCoder) { fatalError() }

    override func build() {
        let capBox = NSView(); capBox.translatesAutoresizingMaskIntoConstraints = false
        let cap = capsLabel(L("chip.updates"), size: 12); capBox.addSubview(cap)
        NSLayoutConstraint.activate([capBox.heightAnchor.constraint(equalToConstant: 36), cap.leadingAnchor.constraint(equalTo: capBox.leadingAnchor, constant: 16), cap.centerYAnchor.constraint(equalTo: capBox.centerYAnchor)])
        addFull(capBox); addFull(rows)
        let foot = label(L("upd.foot"), size: 11, color: Theme.text3)
        foot.maximumNumberOfLines = 2; foot.lineBreakMode = .byWordWrapping; foot.preferredMaxLayoutWidth = 308
        let fb = NSView(); fb.translatesAutoresizingMaskIntoConstraints = false; fb.addSubview(foot)
        NSLayoutConstraint.activate([foot.leadingAnchor.constraint(equalTo: fb.leadingAnchor, constant: 16), foot.trailingAnchor.constraint(equalTo: fb.trailingAnchor, constant: -16),
                                     foot.topAnchor.constraint(equalTo: fb.topAnchor, constant: 6), foot.bottomAnchor.constraint(equalTo: fb.bottomAnchor, constant: -10)])
        addFull(hair()); addFull(fb)
    }
    private func info(_ name: String) -> UpdateInfo? { app.updateInfos.first { $0.name == name } }
    override func refresh() {
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        let v = app.updateVersions
        for (name, cur) in [("Bun", v.bun), ("Browser", v.app)] { addRow(row(name, cur), to: rows) }
    }
    /// Stacked card for a found update: title, what is new, then Release notes link and Update button.
    private func card(_ name: String, _ cur: String, _ i: UpdateInfo) -> NSView {
        let c = Surface(); c.radius = 10; c.stroke = Theme.cardBorder
        let t = label(L("upd.card_title"), size: 15, weight: .semibold)
        let d = label("\(name) \(cur) → " + (name == "Bun" ? (i.latest ?? "") : (i.latest ?? L("upd.update_available"))), size: 12, color: Theme.text2)
        var acts: [NSView] = []
        if let u = i.notes { acts.append(textBtn(L("upd.notes"), color: Theme.text2) { NSWorkspace.shared.open(u) }) }
        acts.append(NSView())
        // the button types the command and waits for Return: its label says that, not "Update"
        acts.append(textBtn(L("upd.type_term"), weight: .semibold) { [weak self] in self?.typeUpgrade(name) })
        let ar = NSStackView(views: acts); ar.orientation = .horizontal; ar.spacing = 6; ar.alignment = .centerY
        let st = NSStackView(views: [t, d, ar]); st.orientation = .vertical; st.spacing = 4; st.alignment = .leading; st.translatesAutoresizingMaskIntoConstraints = false
        c.addSubview(st); ar.widthAnchor.constraint(equalTo: st.widthAnchor).isActive = true
        NSLayoutConstraint.activate([st.topAnchor.constraint(equalTo: c.topAnchor, constant: 10), st.bottomAnchor.constraint(equalTo: c.bottomAnchor, constant: -8),
                                     st.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 12), st.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -12)])
        c.setAccessibilityLabel(L("upd.card_title") + " " + name)
        return c
    }
    private func row(_ name: String, _ cur: String) -> NSView {
        let i = info(name)
        if let i = i, i.available, !checking.contains(name) { return card(name, cur, i) }
        var detail = L("upd.not_checked")
        if checking.contains(name) { detail = L("upd.checking") }
        else if let i = i {
            let f = DateFormatter(); f.dateFormat = "HH:mm"; let at = i.checkedAt.map { f.string(from: $0) } ?? ""
            if let e = i.error { detail = e } else if i.available { detail = (name == "Bun" ? L("upd.available", ["v": i.latest ?? ""]) : (i.latest ?? L("upd.update_available"))) + " · " + L("upd.checked", ["at": at]) }
            else { detail = L("upd.up_to_date") + " · " + L("upd.checked", ["at": at]) }
        } else if name == "Browser" && !UpdateChecker.hasGit { detail = L("upd.no_git") }
        var tr: [NSView] = []
        if i?.available == true, !checking.contains(name) {
            tr.append(textBtn(L("upd.type_term")) { [weak self] in self?.typeUpgrade(name) })
        } else {
            let b = textBtn(L("upd.check")) { [weak self] in self?.check(name, cur) }
            if checking.contains(name) || (name == "Browser" && !UpdateChecker.hasGit) { b.isEnabled = false }
            tr.append(b)
        }
        let r = makeRow(height: 52, dot: nil, title: label("\(name) · \(cur)", size: 15, weight: .medium), sub: label(detail, size: 12, color: i?.error != nil ? Theme.bad : Theme.text2), trailing: tr, leftPad: 12)
        r.toolTip = detail
        return r
    }
    private func check(_ name: String, _ cur: String) {
        checking.insert(name); refresh()
        let done: (UpdateInfo) -> Void = { [weak self] r in
            guard let s = self else { return }
            s.checking.remove(name)
            s.app.updateInfos.removeAll { $0.name == name }; s.app.updateInfos.append(r)
            s.app.refreshChips(); if s.isShown { s.refresh() }
        }
        if name == "Bun" { app.updater.checkBun(current: cur, done: done) } else { app.updater.checkApp(current: cur, done: done) }
    }
    /// Types the command into the shell WITHOUT a newline, so the user reads it and presses Enter.
    private func typeUpgrade(_ name: String) {
        let root = UpdateChecker.repoRoot.path.replacingOccurrences(of: "'", with: "'\\''")
        let cmd = name == "Bun" ? "bun upgrade" : "cd '\(root)' && git pull && mac/build.sh"
        performClose(nil)
        if !app.visibleTerminal { app.setPane(.terminal, on: true) } else if !app.term.shown { app.term.show() }
        let b64 = Data(cmd.utf8).base64EncodedString()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak app] in app?.term.send(["t": "in", "d": b64]) }
        ToastCenter.show(ToastSpec(body: L("upd.typed"), id: "updates"))
    }
}


// MARK: Remote hosts (from ~/.ssh/config, read only when the popover opens)

/// Concrete `Host` aliases of an ssh config: no wildcards, no negations, only characters safe to type after `ssh `.
func parseSSHHosts(_ text: String) -> [String] {
    var out: [String] = []
    for raw in text.split(whereSeparator: \.isNewline) {
        let parts = raw.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" }).map(String.init)
        guard parts.count > 1, parts[0].lowercased() == "host" else { continue }
        for h in parts.dropFirst() where !out.contains(h) && h.range(of: #"^[A-Za-z0-9][A-Za-z0-9._@-]*$"#, options: .regularExpression) != nil { out.append(h) }
    }
    return out
}

final class RemotePopover: StatusPopover {
    private let rows = rowsStack()
    init(app: App) { super.init(app: app, width: 340) }
    required init?(coder: NSCoder) { fatalError() }
    override func build() { addFull(PopHeader(symbol: "network", title: L("chip.remote"))); addFull(rows) }
    override func refresh() {
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        let text = (try? String(contentsOfFile: NSHomeDirectory() + "/.ssh/config", encoding: .utf8)) ?? ""
        let hosts = parseSSHHosts(text)
        if hosts.isEmpty {
            let l = label(L("remote.none"), size: 12, color: Theme.text3); l.maximumNumberOfLines = 3; l.lineBreakMode = .byWordWrapping; l.preferredMaxLayoutWidth = 300
            let b = NSView(); b.translatesAutoresizingMaskIntoConstraints = false; b.addSubview(l); l.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([l.leadingAnchor.constraint(equalTo: b.leadingAnchor, constant: 8), l.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -8),
                                         l.topAnchor.constraint(equalTo: b.topAnchor, constant: 12), l.bottomAnchor.constraint(equalTo: b.bottomAnchor, constant: -12)])
            addRow(b, to: rows); return
        }
        for h in hosts.prefix(30) {
            let r = makeRow(height: 44, dot: nil, title: label(h, size: 15, weight: .medium), sub: nil,
                            trailing: [textBtn(L("remote.connect"), weight: .semibold) { [weak self] in self?.connect(h) }], leftPad: 12)
            addRow(r, to: rows)
        }
    }
    /// Opens the terminal pane and runs `ssh <host>`; the host passed the parser's character whitelist.
    private func connect(_ host: String) {
        performClose(nil)
        if !app.visibleTerminal { app.setPane(.terminal, on: true) } else if !app.term.shown { app.term.show() }
        let b64 = Data("ssh \(host)\n".utf8).base64EncodedString()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak app] in app?.term.send(["t": "in", "d": b64]) }
    }
}
