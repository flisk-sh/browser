import Cocoa

// Shared look: light/dark colour pairs, a layer-backed Surface that re-resolves colours on appearance change,
// and a hover button. Everything here is local drawing; no network.

func dyn(_ light: UInt32, _ dark: UInt32, a: CGFloat = 1) -> NSColor {
    NSColor(name: nil) { ap in
        let h = ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        return NSColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
    }
}

enum Theme {
    static let hairline    = dyn(0xDADADF, 0x2B2B2B)
    static let statusBG    = dyn(0xEDEDF0, 0x1A1A1A)
    static let cardBG      = dyn(0xFFFFFF, 0x383838)
    static let cardBGAlt   = dyn(0xF6F6F8, 0x2E2E2E)
    static let cardBorder  = dyn(0xD4D4D9, 0x4C4C4C)
    static let fieldBG     = dyn(0xFFFFFF, 0x1C1C1C)
    static let fieldRowSel = dyn(0xE8E8EE, 0x2A2A2A)
    static let text        = dyn(0x1C1C1E, 0xF2F2F2)
    static let text2       = dyn(0x6B6B70, 0xB0B0B0)
    static let text3       = dyn(0x9A9AA0, 0x7A7A7A)
    static let primaryBtnBG = dyn(0x1C1C1E, 0xE6E6E6)
    static let primaryBtnFG = dyn(0xFFFFFF, 0x111111)
    static let keycapBG    = dyn(0xE4E4E9, 0x3F3F3F)
    static let inlineKeyBG = dyn(0x1C1C1E, 0x0F0F0F)
    static let hover       = dyn(0x000000, 0xFFFFFF, a: 0.08)
    static let hoverStrong = dyn(0x000000, 0xFFFFFF, a: 0.14)
    static let scrim       = NSColor.black.withAlphaComponent(0.40)
    static let scrimLight  = NSColor.black.withAlphaComponent(0.25)
    static let ok   = dyn(0x12A150, 0x19C37D)
    static let warn = dyn(0xC98500, 0xE8B100)
    static let bad  = dyn(0xD13438, 0xFF6B6B)
    static let toolbarH: CGFloat = 40, statusH: CGFloat = 24
}

var reduceMotion: Bool { ProcessInfo.processInfo.environment["BROWSER_FORCE_MOTION"] != nil ? false : NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }   // BROWSER_FORCE_MOTION=1: debug only, lets screenshots prove the greeting cycle on a Mac with Reduce Motion on

extension NSView {
    func cg(_ c: NSColor?) -> CGColor? {
        var out: CGColor?
        effectiveAppearance.performAsCurrentDrawingAppearance { out = c?.cgColor }
        return out
    }
}

/// Layer-backed box. Colours are dynamic NSColors resolved in updateLayer, so light/dark switches just work.
class Surface: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // the first click on an inactive window must work, not just activate it

    var fill: NSColor? { didSet { needsDisplay = true } }
    var stroke: NSColor? { didSet { needsDisplay = true } }
    var strokeWidth: CGFloat = 1
    var radius: CGFloat = 0 { didSet { needsDisplay = true } }
    var clips = false { didSet { needsDisplay = true } }
    var drop: (opacity: Float, radius: CGFloat, dy: CGFloat)? { didSet { needsDisplay = true } }
    var passthrough = false
    init() {
        super.init(frame: .zero)
        wantsLayer = true; translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        guard let l = layer else { return }
        l.backgroundColor = cg(fill)
        l.borderColor = cg(stroke)
        l.borderWidth = stroke == nil ? 0 : strokeWidth
        l.cornerRadius = radius
        l.masksToBounds = clips
        if let s = drop {
            l.shadowColor = NSColor.black.cgColor; l.shadowOpacity = s.opacity; l.shadowRadius = s.radius; l.shadowOffset = CGSize(width: 0, height: s.dy)
        } else { l.shadowOpacity = 0 }
    }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
    override func hitTest(_ p: NSPoint) -> NSView? { passthrough ? nil : super.hitTest(p) }
}

func label(_ s: String = "", size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = Theme.text) -> NSTextField {
    let t = NSTextField(labelWithString: s)
    t.font = .systemFont(ofSize: size, weight: weight); t.textColor = color
    t.translatesAutoresizingMaskIntoConstraints = false
    t.lineBreakMode = .byTruncatingTail
    return t
}

func sym(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular, desc: String? = nil) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: desc)?.withSymbolConfiguration(.init(pointSize: size, weight: weight))
}

/// Flat button with a hover fill. Used for toolbar icons, toast close, pill buttons.
final class HoverButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // NSButton's default alignment insets make its frame taller than the box its constraints set, so a 20 pt button measured 26 pt in its row.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    var onClick: (() -> Void)?
    var restFill: NSColor? { didSet { paint() } }
    var hoverFill: NSColor? = Theme.hover
    private var tracking: NSTrackingArea?
    private var hovering = false { didSet { paint() } }
    convenience init(symbol name: String, label: String, size: CGFloat = 14, weight: NSFont.Weight = .regular, box: CGFloat = 28) {
        self.init(icon: sym(name, size, weight, desc: label), box: box)
        setAccessibilityLabel(label); toolTip = label
    }
    convenience init(icon: NSImage?, box: CGFloat = 28) {
        self.init(frame: .zero)
        image = icon
        imagePosition = .imageOnly; contentTintColor = Theme.text2
        widthAnchor.constraint(equalToConstant: box).isActive = true
        heightAnchor.constraint(equalToConstant: box).isActive = true
        layer?.cornerRadius = 7
    }
    /// Icon-only button whose tooltip and VoiceOver label both come from one localized key, kept in step with the language.
    convenience init(symbol name: String, key: String, args: [String: Any] = [:], size: CGFloat = 14, weight: NSFont.Weight = .regular, box: CGFloat = 28) {
        self.init(symbol: name, label: L(key, args), size: size, weight: weight, box: box)
        LocalizedTip.bind(self, key, args: args)
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false; bezelStyle = .regularSquare; wantsLayer = true
        title = ""                                  // NSButton(frame:) starts with the title "Button", which showed through the icon-only buttons and the device pill
        translatesAutoresizingMaskIntoConstraints = false
        target = self; action = #selector(fire)
        layer?.cornerRadius = 7
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func fire() { onClick?() }
    override var isEnabled: Bool { didSet { alphaValue = isEnabled ? 1 : 0.35 } }
    func setSymbol(_ name: String, _ label: String, size: CGFloat = 14, weight: NSFont.Weight = .regular) {
        image = sym(name, size, weight, desc: label); setAccessibilityLabel(label); toolTip = label
    }
    func paint() { layer?.backgroundColor = cg(hovering ? (hoverFill ?? restFill) : restFill) }
    override func viewDidChangeEffectiveAppearance() { paint() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
        addTrackingArea(t); tracking = t
    }
    override func mouseEntered(with e: NSEvent) { hovering = true }
    override func mouseExited(with e: NSEvent) { hovering = false }
    override var mouseDownCanMoveWindow: Bool { false }
}
