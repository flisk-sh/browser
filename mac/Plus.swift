import Cocoa

// "+" quick panel (NSPopover): local counters, quick-action chips, MCP / blocking rows and an Ask composer.
// Everything is local. The only network use is opening a normal tab.

// MARK: today's numbers

struct DayStats {
    var loads = 0, errors = 0, fast = 0, blocked = 0

    /// What has been counted so far from the log. The log is append-only, so each open parses only the bytes written since `offset`.
    private struct Tally { var file: String, day: Int, offset: UInt64, stats: DayStats }
    private static var tally: Tally?

    static func today(from file: URL, blocked: Int) -> DayStats {
        let start = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
        var t: Tally
        if let c = tally, c.file == file.path, c.day == start { t = c } else { t = Tally(file: file.path, day: start, offset: 0, stats: DayStats()) }
        guard let h = try? FileHandle(forReadingFrom: file) else { tally = nil; var s = DayStats(); s.blocked = blocked; return s }
        defer { try? h.close() }
        let size = h.seekToEndOfFile()
        if size < t.offset { t = Tally(file: file.path, day: start, offset: 0, stats: DayStats()) }   // the file shrank: count it again
        if size > t.offset {
            h.seek(toFileOffset: t.offset)
            let data = h.readData(ofLength: Int(size - t.offset))
            if let end = data.lastIndex(of: 0x0A) {   // whole lines only; a line still being written waits for its newline
                for l in data[...end].split(separator: 0x0A) {
                    guard let o = try? JSONSerialization.jsonObject(with: Data(l)) as? [String: Any],
                          let ts = o["ts"] as? Int, ts >= start else { continue }
                    t.stats.loads += 1
                    let bad = o["error"] != nil || (o["status"] as? Int ?? 200) >= 400
                    if bad { t.stats.errors += 1 } else if let ms = o["ms"] as? Int, ms < 1000 { t.stats.fast += 1 }
                }
                t.offset += UInt64(end + 1)
            }
        }
        tally = t
        var s = t.stats
        s.blocked = blocked
        return s
    }
}

/// Blocked-tracker count for today, persisted next to stats.jsonl. Heuristic: counts tracker-domain requests
/// that pages try to make (see TrackerCounter); WebKit does not report what its content rules blocked.
final class BlockedCounter {
    let file: URL
    private var day = "", n = 0
    init(file: URL) { self.file = file; load() }
    // One formatter for the whole run: building a DateFormatter costs far more than formatting with it.
    private static let keyFormatter: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
    private static func key() -> String {
        let f = keyFormatter; f.timeZone = .current   // read the zone on each call, as a fresh formatter did
        return f.string(from: Date())
    }
    private func load() {
        if let d = try? Data(contentsOf: file), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            day = o["day"] as? String ?? ""; n = o["n"] as? Int ?? 0
        }
        roll()
    }
    private func roll() { let k = BlockedCounter.key(); if day != k { day = k; n = 0 } }
    /// The count is written off the main thread. App.sessionWriteQueue is serial and applicationWillTerminate drains it,
    /// so the last write is never lost at quit.
    func bump(by k: Int) {
        roll(); n += k
        let row: [String: Any] = ["day": day, "n": n], url = file
        App.sessionWriteQueue.async {
            if let d = try? JSONSerialization.data(withJSONObject: row) { try? d.write(to: url, options: .atomic) }
        }
    }
    var today: Int { roll(); return n }
}

// MARK: popover toggles

/// A transient popover is closed by the system on mouseDown, before the button's action runs on mouseUp. Without a
/// guard, the click that closes an open popover finds it closed and opens it again. `justClosed` reports a popover
/// closed in the last 0.4 s: a toggle that sees it is the same click, so it does nothing more.
enum PopoverToggle {
    private static var closedAt: [ObjectIdentifier: Date] = [:]
    private static var simulating = false
    private static let watch: NSObjectProtocol = NotificationCenter.default.addObserver(forName: NSPopover.willCloseNotification, object: nil, queue: .main) { n in
        // only a close while a mouse button goes down is the system's dismissal for that click; a close made by code is not
        let down = [NSEvent.EventType.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(NSApp.currentEvent?.type ?? .applicationDefined)
        guard let p = n.object as? NSPopover, simulating || down else { return }
        closedAt[ObjectIdentifier(p)] = Date()
    }
    static func justClosed(_ p: NSPopover) -> Bool {
        _ = watch
        guard let t = closedAt[ObjectIdentifier(p)] else { return false }
        return Date().timeIntervalSince(t) < 0.4
    }
    /// The close the system makes on mouseDown, for the SelfTest: the same notification, made as code.
    static func closeAsMouseDown(_ p: NSPopover) {
        _ = watch
        simulating = true; p.performClose(nil); simulating = false
    }
}

// MARK: small views

/// A rounded box that reacts to hover and click.
class Pressable: Surface {
    var onClick: (() -> Void)?
    var rest: NSColor? { didSet { fill = hovering ? hoverFill : rest } }
    var hoverFill: NSColor? = Theme.hover
    private var hovering = false { didSet { fill = hovering ? hoverFill : rest } }
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t); tracking = t
    }
    override func mouseEntered(with e: NSEvent) { hovering = true }
    override func mouseExited(with e: NSEvent) { hovering = false }
    override func mouseDown(with e: NSEvent) { fill = Theme.hoverStrong }
    override func mouseUp(with e: NSEvent) {
        fill = hovering ? hoverFill : rest
        if bounds.contains(convert(e.locationInWindow, from: nil)) { onClick?() }
    }
    // VoiceOver and the keyboard press a control through this, the same action as a click
    override func accessibilityPerformPress() -> Bool {
        guard let c = onClick else { return false }
        c(); return true
    }
    override var mouseDownCanMoveWindow: Bool { false }
}

final class CapsuleBar: NSView {
    var ratio: CGFloat = 0 { didSet { needsDisplay = true } }
    var color: NSColor = Theme.ok { didSet { needsDisplay = true } }
    override var intrinsicContentSize: NSSize { NSSize(width: 96, height: 6) }
    override func draw(_ r: NSRect) {
        let track = dyn(0xD9D9DC, 0x4A4A4A)
        var path = NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3)
        track.setFill(); path.fill()
        let w = max(0, min(1, ratio)) * bounds.width
        if w > 0 {
            path = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: max(w, 6), height: bounds.height), xRadius: 3, yRadius: 3)
            color.setFill(); path.fill()
        }
    }
}

final class MeterRow: NSView {
    /// `ratio` draws the capsule bar only when `showBar` is true; a count with no real scale shows no bar.
    init(symbol: String, title: String, subtitle: String, value: String, ratio: CGFloat, warn: Bool, showBar: Bool = true) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let icon = NSImageView(image: sym(symbol, 17) ?? NSImage()); icon.contentTintColor = Theme.text2
        icon.translatesAutoresizingMaskIntoConstraints = false
        let t = label(title, size: 15, weight: .semibold), s = label(subtitle, size: 12, color: Theme.text2)
        let v = flushLabel(value, size: 15, weight: .semibold); v.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold); v.alignment = .right
        let bar = CapsuleBar(); bar.ratio = ratio; bar.color = warn ? Theme.warn : Theme.ok
        bar.isHidden = !showBar
        bar.translatesAutoresizingMaskIntoConstraints = false
        s.lineBreakMode = .byTruncatingTail
        // The title and subtitle are one block, centred on the icon by a layout guide; the value shares the title's baseline.
        let block = NSLayoutGuide(); addLayoutGuide(block)
        [icon, t, s, v, bar].forEach(addSubview)
        s.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 52),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor), icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 22),
            block.centerYAnchor.constraint(equalTo: centerYAnchor),
            t.topAnchor.constraint(equalTo: block.topAnchor), s.bottomAnchor.constraint(equalTo: block.bottomAnchor),
            t.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            s.leadingAnchor.constraint(equalTo: t.leadingAnchor), s.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 1),
            s.trailingAnchor.constraint(lessThanOrEqualTo: bar.leadingAnchor, constant: -10),
            v.trailingAnchor.constraint(equalTo: trailingAnchor), v.firstBaselineAnchor.constraint(equalTo: t.firstBaselineAnchor),
            v.leadingAnchor.constraint(greaterThanOrEqualTo: t.trailingAnchor, constant: 8),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor), bar.topAnchor.constraint(equalTo: v.bottomAnchor, constant: 5),
            bar.widthAnchor.constraint(equalToConstant: 96), bar.heightAnchor.constraint(equalToConstant: 6),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// A label cell whose text starts at the frame's edges. NSTextFieldCell insets its text 2 pt on each side, so a label's
/// frame and its visible text disagree by that much; this cell removes the inset so the frame is the text.
final class FlushLabelCell: NSTextFieldCell {
    override func drawingRect(forBounds r: NSRect) -> NSRect { flush(super.drawingRect(forBounds: r), r) }
    override func titleRect(forBounds r: NSRect) -> NSRect { flush(super.titleRect(forBounds: r), r) }
    private func flush(_ x: NSRect, _ r: NSRect) -> NSRect { NSRect(x: r.minX, y: x.minY, width: r.width, height: x.height) }
}

/// A label whose frame is its visible text: no cell inset (FlushLabelCell) and no alignment inset, so Auto Layout edges
/// and the frame agree. NSTextField insets both by 2 pt on each side.
final class FlushField: NSTextField {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
}

func flushLabel(_ s: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = Theme.text) -> NSTextField {
    let f = FlushField(labelWithString: s)
    f.font = .systemFont(ofSize: size, weight: weight); f.textColor = color
    f.translatesAutoresizingMaskIntoConstraints = false; f.lineBreakMode = .byTruncatingTail
    let c = FlushLabelCell(textCell: s)
    c.font = f.font; c.textColor = color; c.lineBreakMode = .byTruncatingTail; c.isEditable = false; c.isSelectable = false
    c.isBordered = false; c.drawsBackground = false; c.isScrollable = false; c.wraps = false
    f.cell = c
    return f
}

/// A switch whose frame is its alignment rect. NSSwitch insets its alignment rect 2 pt inside its frame, so Auto Layout
/// edges and the frame disagree; with no insets, the frame sits on the constraint edge.
final class FlatSwitch: NSSwitch {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
}

final class ChipButton: Pressable {
    init(symbol: String, title: String, action: @escaping () -> Void) {
        super.init()
        radius = 14; rest = dyn(0x000000, 0xFFFFFF, a: 0.10); hoverFill = dyn(0x000000, 0xFFFFFF, a: 0.16)
        onClick = action
        let icon = NSImageView(image: sym(symbol, 14, .medium) ?? NSImage()); icon.contentTintColor = Theme.text2
        icon.translatesAutoresizingMaskIntoConstraints = false
        let l = label(title, size: 14, weight: .medium)
        l.isHidden = true   // icon-first: the name lives in the tooltip and the VoiceOver label
        toolTip = title
        let st = NSStackView(views: [icon, l]); st.spacing = 0; st.alignment = .centerY
        st.translatesAutoresizingMaskIntoConstraints = false
        addSubview(st)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            st.centerXAnchor.constraint(equalTo: centerXAnchor), st.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityRole(.button); setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }
}

final class KeyCap: Surface {
    convenience init(_ s: String) { self.init(); setup(s) }
    private func setup(_ s: String) {
        fill = dyn(0x000000, 0xFFFFFF, a: 0.12); radius = 6
        let l = label(s, size: 12, weight: .semibold); l.font = .systemFont(ofSize: 12, weight: .semibold)
        addSubview(l)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 22), widthAnchor.constraint(equalToConstant: 22),
            l.centerXAnchor.constraint(equalTo: centerXAnchor), l.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
}

final class ListRow: Pressable {
    let keys = NSStackView()
    init(symbol: String, title: String, subtitle: String, trailing: NSView?, keycaps: [String] = [], action: @escaping () -> Void) {
        super.init()
        radius = 8; onClick = action
        let icon = NSImageView(image: sym(symbol, 17) ?? NSImage()); icon.contentTintColor = Theme.text2
        icon.translatesAutoresizingMaskIntoConstraints = false
        let t = label(title, size: 15, weight: .medium), s = label(subtitle, size: 12, color: Theme.text2)
        keys.spacing = 3; keys.translatesAutoresizingMaskIntoConstraints = false
        keycaps.forEach { keys.addArrangedSubview(KeyCap($0)) }
        keys.alphaValue = 0
        [icon, t, s, keys].forEach(addSubview)
        s.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        var c = [
            heightAnchor.constraint(equalToConstant: 52),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6), icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 22),
            t.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10), t.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            s.leadingAnchor.constraint(equalTo: t.leadingAnchor), s.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 1),
        ]
        var edge = trailingAnchor, off: CGFloat = -8
        if let tr = trailing {
            tr.translatesAutoresizingMaskIntoConstraints = false; addSubview(tr)
            c += [tr.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8), tr.centerYAnchor.constraint(equalTo: centerYAnchor)]
            edge = tr.leadingAnchor; off = -8
        }
        if !keycaps.isEmpty {
            c += [keys.trailingAnchor.constraint(equalTo: edge, constant: off), keys.centerYAnchor.constraint(equalTo: centerYAnchor)]
            edge = keys.leadingAnchor
        }
        c += [t.trailingAnchor.constraint(lessThanOrEqualTo: edge, constant: -8), s.trailingAnchor.constraint(lessThanOrEqualTo: edge, constant: -8)]
        NSLayoutConstraint.activate(c)
        setAccessibilityRole(.button); setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with e: NSEvent) { super.mouseEntered(with: e); keys.alphaValue = 1 }
    override func mouseExited(with e: NSEvent) { super.mouseExited(with: e); keys.alphaValue = 0 }
}

// MARK: composer

final class AskComposer: Surface, NSTextViewDelegate {
    var onSend: ((String) -> Void)?
    let text = NSTextView()
    private let scroll = NSScrollView()
    private let placeholder = flushLabel(L("plus.ask_ph", ["host": "chat.flisk.si"]), size: 14, color: Theme.text2)
    private let send = Pressable()
    private var arrow: NSImageView!
    private var h: NSLayoutConstraint!
    var string: String { text.string.trimmingCharacters(in: .whitespacesAndNewlines) }

    override init() {
        super.init()
        fill = dyn(0x000000, 0xFFFFFF, a: 0.06); stroke = dyn(0x000000, 0xFFFFFF, a: 0.10); radius = 14
        text.font = .systemFont(ofSize: 15); text.textColor = Theme.text; text.drawsBackground = false
        text.isRichText = false; text.delegate = self; text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0
        text.isVerticallyResizable = true; text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.setAccessibilityLabel(L("plus.ask_ax"))
        scroll.documentView = text; scroll.drawsBackground = false; scroll.hasVerticalScroller = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        placeholder.lineBreakMode = .byTruncatingTail; placeholder.isEnabled = false
        let caption = label(L("plus.ask_caption"), size: 12, color: Theme.text3)
        send.radius = 15; send.onClick = { [weak self] in self?.fire() }
        arrow = NSImageView(image: sym("arrow.up", 14, .semibold) ?? NSImage()); arrow.translatesAutoresizingMaskIntoConstraints = false
        send.addSubview(arrow); send.translatesAutoresizingMaskIntoConstraints = false
        send.setAccessibilityRole(.button); send.setAccessibilityLabel(L("tip.send")); send.toolTip = L("tip.send")
        [scroll, placeholder, caption, send].forEach(addSubview)
        h = scroll.heightAnchor.constraint(equalToConstant: 22)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 12), scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), h,
            placeholder.leadingAnchor.constraint(equalTo: scroll.leadingAnchor), placeholder.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 1),
            placeholder.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            send.widthAnchor.constraint(equalToConstant: 30), send.heightAnchor.constraint(equalToConstant: 30),
            send.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10), send.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 8),
            send.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            arrow.centerXAnchor.constraint(equalTo: send.centerXAnchor), arrow.centerYAnchor.constraint(equalTo: send.centerYAnchor),
            caption.leadingAnchor.constraint(equalTo: scroll.leadingAnchor), caption.centerYAnchor.constraint(equalTo: send.centerYAnchor),
        ])
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// https chat.flisk.si/?mode=search&q=...; q is percent-encoded like searchURL (URLComponents leaves + unescaped, which the server reads as a space). Question capped at 2000 chars.
    static func askURL(_ q: String) -> URL? {
        let t = String(q.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
        if t.isEmpty { return nil }
        guard let enc = t.addingPercentEncoding(withAllowedCharacters: queryValueChars) else { return nil }
        return URL(string: "https://chat.flisk.si/?mode=search&q=" + enc + "&submit=1")   // chat sends it at once only for a trusted visit (see trustedAsk)
    }
    func clear() { text.string = ""; refresh() }
    func focus() { window?.makeFirstResponder(text) }
    private func fire() { let q = string; if !q.isEmpty { onSend?(q) } }
    private func refresh() {
        let empty = string.isEmpty
        placeholder.isHidden = !text.string.isEmpty
        send.rest = empty ? dyn(0x000000, 0xFFFFFF, a: 0.12) : dyn(0x3A3A3C, 0x8A8A8A)
        send.hoverFill = empty ? send.rest : dyn(0x1C1C1E, 0xA0A0A0)
        arrow.contentTintColor = empty ? Theme.text3 : .white
        if let lm = text.layoutManager, let tc = text.textContainer {
            tc.containerSize = NSSize(width: max(scroll.bounds.width, 296), height: .greatestFiniteMagnitude)
            lm.ensureLayout(for: tc)
            h.constant = min(max(lm.usedRect(for: tc).height.rounded(.up), 22), 80)
        }
        scroll.hasVerticalScroller = h.constant >= 80
    }
    func textDidChange(_ n: Notification) { refresh() }
    func textView(_ v: NSTextView, doCommandBy c: Selector) -> Bool {
        if c == #selector(NSResponder.insertNewline(_:)) {
            if NSEvent.modifierFlags.contains(.shift) { v.insertNewlineIgnoringFieldEditor(nil) } else { fire() }
            return true
        }
        return false
    }
}

// MARK: popover

final class PlusPopover: NSPopover {
    unowned let app: App
    private let ask = AskComposer()
    private let stack = NSStackView()
    private var blockSwitch: NSSwitch?

    init(app: App) {
        self.app = app
        super.init()
        behavior = .transient; animates = !reduceMotion
        let host = NSVisualEffectView()
        host.material = .popover; host.blendingMode = .behindWindow; host.state = .active
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(stack)
        NSLayoutConstraint.activate([
            host.widthAnchor.constraint(equalToConstant: 360),
            stack.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 16), stack.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: host.topAnchor, constant: 16), stack.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -16),
        ])
        let vc = NSViewController(); vc.view = host; contentViewController = vc
        ask.onSend = { [weak self] q in self?.send(q) }
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError() }

    func reload() { rebuild() }
    func focusAsk() { ask.focus() }

    private func send(_ q: String) { ask.clear(); performClose(nil); app.openAsk(q) }
    private func chip(_ sym: String, _ title: String, _ base: String) -> ChipButton {
        ChipButton(symbol: sym, title: title) { [weak self] in
            guard let s = self else { return }
            let q = s.ask.string; s.ask.clear(); s.performClose(nil); s.app.openChip(base, q)
        }
    }
    private func full(_ v: NSView) { stack.addArrangedSubview(v); v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
    private func caps(_ s: String) -> NSTextField {
        let l = label(Localizer.shared.caps(s), size: 12, weight: .semibold, color: Theme.text3)
        l.attributedStringValue = NSAttributedString(string: Localizer.shared.caps(s), attributes: Localizer.shared.allowsCaps ? [.kern: 0.6, .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: Theme.text3] : [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: Theme.text3])
        return l
    }

    private func rebuild() {
        let draft = ask.text.string
        stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        let d = DayStats.today(from: app.statsURL, blocked: app.blockedCounter.today)
        let blocking = app.blocking

        // A: today
        let head = NSTextField(labelWithAttributedString: {
            let a = NSMutableAttributedString(string: Localizer.shared.caps(L("plus.today")) + "  ", attributes: (Localizer.shared.allowsCaps ? [.kern: 0.6] : [:]).merging([.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: Theme.text3]) { $1 })
            a.append(NSAttributedString(string: L("plus.today_note"), attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.text2]))
            return a }())
        head.translatesAutoresizingMaskIntoConstraints = false
        full(head)
        let fastRatio = d.loads == 0 ? 0 : CGFloat(d.fast) / CGFloat(d.loads)
        full(MeterRow(symbol: "arrow.down.circle", title: L("plus.loads"), subtitle: L("plus.loads_sub", ["pages": d.loads, "errors": d.errors]), value: "\(d.loads)", ratio: fastRatio, warn: d.errors > 0 && fastRatio < 0.5))
        // The count is requests to tracker domains that pages tried to make: WebKit does not report what it blocked.
        full(MeterRow(symbol: "shield.lefthalf.filled", title: L("plus.trackers_seen"),
                      subtitle: blocking ? L("plus.trackers_seen_sub", ["n": App.trackerDomains.count]) : L("plus.trackers_off"),
                      value: blocking ? "\(d.blocked)" : L("plus.off"), ratio: 0, warn: !blocking, showBar: false))

        // B: chips (2x2 so labels never clip)
        let r1 = NSStackView(views: [chip("magnifyingglass", L("chip.search"), "https://search.flisk.si/"), chip("map", L("chip.maps"), "https://maps.flisk.si/"),
                                     chip("cloud.sun", L("chip.weather"), "weather"),
                                     ChipButton(symbol: "globe", title: L("chip.website")) { [weak self] in
                                        guard let s = self else { return }
                                        let q = s.ask.string; s.ask.clear(); s.performClose(nil); s.app.openChip("site", q) }])
        for r in [r1] { r.distribution = .fillEqually; r.spacing = 6; r.translatesAutoresizingMaskIntoConstraints = false; full(r) }

        // C: rows. Each row does one thing; rows that had no working target were removed.
        let sw = FlatSwitch(); sw.state = blocking ? .on : .off; sw.target = self; sw.action = #selector(flip(_:)); blockSwitch = sw
        full(ListRow(symbol: "puzzlepiece.extension", title: L("plus.mcp_setup"), subtitle: L("plus.mcp_setup_sub"), trailing: nil) { [weak self] in
            self?.performClose(nil); self?.app.showMCP() })
        full(ListRow(symbol: "shield", title: L("plus.block"), subtitle: blocking ? L("plus.block_on", ["n": App.trackerDomains.count]) : L("plus.block_off"), trailing: sw, keycaps: ["\u{2318}", "B"]) { [weak self] in
            self?.flip(nil) })
        full(ListRow(symbol: "chart.bar", title: L("plus.stats"), subtitle: L("plus.stats_sub"), trailing: nil, keycaps: ["\u{2318}", "Y"]) { [weak self] in
            self?.performClose(nil); self?.app.showStats() })

        // Opens the chosen files as tabs; they are not attached to a chat request.
        full(ListRow(symbol: "paperclip", title: L("plus.open_files"), subtitle: L("plus.open_files_sub"), trailing: nil) { [weak self] in
            self?.performClose(nil); self?.attachFiles() })

        // D: strip
        let strip = NSStackView(); strip.distribution = .fillEqually; strip.spacing = 6; strip.translatesAutoresizingMaskIntoConstraints = false
        func tile(_ s: String, _ title: String, caption: Bool = false, _ f: @escaping () -> Void) -> Pressable {
            let p = Pressable(); p.radius = 10; p.onClick = f
            let i = NSImageView(image: sym(s, 22) ?? NSImage()); i.contentTintColor = Theme.text2; i.translatesAutoresizingMaskIntoConstraints = false
            p.addSubview(i)
            if caption {   // icon over a text label, as in the reference panel
                let c = label(title, size: 12, color: Theme.text2); c.translatesAutoresizingMaskIntoConstraints = false; p.addSubview(c)
                NSLayoutConstraint.activate([p.heightAnchor.constraint(equalToConstant: 62),
                    i.centerXAnchor.constraint(equalTo: p.centerXAnchor), i.topAnchor.constraint(equalTo: p.topAnchor, constant: 8),
                    c.centerXAnchor.constraint(equalTo: p.centerXAnchor), c.bottomAnchor.constraint(equalTo: p.bottomAnchor, constant: -6)])
            } else {
            NSLayoutConstraint.activate([p.heightAnchor.constraint(equalToConstant: 44),
                i.centerXAnchor.constraint(equalTo: p.centerXAnchor), i.centerYAnchor.constraint(equalTo: p.centerYAnchor)])
            }
            p.setAccessibilityRole(.button); p.setAccessibilityLabel(title); p.toolTip = title
            return p
        }
        let pinned = app.tabs.indices.contains(app.cur) && app.tab.pinned
        strip.addArrangedSubview(tile("chart.bar.doc.horizontal", L("tip.stats")) { [weak self] in self?.performClose(nil); self?.app.showStats() })
        strip.addArrangedSubview(tile(pinned ? "pin.slash" : "pin", L("tip.pin")) { [weak self] in self?.performClose(nil); self?.app.togglePin() })
        strip.addArrangedSubview(tile(app.bunMode ? "bolt.horizontal.fill" : "bolt.horizontal", app.bunMode ? L("tip.engine_auto") : L("tip.engine_webkit")) { [weak self] in self?.performClose(nil); self?.app.toggleEngine() })
        full(strip)

        // E: composer
        full(ask)
        ask.text.string = draft
        ask.textDidChange(Notification(name: NSText.didChangeNotification))
        contentSize = stack.superview!.fittingSize
    }

    /// Self-test seam: when set, the open-files row opens these URLs instead of showing the modal file panel.
    static var testURLs: [URL]?

    private func attachFiles() {
        if let urls = PlusPopover.testURLs { urls.forEach { app.addTab(url: $0) }; return }
        let o = NSOpenPanel(); o.allowsMultipleSelection = true; o.canChooseDirectories = false
        guard o.runModal() == .OK else { return }
        o.urls.forEach { app.addTab(url: $0) }
    }

    @objc private func flip(_ s: NSSwitch?) {
        app.toggleBlocking()
        rebuild()
    }
}

