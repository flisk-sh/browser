import Cocoa
import WebKit

// Responsive device preview: per-tab size + user agent for the page card. Size and UA, plus touch events and
// an on-screen keyboard from MobileShim (devicePixelRatio is not emulated). Local only, no network of its own.

/// What the phone's own browser keeps of the screen: the status bar, the address bar, and in landscape the sides by the camera.
/// A page never gets that part, so a preview at the full screen size hid everything that did not fit (docs/adr/0004).
struct BrowserBars {
    var top: CGFloat = 0, bottom: CGFloat = 0, side: CGFloat = 0
    static let none = BrowserBars()
}

struct DevicePreset {
    let id: String, name: String, symbol: String, w: CGFloat, h: CGFloat, ua: String?, group: String
    var portrait = BrowserBars.none, landscape = BrowserBars.none
    var fixedOrientation: Bool { group == "Desktop" }
    func bars(landscape on: Bool) -> BrowserBars { on ? landscape : portrait }
    /// The part of the screen a page gets.
    func page(landscape on: Bool) -> CGSize {
        let s = on ? CGSize(width: h, height: w) : CGSize(width: w, height: h), b = bars(landscape: on)
        return CGSize(width: s.width - 2 * b.side, height: s.height - b.top - b.bottom)
    }
}

enum UAs {
    /// The desktop UA every tab sends. WKWebView's own string stops after "(KHTML, like Gecko)", which reads as a bare
    /// web view: sites such as GitHub then hide features they only give real browsers (passkeys, for one). A browser
    /// presents a browser, so this is Safari's shape on the same engine. Device preview overrides it per tab.
    static let macSafari = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15"
    static let iphone = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
    static let ipad = "Mozilla/5.0 (iPad; CPU OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
    static let android = "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0.0.0 Mobile Safari/537.36"
    static let crawler = "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)"
    static let options: [(String, String?)] = [("Default", nil), ("iPhone Safari", iphone), ("iPad Safari", ipad), ("Android Chrome", android), ("Search crawler", crawler)]
}

enum DeviceCatalog {
    static let all: [DevicePreset] = [
        DevicePreset(id: "iphone-se", name: "iPhone SE", symbol: "iphone.gen1", w: 375, h: 667, ua: UAs.iphone, group: "Phones",
                     portrait: BrowserBars(top: 20, bottom: 99), landscape: BrowserBars(top: 50)),
        DevicePreset(id: "iphone15", name: "iPhone 15 / 16", symbol: "iphone.gen3", w: 393, h: 852, ua: UAs.iphone, group: "Phones",
                     portrait: BrowserBars(top: 59, bottom: 134), landscape: BrowserBars(top: 50, side: 59)),
        DevicePreset(id: "iphone-max", name: "iPhone Pro Max", symbol: "iphone.gen3", w: 430, h: 932, ua: UAs.iphone, group: "Phones",
                     portrait: BrowserBars(top: 59, bottom: 134), landscape: BrowserBars(top: 50, side: 59)),
        DevicePreset(id: "pixel8", name: "Pixel 8", symbol: "iphone.gen3", w: 412, h: 915, ua: UAs.android, group: "Phones",
                     portrait: BrowserBars(top: 76), landscape: BrowserBars(top: 52)),
        DevicePreset(id: "galaxy-s24", name: "Galaxy S24", symbol: "iphone.gen3", w: 360, h: 780, ua: UAs.android, group: "Phones",
                     portrait: BrowserBars(top: 76), landscape: BrowserBars(top: 52)),
        DevicePreset(id: "ipad-mini", name: "iPad mini", symbol: "ipad.gen1", w: 744, h: 1133, ua: UAs.ipad, group: "Tablets"),
        DevicePreset(id: "ipad-11", name: "iPad Pro 11", symbol: "ipad", w: 834, h: 1194, ua: UAs.ipad, group: "Tablets"),
        DevicePreset(id: "ipad-13", name: "iPad Pro 13", symbol: "ipad", w: 1024, h: 1366, ua: UAs.ipad, group: "Tablets"),
        DevicePreset(id: "laptop", name: "Laptop", symbol: "laptopcomputer", w: 1280, h: 800, ua: nil, group: "Desktop"),
        DevicePreset(id: "desktop", name: "Desktop", symbol: "desktopcomputer", w: 1920, h: 1080, ua: nil, group: "Desktop"),
        DevicePreset(id: "responsive", name: "Responsive", symbol: "arrow.left.and.right.square", w: 600, h: 800, ua: nil, group: "Responsive"),
    ]
    static let groups = ["Phones", "Tablets", "Desktop", "Responsive"]
    static func named(_ id: String) -> DevicePreset? { all.first { $0.id == id } }
}

final class DeviceState {
    var preset: DevicePreset?
    var landscape = false
    var customUA: String?          // set from the UA menu; wins over the preset's UA
    var customSize: CGSize?        // Responsive only
    var on: Bool { preset != nil }
    var size: CGSize {
        guard let p = preset else { return .zero }
        var s = p.id == "responsive" ? (customSize ?? CGSize(width: p.w, height: p.h)) : CGSize(width: p.w, height: p.h)
        if landscape && !p.fixedOrientation { s = CGSize(width: s.height, height: s.width) }
        return s
    }
    var bars: BrowserBars { preset?.bars(landscape: landscape) ?? .none }
    /// What the page gets: the screen without the browser's own bars.
    var pageSize: CGSize { CGSize(width: size.width - 2 * bars.side, height: size.height - bars.top - bars.bottom) }
    var effectiveUA: String? { customUA ?? preset?.ua }
}

/// A label that lets the click reach the pill button under it, so the icon and title sit inside the button and it still opens.
final class PassThroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Backdrop + 28pt bar + the web view at its CSS size inside a host whose bounds are scaled to fit.
final class DeviceStage: NSView, NSTextFieldDelegate {
    unowned let app: App
    let backdrop = Surface(), barBG = Surface(), host = NSView(), frameOutline = Surface()
    /// The device pill: a hover button that holds its icon and title as subviews, hugging them with equal padding.
    let picker = HoverButton(frame: .zero)
    let pillIcon = NSImageView(), pillTitle = PassThroughLabel()
    let wField = NSTextField(), hField = NSTextField(), times = label("\u{00D7}", size: 12, color: Theme.text3)
    let rotate = HoverButton(symbol: "rotate.right", key: "tip.rotate", args: ["keys": "\u{2325}\u{2318}R"], size: 13, box: 26)
    let ua = HoverButton(symbol: "person.crop.rectangle", key: "tip.ua", size: 13, box: 26)
    let sim = HoverButton(symbol: "iphone.gen3", key: "tip.sim_open", args: ["keys": "\u{21E7}\u{2318}I"], size: 13, box: 26)
    let close = HoverButton(symbol: "xmark", key: "tip.device_exit", args: ["keys": "\u{2325}\u{2318}M"], size: 12, box: 26)
    let zoom = label("100%", size: 12, color: Theme.text3)
    let uaDot = Surface()
    /// The phone's own bars around the page: the clock at the top, the address in the bar the device has it in.
    let screen = Surface(), addressPill = Surface(), clock = label("9:41", size: 15, color: Theme.text), address = label("", size: 14, color: Theme.text2)
    private var urlWatch: NSKeyValueObservation?
    static let barH: CGFloat = 32
    weak var web: WKWebView?
    /// The width fields keep 48 pt only while they are editable (Responsive); otherwise they hug their digits.
    var fieldMinWidth: [NSLayoutConstraint] = []

    init(app: App, web: WKWebView) {
        self.app = app; self.web = web
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        backdrop.fill = Theme.cardBGAlt
        barBG.fill = Theme.statusBG
        frameOutline.stroke = Theme.cardBorder; frameOutline.strokeWidth = 1; frameOutline.radius = 6; frameOutline.passthrough = true
        host.wantsLayer = true; host.autoresizesSubviews = false; host.layer?.masksToBounds = true; host.layer?.cornerRadius = 6
        for v in [backdrop, host, frameOutline, barBG] as [NSView] { addSubview(v) }
        picker.restFill = Theme.hover; picker.hoverFill = Theme.hoverStrong; picker.layer?.cornerRadius = 7
        picker.heightAnchor.constraint(equalToConstant: 26).isActive = true
        pillIcon.translatesAutoresizingMaskIntoConstraints = false; pillIcon.contentTintColor = Theme.text2
        pillTitle.translatesAutoresizingMaskIntoConstraints = false; pillTitle.isEditable = false; pillTitle.isBordered = false
        pillTitle.drawsBackground = false; pillTitle.font = .systemFont(ofSize: 12, weight: .medium); pillTitle.textColor = Theme.text
        pillTitle.lineBreakMode = .byTruncatingTail; pillTitle.setContentHuggingPriority(.required, for: .horizontal)
        picker.addSubview(pillIcon); picker.addSubview(pillTitle)
        picker.onClick = { [weak self] in self?.pickPreset() }
        LocalizedTip.bind(picker, "tip.choose_device")
        for f in [wField, hField] {
            f.translatesAutoresizingMaskIntoConstraints = false; f.alignment = .center; f.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            f.delegate = self
        }
        fieldMinWidth = [wField, hField].map { $0.widthAnchor.constraint(greaterThanOrEqualToConstant: 48) }
        zoom.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        LocalizedTip.bind(wField, "dev.width"); LocalizedTip.bind(hField, "dev.height")
        rotate.onClick = { [weak self] in self?.app.rotateDevice() }
        ua.onClick = { [weak self] in self?.pickUA() }
        sim.onClick = { [weak self] in self?.app.openInSimulator() }
        close.onClick = { [weak self] in self?.app.toggleDevice() }
        uaDot.fill = Theme.ok; uaDot.radius = 3; uaDot.passthrough = true
        let row = NSStackView(views: [picker, wField, times, hField, zoom])
        row.orientation = .horizontal; row.spacing = 6; row.alignment = .centerY; row.translatesAutoresizingMaskIntoConstraints = false
        let right = NSStackView(views: [rotate, ua, sim, close])
        right.orientation = .horizontal; right.spacing = 2; right.alignment = .centerY; right.translatesAutoresizingMaskIntoConstraints = false
        barBG.addSubview(row); barBG.addSubview(right); ua.addSubview(uaDot)
        let line = Surface(); line.fill = Theme.hairline; line.passthrough = true; barBG.addSubview(line)
        NSLayoutConstraint.activate([
            barBG.topAnchor.constraint(equalTo: topAnchor), barBG.leadingAnchor.constraint(equalTo: leadingAnchor),
            barBG.trailingAnchor.constraint(equalTo: trailingAnchor), barBG.heightAnchor.constraint(equalToConstant: DeviceStage.barH),
            pillIcon.leadingAnchor.constraint(equalTo: picker.leadingAnchor, constant: 8), pillIcon.centerYAnchor.constraint(equalTo: picker.centerYAnchor),
            pillTitle.leadingAnchor.constraint(equalTo: pillIcon.trailingAnchor, constant: 5),
            pillTitle.centerYAnchor.constraint(equalTo: picker.centerYAnchor),
            pillTitle.trailingAnchor.constraint(equalTo: picker.trailingAnchor, constant: -8),
            row.leadingAnchor.constraint(equalTo: barBG.leadingAnchor, constant: 10), row.centerYAnchor.constraint(equalTo: barBG.centerYAnchor),
            right.trailingAnchor.constraint(equalTo: barBG.trailingAnchor, constant: -8), right.centerYAnchor.constraint(equalTo: barBG.centerYAnchor),
            uaDot.widthAnchor.constraint(equalToConstant: 6), uaDot.heightAnchor.constraint(equalToConstant: 6),
            uaDot.trailingAnchor.constraint(equalTo: ua.trailingAnchor, constant: -3), uaDot.topAnchor.constraint(equalTo: ua.topAnchor, constant: 3),
            line.leadingAnchor.constraint(equalTo: barBG.leadingAnchor), line.trailingAnchor.constraint(equalTo: barBG.trailingAnchor),
            line.bottomAnchor.constraint(equalTo: barBG.bottomAnchor), line.heightAnchor.constraint(equalToConstant: 1),
        ])
        screen.fill = Theme.statusBG; screen.passthrough = true
        addressPill.fill = Theme.hover; addressPill.radius = 11; addressPill.passthrough = true
        clock.font = .systemFont(ofSize: 15, weight: .semibold); address.alignment = .center; address.lineBreakMode = .byTruncatingMiddle
        for v in [clock, address] { v.translatesAutoresizingMaskIntoConstraints = true }
        for v in [screen, addressPill, clock, address] as [NSView] { v.setAccessibilityElement(false); host.addSubview(v) }
        host.addSubview(web)
        web.autoresizingMask = []
        urlWatch = web.observe(\.url, options: [.initial, .new]) { [weak self] w, _ in self?.address.stringValue = w.url?.host ?? "" }
        sync()
    }
    required init?(coder: NSCoder) { fatalError() }
    var state: DeviceState { app.tab.device }

    func sync() {
        let s = state, p = s.preset
        pillIcon.image = sym(p?.symbol ?? "iphone.gen3", 13, desc: p?.display)
        pillTitle.stringValue = p?.display ?? L("dev.device")
        let resp = p?.id == "responsive"
        fieldMinWidth.forEach { $0.isActive = resp }
        wField.isEditable = resp; hField.isEditable = resp
        wField.isBordered = resp; hField.isBordered = resp
        wField.drawsBackground = resp; hField.drawsBackground = resp
        wField.textColor = resp ? Theme.text : Theme.text2; hField.textColor = wField.textColor
        wField.stringValue = "\(Int(s.pageSize.width))"; hField.stringValue = "\(Int(s.pageSize.height))"
        rotate.isEnabled = !(p?.fixedOrientation ?? true)
        uaDot.isHidden = s.customUA == nil
        ua.toolTip = L(s.customUA == nil ? "tip.ua_default" : "tip.ua_override")
        needsLayout = true
    }
    @objc func controlTextDidEndEditing(_ n: Notification) {
        guard state.preset?.id == "responsive", let w = Double(wField.stringValue), let h = Double(hField.stringValue) else { sync(); return }
        app.setCustomSize(CGSize(width: min(max(w, 200), 4000), height: min(max(h, 200), 4000)))
    }

    override func layout() {
        super.layout()
        let b = bounds, bh = DeviceStage.barH
        backdrop.frame = b
        let s = state.size
        guard s.width > 0 else { return }
        let availW = b.width - 40, availH = b.height - bh - 40
        let k = max(0.1, min(1, availW / s.width, availH / s.height))
        let hw = (s.width * k).rounded(), hh = (s.height * k).rounded()
        let frame = NSRect(x: ((b.width - hw) / 2).rounded(), y: ((b.height - bh - hh) / 2).rounded(), width: hw, height: hh)
        host.frame = frame
        host.setBoundsSize(s)                       // scaled bounds: layout width stays truthful for CSS media queries
        let bars = state.bars, page = state.pageSize
        web?.frame = NSRect(x: bars.side, y: bars.bottom, width: page.width, height: page.height)
        layoutBars(bars, s)
        frameOutline.frame = frame.insetBy(dx: -1, dy: -1)
        zoom.stringValue = "\(Int((k * 100).rounded()))%"
        zoom.toolTip = L(k < 1 ? "tip.scaled" : "tip.actual")
    }

    private func layoutBars(_ b: BrowserBars, _ s: CGSize) {
        let shown = b.top + b.bottom + b.side > 0
        screen.isHidden = !shown; screen.frame = NSRect(origin: .zero, size: s)
        // Safari on a phone held upright has the address at the bottom; Chrome, and Safari in landscape, have it at the top.
        let below = b.bottom > 0
        clock.isHidden = !(shown && s.height > s.width && b.top >= 20)
        clock.sizeToFit()
        let clockH = below ? b.top : 24
        clock.frame.origin = CGPoint(x: 28, y: s.height - clockH + ((clockH - clock.frame.height) / 2).rounded())
        let pillH = min(36, (below ? b.bottom : b.top) - 10)
        addressPill.isHidden = !shown || pillH < 20; address.isHidden = addressPill.isHidden
        let y = below ? b.bottom - 10 - pillH : s.height - b.top + 6
        addressPill.frame = NSRect(x: b.side + 14, y: y, width: s.width - 2 * b.side - 28, height: pillH)
        let h = address.intrinsicContentSize.height
        address.frame = NSRect(x: addressPill.frame.minX + 12, y: (y + (pillH - h) / 2).rounded(), width: addressPill.frame.width - 24, height: h)
    }

    func pickPreset() {
        let m = NSMenu()
        for g in DeviceCatalog.groups {
            let h = NSMenuItem(title: L("dev.group." + g), action: nil, keyEquivalent: ""); h.isEnabled = false; m.addItem(h)
            for p in DeviceCatalog.all where p.group == g {
                let i = m.addItem(withTitle: "\(p.display)  \(Int(p.page(landscape: false).width))\u{00D7}\(Int(p.page(landscape: false).height))", action: #selector(chosePreset(_:)), keyEquivalent: "")
                i.target = self; i.representedObject = p.id; i.image = sym(p.symbol, 12)
                i.state = state.preset?.id == p.id ? .on : .off
            }
            m.addItem(.separator())
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: picker.bounds.height + 2), in: picker)
    }
    @objc func chosePreset(_ s: NSMenuItem) { if let id = s.representedObject as? String { app.setDevice(id) } }
    func pickUA() {
        let m = NSMenu()
        for (n, v) in UAs.options {
            let i = m.addItem(withTitle: uaName(n), action: #selector(choseUA(_:)), keyEquivalent: ""); i.target = self; i.representedObject = v ?? ""
            i.state = (state.customUA ?? "") == (v ?? "") && (state.customUA != nil || v == nil) ? .on : .off
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: ua.bounds.height + 2), in: ua)
    }
    @objc func choseUA(_ s: NSMenuItem) { let v = s.representedObject as? String ?? ""; app.setUserAgent(v.isEmpty ? nil : v) }
}

extension App {
    @objc func toggleDevice() {
        let t = tab
        if t.device.on { exitDevice(t) }
        else { setDevice(UserDefaults.standard.string(forKey: "device.last") ?? "iphone15") }
    }
    func setDevice(_ id: String) {
        guard let p = DeviceCatalog.named(id) else { return }
        let t = tab
        t.device.preset = p; t.device.customUA = nil
        if p.id != "responsive" || t.device.customSize == nil { t.device.customSize = nil }
        if p.fixedOrientation { t.device.landscape = false }
        UserDefaults.standard.set(id, forKey: "device.last")
        dropPreview()
        applyDevice(reload: true)
    }
    func exitDevice(_ t: Tab) {
        t.device.preset = nil; t.device.customUA = nil; t.device.landscape = false
        t.web.customUserAgent = UAs.macSafari
        deviceStage = nil
        t.web.removeFromSuperview()
        container.subviews.forEach { $0.removeFromSuperview() }
        t.web.autoresizingMask = [.width, .height]; t.web.frame = container.bounds
        container.addSubview(t.web)
        reloadForDevice(t)
        refreshChrome()
    }
    /// Called from show() and after any change: builds or refreshes the stage for the current tab.
    func applyDevice(reload: Bool = false) {
        let t = tab
        guard t.device.on else { deviceStage = nil; t.web.customUserAgent = UAs.macSafari; return }
        t.web.customUserAgent = t.device.effectiveUA
        if let s = deviceStage, s.web === t.web, s.superview === container { s.sync() }
        else {
            container.subviews.forEach { $0.removeFromSuperview() }
            let s = DeviceStage(app: self, web: t.web)
            container.addSubview(s); deviceStage = s
            NSLayoutConstraint.activate([s.leadingAnchor.constraint(equalTo: container.leadingAnchor), s.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                                         s.topAnchor.constraint(equalTo: container.topAnchor), s.bottomAnchor.constraint(equalTo: container.bottomAnchor)])
        }
        if reload { reloadForDevice(t) }
        refreshChrome()
    }
    func reloadForDevice(_ t: Tab) {      // a new UA only applies on the next navigation
        guard t.pending == nil, !t.shown.isEmpty, t.web.url != nil else { return }
        t.web.reloadFromOrigin()
    }
    @objc func rotateDevice() {
        let t = tab
        guard let p = t.device.preset, !p.fixedOrientation else { return }
        t.device.landscape.toggle()
        if reduceMotion { deviceStage?.sync() }
        else { NSAnimationContext.runAnimationGroup { $0.duration = 0.18; deviceStage?.sync(); deviceStage?.layoutSubtreeIfNeeded() } }
    }
    func setCustomSize(_ s: CGSize) { tab.device.customSize = s; deviceStage?.sync() }
    func setUserAgent(_ ua: String?) {
        guard tab.device.on else { return }
        tab.device.customUA = ua; applyDevice(reload: true)
    }
    @objc func prevPreset() { stepPreset(-1) }
    @objc func nextPreset() { stepPreset(1) }
    func stepPreset(_ d: Int) {
        guard let p = tab.device.preset, let i = DeviceCatalog.all.firstIndex(where: { $0.id == p.id }) else { return }
        let n = DeviceCatalog.all.count
        setDevice(DeviceCatalog.all[(i + d + n) % n].id)
    }

    // Menu validation: rotate only in device mode, simulator only for http(s) pages.
    @objc func validateMenuItem(_ m: NSMenuItem) -> Bool {
        guard !tabs.isEmpty else { return true }
        switch m.action {
        case #selector(toggleDevice): m.state = tab.device.on ? .on : .off; return true
        case #selector(rotateDevice): return tab.device.preset.map { !$0.fixedOrientation } ?? false
        case #selector(prevPreset), #selector(nextPreset): return tab.device.on
        case #selector(openInSimulator): return Simulator.webURL(for: tabURL(tab)) != nil
        case #selector(deleteSpace): return spaces.count > 1
        default: return true
        }
    }
}

extension DevicePreset { var display: String { id == "responsive" ? L("dev.responsive") : name } }
func uaName(_ n: String) -> String { n == "Default" ? L("dev.ua_default") : (n == "Search crawler" ? L("dev.ua_crawler") : n) }
