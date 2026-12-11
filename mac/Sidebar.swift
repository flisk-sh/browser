import Cocoa

// Sidebar building blocks: constants, spaces, folders, pin tiles, rows, space dots.

enum SB {
    static let width: CGFloat = 208
    static let gutter: CGFloat = 8
    static let gridCols = 5
    static let gridGap: CGFloat = 6
    static let tileH: CGFloat = 40
    static let tileRadius: CGFloat = 10
    static let navMinWidth: CGFloat = 200   // narrower sidebars hide the nav block
    static let rowH: CGFloat = 38
    static let rowRadius: CGFloat = 10
    static let dividerInset: CGFloat = 4   // top of the 1 pt divider drawn above the New Tab | New Agent row
    static let iconSize: CGFloat = 16
    static let pinIconSize: CGFloat = 18
    static let footerH: CGFloat = 36
    static let dot: CGFloat = 6
    static let dotPitch: CGFloat = 12
    static func tileW(width: CGFloat = SB.width) -> CGFloat {
        (width - 2 * gutter - CGFloat(gridCols - 1) * gridGap) / CGFloat(gridCols)
    }
    static func gridHeight(_ n: Int) -> CGFloat {
        if n == 0 { return 0 }
        let rows = (n + gridCols - 1) / gridCols
        return CGFloat(rows) * tileH + CGFloat(rows - 1) * gridGap
    }
}

extension NSColor {
    convenience init(hex: String) {
        var s = hex; if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt32(s, radix: 16) ?? 0
        self.init(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}

struct SpaceColor {
    var name: String, dark: String, light: String
    var color: NSColor {
        let d = NSColor(hex: dark), l = NSColor(hex: light)
        return NSColor(name: nil) { a in a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? d : l }
    }
    static let palette: [SpaceColor] = [
        SpaceColor(name: "brown", dark: "#382F20", light: "#EADFC8"),
        SpaceColor(name: "blue", dark: "#1E2A3F", light: "#D3E0F7"),
        SpaceColor(name: "green", dark: "#1F3326", light: "#D2EBD9"),
        SpaceColor(name: "purple", dark: "#302443", light: "#E3D8F5"),
        SpaceColor(name: "red", dark: "#402324", light: "#F6D8D8"),
        SpaceColor(name: "grey", dark: "#26262A", light: "#E4E4E8"),
        SpaceColor(name: "teal", dark: "#17333A", light: "#CDEBEF"),
        SpaceColor(name: "pink", dark: "#402335", light: "#F6D6E6"),
    ]
    static func named(_ n: String?) -> SpaceColor { palette.first { $0.name == n } ?? palette[0] }
}

final class Folder {
    let id: UUID
    var name: String
    var expanded: Bool
    var space: UUID
    var icon: String?   // emoji shown in place of folder.fill; set by Cmd-click grouping (Folders.swift), nil for older sessions
    init(id: UUID = UUID(), name: String, expanded: Bool = false, space: UUID, icon: String? = nil) { self.id = id; self.name = name; self.expanded = expanded; self.space = space; self.icon = icon }
}

final class Space {
    let id: UUID
    var name: String
    var colorName: String
    var selected: UUID?
    init(id: UUID = UUID(), name: String, colorName: String = "brown") { self.id = id; self.name = name; self.colorName = colorName }
    var color: SpaceColor { SpaceColor.named(colorName) }
}

enum Row { case folder(Folder), tab(Tab, Bool), newTab, nav(NavKind) }   // Bool = indented (inside a folder)

// Nav block under "New Tab | New Agent". Search and Ask take a line of text; the others open a page.
enum NavKind: CaseIterable {
    // Only rows that do something real. chat.flisk.si has no scheduled-tasks or connectors route, so those rows were removed.
    case search, ask, artifacts
    var symbol: String {
        switch self {
        case .search: return "magnifyingglass"
        case .ask: return "text.bubble"
        case .artifacts: return "square.on.square"
        }
    }
    var titleKey: String { "nav.\(self)" }
    var tipKey: String { "tip.nav.\(self)" }
    var isInput: Bool { self == .search || self == .ask }
    /// Fixed page for the row that opens one.
    var page: URL? {
        switch self {
        case .search, .ask: return nil
        case .artifacts: return URL(string: "https://pages.flisk.si/")
        }
    }
}

/// Text field in a nav row; Return hands its text to App.navFieldSubmit.
final class NavField: NSTextField {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    let kind: NavKind
    init(kind: NavKind, placeholder: String) {
        self.kind = kind
        super.init(frame: .zero)
        placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 13)])
        isBordered = false; drawsBackground = false; focusRingType = .none
        font = .systemFont(ofSize: 13); textColor = .labelColor
        lineBreakMode = .byTruncatingTail; translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityLabel(placeholder)
    }
    required init?(coder: NSCoder) { fatalError() }
}

// MARK: tint layer under all content, over the vibrancy
final class TintView: NSView {
    var tint: NSColor = SpaceColor.palette[0].color
    override var wantsUpdateLayer: Bool { true }
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func updateLayer() { applyTint() }
    func applyTint() { effectiveAppearance.performAsCurrentDrawingAppearance { self.layer?.backgroundColor = self.tint.withAlphaComponent(0.55).cgColor } }
    func set(_ c: NSColor, animated: Bool) {
        if animated { let t = CATransition(); t.duration = 0.25; t.type = .fade; layer?.add(t, forKey: "tint") }
        tint = c; applyTint()
    }
}

// MARK: pinned grid
final class PinTile: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // the first click on an inactive window must work, not just activate it

    let tabID: UUID
    let favicon: NSImage?
    let letter: String
    var selected = false
    var marked = false { didSet { needsDisplay = true } }   // part of a shift/cmd-click multi-selection
    var hover = false { didSet { needsDisplay = true } }
    var pressed = false { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?
    var onModClick: ((NSEvent.ModifierFlags) -> Void)?   // shift or cmd held: select instead of open
    var menuProvider: (() -> NSMenu?)?   // built on right-click, see PinGridView.set
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
    init(tab: Tab, selected: Bool) {
        tabID = tab.id; favicon = tab.favicon; self.selected = selected
        let host = URL(string: tab.pinnedURL?.absoluteString ?? tab.shown)?.host ?? tab.title
        letter = String((host.replacingOccurrences(of: "www.", with: "").first ?? "?")).uppercased()
        super.init(frame: .zero)
        setAccessibilityRole(.button); setAccessibilityLabel(tab.title)
        toolTip = tab.title
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hover = true }
    override func mouseExited(with e: NSEvent) { hover = false; pressed = false }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }   // VoiceOver and keyboard press
    override func mouseDown(with e: NSEvent) { pressed = true }
    override func mouseUp(with e: NSEvent) {
        let inside = bounds.contains(convert(e.locationInWindow, from: nil))
        pressed = false
        let mods = e.modifierFlags.intersection([.shift, .command])
        if inside { if !mods.isEmpty, let m = onModClick { m(mods) } else { onClick?() } }
    }
    override func draw(_ r: NSRect) {
        let a: CGFloat = pressed ? 0.24 : (selected || marked) ? 0.20 : hover ? 0.14 : 0.10
        let path = NSBezierPath(roundedRect: bounds, xRadius: SB.tileRadius, yRadius: SB.tileRadius)
        NSColor.labelColor.withAlphaComponent(a).setFill(); path.fill()
        if selected {
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: SB.tileRadius, yRadius: SB.tileRadius)
            p.lineWidth = 1; NSColor.labelColor.withAlphaComponent(0.12).setStroke(); p.stroke()
        }
        if marked {
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: SB.tileRadius, yRadius: SB.tileRadius)
            p.lineWidth = 2; NSColor.controlAccentColor.setStroke(); p.stroke()
        }
        let s = SB.pinIconSize
        let ir = NSRect(x: (bounds.width - s) / 2, y: (bounds.height - s) / 2, width: s, height: s)
        if let f = favicon { f.draw(in: ir, from: .zero, operation: .sourceOver, fraction: 1) }
        else {
            NSColor.labelColor.withAlphaComponent(0.18).setFill(); NSBezierPath(ovalIn: ir).fill()
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor]
            let sz = (letter as NSString).size(withAttributes: attrs)
            (letter as NSString).draw(at: NSPoint(x: ir.midX - sz.width / 2, y: ir.midY - sz.height / 2), withAttributes: attrs)
        }
    }
}

final class PinGridView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // the first click on an inactive window must work, not just activate it

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    /// Shift-click selects a range, cmd-click toggles one tile; Delete closes the selection, Escape clears it.
    private(set) var marked: [UUID] = []
    private var anchor: UUID?
    private var order: [UUID] = []
    var onDelete: (([UUID]) -> Void)?

    /// Tile identity as drawn: a refresh with the same tabs, selection, titles, favicons and width keeps the tiles.
    private struct PinSig: Equatable {
        let id: UUID, selected: Bool, title: String, shown: String, pinnedURL: String?, favicon: ObjectIdentifier?
        init(_ t: Tab, _ selected: Bool) {
            id = t.id; self.selected = selected; title = t.title; shown = t.shown
            pinnedURL = t.pinnedURL?.absoluteString; favicon = t.favicon.map { ObjectIdentifier($0) }
        }
    }
    private var sigs: [PinSig] = []
    private var sigWidth: CGFloat = -1

    func set(_ items: [(Tab, Bool)], onClick: @escaping (Tab) -> Void, menu: @escaping (Tab) -> NSMenu, selectionMenu: (([UUID]) -> NSMenu)? = nil) {
        order = items.map { $0.0.id }
        marked.removeAll { !order.contains($0) }
        if let a = anchor, !order.contains(a) { anchor = nil }
        let w = SB.tileW(width: bounds.width > 0 ? bounds.width : SB.width)
        let next = items.map { PinSig($0.0, $0.1) }
        if next == sigs, w == sigWidth, subviews.count == items.count { return }   // unchanged: keep the tiles and their hover and press state
        sigs = next; sigWidth = w
        subviews.forEach { $0.removeFromSuperview() }
        for (i, (t, sel)) in items.enumerated() {
            let tile = PinTile(tab: t, selected: sel)
            tile.marked = marked.contains(t.id)
            tile.onClick = { [weak self] in self?.clearSelection(); onClick(t) }
            tile.onModClick = { [weak self] mods in self?.select(t.id, mods) }
            let id = t.id
            tile.menuProvider = { [weak self] in
                // a multi-selection gets one menu for all marked tiles; otherwise the tile's own menu
                if let s = self, s.marked.count > 1, s.marked.contains(id), let sm = selectionMenu { return sm(s.marked) }
                return menu(t)
            }
            let col = CGFloat(i % SB.gridCols), row = CGFloat(i / SB.gridCols)
            tile.frame = NSRect(x: SB.gutter + col * (w + SB.gridGap), y: row * (SB.tileH + SB.gridGap), width: w, height: SB.tileH)
            addSubview(tile)
        }
    }
    private var tiles: [PinTile] { subviews.compactMap { $0 as? PinTile } }
    private func paint() { for t in tiles { t.marked = marked.contains(t.tabID) } }
    func clearSelection() { marked = []; anchor = nil; paint() }
    func select(_ id: UUID, _ mods: NSEvent.ModifierFlags) {
        window?.makeFirstResponder(self)
        if mods.contains(.shift), let a = anchor ?? order.first(where: { t in tiles.contains { $0.tabID == t && $0.selected } }) ?? order.first,   // no anchor yet: the open tab, else the first tile
           let i = order.firstIndex(of: a), let j = order.firstIndex(of: id) {
            let range = Array(order[min(i, j)...max(i, j)])   // the anchor stays, so a second shift-click re-ranges from it
            // shift+cmd adds the range to what is already marked, shift alone replaces it
            marked = mods.contains(.command) ? order.filter { marked.contains($0) || range.contains($0) } : range
            anchor = a
        } else {
            if let k = marked.firstIndex(of: id) { marked.remove(at: k) } else { marked.append(id) }
            anchor = id
        }
        paint()
    }
    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 51, 117: if !marked.isEmpty { let ids = marked; clearSelection(); onDelete?(ids) }   // Delete, Forward Delete
        case 53: clearSelection()   // Escape
        default: super.keyDown(with: e)
        }
    }
}

// MARK: split "New Tab | New Agent" row: two equal halves, each with hover and press states
final class SplitHalf: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // the first click on an inactive window must work, not just activate it

    var onClick: () -> Void
    var menuProvider: (() -> NSMenu?)?
    var hover = false { didSet { needsDisplay = true } }
    var pressed = false { didSet { needsDisplay = true } }
    private var hold: Timer?
    private var held = false
    init(symbol: String, title: String, tip: String, iconFirst: Bool, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = tip
        let g = RowCell.symbol(symbol, 15, .light, .tertiaryLabelColor)
        let l = NSTextField(labelWithString: title); l.font = .systemFont(ofSize: 13); l.textColor = .secondaryLabelColor
        l.lineBreakMode = .byTruncatingTail; l.translatesAutoresizingMaskIntoConstraints = false
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(g); addSubview(l)
        NSLayoutConstraint.activate([
            g.leadingAnchor.constraint(equalTo: leadingAnchor, constant: iconFirst ? 12 : 8), g.centerYAnchor.constraint(equalTo: centerYAnchor), g.widthAnchor.constraint(equalToConstant: 16),
            l.leadingAnchor.constraint(equalTo: g.trailingAnchor, constant: 8), l.centerYAnchor.constraint(equalTo: centerYAnchor),
            l.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
        ])
        setAccessibilityRole(.button); setAccessibilityLabel(title); setAccessibilityHelp(tip)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hover = true }
    override func mouseExited(with e: NSEvent) { hover = false; pressed = false; hold?.invalidate() }
    override func mouseDown(with e: NSEvent) {
        pressed = true; held = false
        if menuProvider != nil {   // long press opens the same menu as right-click
            hold = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
                guard let self = self, self.pressed, let m = self.menuProvider?() else { return }
                self.held = true; self.pressed = false
                NSMenu.popUpContextMenu(m, with: e, for: self)
            }
        }
    }
    override func mouseUp(with e: NSEvent) {
        hold?.invalidate()
        let inside = bounds.contains(convert(e.locationInWindow, from: nil))
        let was = pressed; pressed = false
        if was && inside && !held { onClick() }
    }
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
    override func accessibilityPerformPress() -> Bool { onClick(); return true }
    override func draw(_ r: NSRect) {
        guard hover || pressed else { return }
        NSColor.labelColor.withAlphaComponent(pressed ? 0.12 : 0.06).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 0), xRadius: SB.rowRadius, yRadius: SB.rowRadius).fill()
    }
}

// MARK: list rows
final class TabButton: NSButton { var tabID: UUID? }

final class RowCell: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // the first click on an inactive window must work, not just activate it

    override var isFlipped: Bool { true }
    var hover = false { didSet { needsDisplay = true; closeBtn?.isHidden = !(hover || isCurrent) } }
    var isCurrent = false
    var divider = false
    var closeBtn: TabButton?
    var tabID: UUID?
    weak var app: App?
    var marked = false { didSet { needsDisplay = true } }   // part of a shift-click multi-selection
    var clickAction: (() -> Void)?
    /// Tab rows build their menu on the first right-click, not for every row on every sidebar reload.
    var menuProvider: (() -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? {
        if let id = tabID, let a = app, a.markedRows.count > 1, a.markedRows.contains(id) { return a.rowSelectionMenu(a.markedRows) }   // right-click on one of several shift-selected rows
        return menuProvider?() ?? self.menu
    }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hover = true }
    override func mouseExited(with e: NSEvent) { hover = false }
    override func draw(_ r: NSRect) {
        if divider {
            NSColor.separatorColor.setFill()
            NSRect(x: 9, y: SB.dividerInset, width: bounds.width - 18, height: 1).fill()
        }
        if marked {
            let box = NSRect(x: 8, y: (divider ? bounds.height - SB.rowH : 0) + 2, width: bounds.width - 16, height: SB.rowH - 4)
            let path = NSBezierPath(roundedRect: box, xRadius: SB.rowRadius, yRadius: SB.rowRadius)
            NSColor.controlAccentColor.withAlphaComponent(0.18).setFill(); path.fill()
            path.lineWidth = 1.5; NSColor.controlAccentColor.setStroke(); path.stroke()
        }
        if hover && !isCurrent {
            let top = divider ? bounds.height - SB.rowH : 0
            NSColor.labelColor.withAlphaComponent(0.06).setFill()
            NSBezierPath(roundedRect: NSRect(x: 8, y: top + 2, width: bounds.width - 16, height: SB.rowH - 4), xRadius: SB.rowRadius, yRadius: SB.rowRadius).fill()
        }
    }

    static func icon(_ t: Tab) -> NSImageView {
        let v = NSImageView(); v.translatesAutoresizingMaskIntoConstraints = false
        v.wantsLayer = true; v.layer?.cornerRadius = 4; v.layer?.masksToBounds = true
        if let f = t.favicon { v.image = f } else { v.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor }
        return v
    }
    // Symbol images are immutable and tinted per view, so every row and tile can share one loaded image.
    private static var symbols: [String: NSImage] = [:]
    static func symbol(_ name: String, _ size: CGFloat, _ w: NSFont.Weight, _ tint: NSColor) -> NSImageView {
        let v = NSImageView(); v.translatesAutoresizingMaskIntoConstraints = false
        let key = "\(name)|\(size)|\(w.rawValue)"
        if let img = symbols[key] { v.image = img }
        else if let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: w)) {
            symbols[key] = img; v.image = img
        }
        v.contentTintColor = tint
        return v
    }

    init(app: App, row: Row, current: Bool) {
        super.init(frame: .zero)
        isCurrent = current
        func label(_ s: String, _ w: NSFont.Weight, _ c: NSColor) -> NSTextField {
            let l = NSTextField(labelWithString: s); l.font = .systemFont(ofSize: 13, weight: w); l.textColor = c
            l.lineBreakMode = .byTruncatingTail; l.translatesAutoresizingMaskIntoConstraints = false; return l
        }
        let mid = bottomAnchor
        switch row {
        case .newTab:
            divider = true
            let half = SplitHalf(symbol: "plus", title: L("row.new_tab"), tip: L("tip.new_tab"), iconFirst: false) { [weak app] in app?.newTab() }
            let agent = SplitHalf(symbol: "sparkles", title: L("row.new_agent"), tip: L("tip.new_agent"), iconFirst: true) { [weak app] in app?.newAgent() }
            agent.menuProvider = { [weak app] in app?.agentMenu() }
            let line = NSView(); line.wantsLayer = true; line.translatesAutoresizingMaskIntoConstraints = false
            line.layer?.backgroundColor = NSColor.separatorColor.cgColor
            addSubview(half); addSubview(agent); addSubview(line)
            // The halves share the band under the divider, so their gaps above and below are equal.
            let band = NSLayoutGuide()
            addLayoutGuide(band)
            NSLayoutConstraint.activate([
                band.topAnchor.constraint(equalTo: topAnchor, constant: SB.dividerInset + 1),
                band.bottomAnchor.constraint(equalTo: bottomAnchor),
                half.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8), half.trailingAnchor.constraint(equalTo: centerXAnchor),
                agent.leadingAnchor.constraint(equalTo: centerXAnchor), agent.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                half.heightAnchor.constraint(equalToConstant: SB.rowH - 4), agent.heightAnchor.constraint(equalToConstant: SB.rowH - 4),
                half.centerYAnchor.constraint(equalTo: band.centerYAnchor), agent.centerYAnchor.constraint(equalTo: band.centerYAnchor),
                line.centerXAnchor.constraint(equalTo: centerXAnchor), line.widthAnchor.constraint(equalToConstant: 1),
                line.heightAnchor.constraint(equalToConstant: 16), line.centerYAnchor.constraint(equalTo: band.centerYAnchor),
            ])
            setAccessibilityRole(.group)
            return
        case .nav(let k):
            let g = RowCell.symbol(k.symbol, 15, .regular, .secondaryLabelColor)
            addSubview(g)
            NSLayoutConstraint.activate([
                g.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16), g.centerYAnchor.constraint(equalTo: centerYAnchor), g.widthAnchor.constraint(equalToConstant: 18),
            ])
            if k.isInput {
                let f = app.navField(k)   // cached on App: a sidebar rebuild keeps the typed text
                addSubview(f)
                NSLayoutConstraint.activate([
                    f.leadingAnchor.constraint(equalTo: g.trailingAnchor, constant: 8), f.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
                    f.centerYAnchor.constraint(equalTo: centerYAnchor),
                ])
            } else {
                let l = label(L(k.titleKey), .regular, .labelColor)
                addSubview(l)
                NSLayoutConstraint.activate([
                    l.leadingAnchor.constraint(equalTo: g.trailingAnchor, constant: 8), l.centerYAnchor.constraint(equalTo: centerYAnchor),
                    l.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
                ])
                toolTip = L(k.tipKey); setAccessibilityLabel(L(k.titleKey))
            }
        case .folder(let f):
            let g: NSView
            if let e = f.icon {
                let ev = label(e, .regular, .labelColor); ev.font = .systemFont(ofSize: 14); ev.alignment = .center
                ev.setContentHuggingPriority(.required, for: .horizontal); g = ev
            } else {
                let s = RowCell.symbol("folder.fill", 15, .regular, .secondaryLabelColor)
                s.symbolConfiguration = .init(hierarchicalColor: .secondaryLabelColor); g = s
            }
            let l = label(f.name, .semibold, .labelColor)
            l.setContentHuggingPriority(.required, for: .horizontal)
            let ch = RowCell.symbol(f.expanded ? "chevron.down" : "chevron.right", 11, .semibold, .tertiaryLabelColor)
            addSubview(g); addSubview(l); addSubview(ch)
            NSLayoutConstraint.activate([
                g.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16), g.centerYAnchor.constraint(equalTo: centerYAnchor), g.widthAnchor.constraint(equalToConstant: 18),
                l.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 40), l.centerYAnchor.constraint(equalTo: centerYAnchor),
                ch.leadingAnchor.constraint(equalTo: l.trailingAnchor, constant: 6), ch.centerYAnchor.constraint(equalTo: centerYAnchor),
                ch.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            ])
            let m = NSMenu()
            let r = m.addItem(withTitle: L("ctx.folder.rename"), action: #selector(App.menuRenameFolder(_:)), keyEquivalent: ""); r.target = app; r.representedObject = f.id
            let d = m.addItem(withTitle: L("ctx.folder.delete"), action: #selector(App.menuDeleteFolder(_:)), keyEquivalent: ""); d.target = app; d.representedObject = f.id
            menu = m
            setAccessibilityLabel(f.name)
        case .tab(let t, let indent):
            let x0: CGFloat = indent ? 32 : 16
            let ic = RowCell.icon(t)
            let l = label(t.title, .regular, current ? .labelColor : NSColor.labelColor.withAlphaComponent(0.85))
            let x = TabButton(title: "", target: app, action: #selector(App.closeRow(_:)))
            x.tabID = t.id; x.isBordered = false; x.contentTintColor = .tertiaryLabelColor
            x.toolTip = L("tip.close_tab"); x.setAccessibilityLabel(L("tip.close_tab"))
            x.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
            x.imagePosition = .imageOnly; x.translatesAutoresizingMaskIntoConstraints = false
            x.isHidden = !current; closeBtn = x
            addSubview(ic); addSubview(l); addSubview(x)
            NSLayoutConstraint.activate([
                ic.leadingAnchor.constraint(equalTo: leadingAnchor, constant: x0), ic.centerYAnchor.constraint(equalTo: centerYAnchor),
                ic.widthAnchor.constraint(equalToConstant: SB.iconSize), ic.heightAnchor.constraint(equalToConstant: SB.iconSize),
                l.leadingAnchor.constraint(equalTo: leadingAnchor, constant: x0 + 24), l.centerYAnchor.constraint(equalTo: centerYAnchor),
                l.trailingAnchor.constraint(equalTo: x.leadingAnchor, constant: -4),
                x.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10), x.centerYAnchor.constraint(equalTo: centerYAnchor),
                x.widthAnchor.constraint(equalToConstant: 18), x.heightAnchor.constraint(equalToConstant: 18),
            ])
            menuProvider = { [weak app] in app?.tabMenu(t) }
            tabID = t.id; self.app = app; marked = app.markedRows.contains(t.id)
            setAccessibilityLabel(t.title)
        }
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError() }
}

// MARK: footer: library button, space dots, space menu
final class SpaceDotsView: NSView {
    var count = 1 { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    var active = 0 { didSet { needsDisplay = true } }
    var hoverIdx = -1 { didSet { needsDisplay = true } }
    var onSelect: ((Int) -> Void)?
    override var intrinsicContentSize: NSSize { NSSize(width: CGFloat(max(count - 1, 0)) * SB.dotPitch + 16, height: 16) }
    func slot(_ i: Int) -> NSRect {
        let total = CGFloat(count - 1) * SB.dotPitch + 16
        let x0 = (bounds.width - total) / 2
        return NSRect(x: x0 + CGFloat(i) * SB.dotPitch, y: (bounds.height - 16) / 2, width: 16, height: 16)
    }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    func index(at e: NSEvent) -> Int {
        let p = convert(e.locationInWindow, from: nil)
        return (0..<count).first { slot($0).contains(p) } ?? -1
    }
    override func mouseMoved(with e: NSEvent) { hoverIdx = index(at: e) }
    override func mouseExited(with e: NSEvent) { hoverIdx = -1 }
    override func mouseDown(with e: NSEvent) { let i = index(at: e); if i >= 0 { onSelect?(i) } }
    override func draw(_ r: NSRect) {
        for i in 0..<count {
            let s = slot(i)
            let a: CGFloat = i == active ? 0.85 : (i == hoverIdx ? 0.45 : 0.25)
            NSColor.labelColor.withAlphaComponent(a).setFill()
            NSBezierPath(ovalIn: NSRect(x: s.midX - SB.dot / 2, y: s.midY - SB.dot / 2, width: SB.dot, height: SB.dot)).fill()
        }
    }
}

/// The sidebar's table: a click on an inactive window selects the row at once instead of only bringing the window forward.
final class SidebarTable: NSTableView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
    var onDelete: (() -> Void)?
    var onEscape: (() -> Void)?
    var onPlainClick: ((Int) -> Void)?
    var onClickDone: ((Int) -> Void)?
    var onShiftClick: ((Int) -> Bool)?   // row clicked with shift held; true when handled (NSTableView never asks shouldSelectRow for a shift-click)
    override func mouseDown(with e: NSEvent) {
        if e.modifierFlags.contains(.shift), e.clickCount < 2 {
            let r = row(at: convert(e.locationInWindow, from: nil))
            if r >= 0, onShiftClick?(r) == true { return }
        } else {
            let r = row(at: convert(e.locationInWindow, from: nil))
            if r >= 0 { onPlainClick?(r) }   // a plain click ends the selection and becomes the new anchor
            super.mouseDown(with: e)
            if r >= 0 { onClickDone?(r) }   // after the table's own tracking, which would otherwise take focus back
            return
        }
        super.mouseDown(with: e)
    }
    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 51, 117: onDelete?()   // Delete, Forward Delete: closes the shift-selected tabs
        case 53: onEscape?()
        default: super.keyDown(with: e)
        }
    }
}
