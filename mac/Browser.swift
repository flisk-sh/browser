import Cocoa
import WebKit

// Arc-style shell: vertical sidebar tabs, command bar, system WebKit or the Bun reader engine.
// Default search: search.flisk.si. Local-only stats.
let searchTemplate = "https://search.flisk.si/?q="
let home = URL(string: "https://search.flisk.si/")!
/// Query values: everything except letters, digits and - . _ ~ is percent-encoded, so & + = # never leak into the URL.
let queryValueChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

/// The one search URL for search.flisk.si, shared by the address bar, the palette, the Search row and the weather chip. nil when empty.
func searchURL(_ q: String) -> URL? {
    let t = q.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty { return nil }
    return URL(string: searchTemplate + (t.addingPercentEncoding(withAllowedCharacters: queryValueChars) ?? ""))
}

/// A bare loopback address typed without a scheme (localhost, *.localhost, 127.0.0.1, [::1], optional :port and path) opens over http://,
/// because local dev servers have no TLS. nil for anything else, including notlocalhost.com.
func loopbackURL(_ s: String) -> URL? {
    if s.contains(" ") || s.contains("://") { return nil }
    let end = s.firstIndex(where: { "/?#".contains($0) }) ?? s.endIndex
    let authority = String(s[s.startIndex..<end]).lowercased()
    var host = authority, port = ""
    if authority.hasPrefix("[") {
        guard let close = authority.firstIndex(of: "]") else { return nil }
        host = String(authority[authority.startIndex...close])
        port = String(authority[authority.index(after: close)...])
    } else if let colon = authority.firstIndex(of: ":") {
        host = String(authority[authority.startIndex..<colon])
        port = String(authority[colon...])
    }
    if !port.isEmpty && (!port.hasPrefix(":") || port.count < 2 || !port.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber })) { return nil }
    guard host == "localhost" || host.hasSuffix(".localhost") || host == "127.0.0.1" || host == "[::1]" else { return nil }
    return URL(string: "http://" + s)
}

/// Address bar and palette: a URL goes as is, a bare loopback host gets http://, a dotted word without spaces gets https://, anything else is a search.
func resolve(_ raw: String) -> URL {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.isEmpty { return home }
    if s.contains("://"), let u = URL(string: s) { return u }
    if let u = loopbackURL(s) { return u }
    if !s.contains(" "), s.contains("."), let u = URL(string: "https://" + s) { return u }
    return searchURL(s) ?? home
}

final class PillRow: NSTableRowView {
    override func drawSelection(in r: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: SB.rowRadius, yRadius: SB.rowRadius).fill()
    }
}
final class PaddedCell: NSTextFieldCell {
    func pad(_ r: NSRect) -> NSRect { r.insetBy(dx: 12, dy: 0) }
    override func drawingRect(forBounds r: NSRect) -> NSRect { super.drawingRect(forBounds: pad(r)) }
    override func edit(withFrame r: NSRect, in v: NSView, editor t: NSText, delegate d: Any?, event e: NSEvent?) { super.edit(withFrame: pad(r), in: v, editor: t, delegate: d, event: e) }
    override func select(withFrame r: NSRect, in v: NSView, editor t: NSText, delegate d: Any?, start: Int, length: Int) { super.select(withFrame: pad(r), in: v, editor: t, delegate: d, start: start, length: length) }
}

final class Tab {
    private var webStore: WKWebView?
    private let config: WKWebViewConfiguration
    weak var navigationDelegate: WKNavigationDelegate?   // makeTab sets it; agent tabs have none
    var onCreate: ((WKWebView) -> Void)?       // makeTab finishes the web view here
    init(config: WKWebViewConfiguration) { self.config = config }
    /// Created on first use, which is also how a discarded or restored-but-never-shown tab comes back.
    var web: WKWebView {
        if let w = webStore { return w }
        let w = WKWebView(frame: .zero, configuration: config)
        w.customUserAgent = UAs.macSafari   // a browser UA, not the bare web-view one (passkey support on GitHub needs it)
        w.navigationDelegate = navigationDelegate
        webStore = w; onCreate?(w); return w
    }
    var webIfLoaded: WKWebView? { webStore }   // for loops that must not resurrect a tab
    var isDiscarded: Bool { webStore == nil }
    var wasDiscarded = false
    var savedState: Any?                       // WKWebView.interactionState: back/forward list and scroll
    func discard() {
        guard let w = webStore else { return }
        savedState = w.interactionState; wasDiscarded = true
        w.stopLoading(); w.navigationDelegate = nil; w.removeFromSuperview()
        webStore = nil
    }
    var title = L("tab.new")
    var shown = ""
    var t0 = Date()
    var status = 200
    var fellBack = false
    var loadID = 0          // bumped on every load(); async callbacks capture it
    var bunMs: Int?
    var webkitMs: Int?
    var shownLeg = "webkit"  // which leg the user saw first: bun | webkit | skeleton
    var id = UUID()
    var isPrivate = false   // set by makeTab in a private window: nothing is written to history, stats or the session
    var space = UUID()
    var folder: UUID?
    var pinned = false
    var lastUsed = Date()
    var pinnedURL: URL?   // set when pinned; Cmd+W resets to it
    var favicon: NSImage?
    var faviconHost = ""
    let device = DeviceState()   // device preview, session only
    var pending: URL?   // restored tab: load only when first shown (keeps startup light)
    private var findStore: FindBar?
    /// This tab's find bar, made on first Cmd+F. It is hidden whenever the tab is left (App.show).
    var find: FindBar {
        if let f = findStore { return f }
        let f = FindBar(page: { [weak self] in self?.webIfLoaded })
        findStore = f; return f
    }
    var findIfMade: FindBar? { findStore }
}

final class App: NSObject, NSApplicationDelegate, NSTextFieldDelegate, WKNavigationDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var window: NSWindow!
    let bar = URLField()
    let stats = StatsModel()
    lazy var statusBar = StatusBar(model: stats)
    lazy var toolbar = PageToolbar(url: bar)
    lazy var palette = PaletteView()
    lazy var suggestions = AddressSuggestions()
    var barTyped = ""                              // what the person typed in the bar, without the inline completion
    var barShown = ""                              // what the bar showed after the last edit, completion included
    var barVisits: [Autocomplete.Visit] = []       // read from the visit log when the bar gets focus
    let counter = TrackerCounter()
    lazy var blockedCounter = BlockedCounter(file: statsURL.deletingLastPathComponent().appendingPathComponent("blocked.json"))
    lazy var plus = PlusPopover(app: self)
    var plusBtn: NSButton!
    var tipScheduled = false
    let table = SidebarTable()
    var trustedAsk: URL?   // the Ask URL our own Ask box just made; see loadSingle
    var markedRows: [UUID] = []   // tab rows selected with shift-click, in list order
    var rowAnchor: UUID?
    let tint = TintView()
    let grid = PinGridView()
    let sep1 = NSBox()
    let spaceBtn = NSButton(title: L("space.default"), target: nil, action: nil)
    let dots = SpaceDotsView()
    let profileBtn = NSButton(title: "", target: nil, action: nil)
    var sideView: NSView!
    var gridH: NSLayoutConstraint!
    var scrollTop: NSLayoutConstraint!
    var sideW: NSLayoutConstraint!
    var spaces: [Space] = []
    var curSpace: Space!
    var navFields: [NavKind: NavField] = [:]   // Search and Ask fields, kept across sidebar rebuilds so typed text survives
    var folders: [Folder] = []
    var rows: [Row] = []
    var saveWork: DispatchWorkItem?
    let container = Surface()
    var deviceStage: DeviceStage?
    var tabs: [Tab] = []
    var cur = 0
    var bunMode = false { didSet { if isPrivate && bunMode { bunMode = false } } }   // private windows never use the Bun engine
    /// Set by PrivateWindowController: the one non-persistent store every tab in this window shares. nil for the main window.
    var privateStore: WKWebsiteDataStore?
    var isPrivate: Bool { privateStore != nil }
    var engine: Process?
    lazy var term = TerminalPane(app: self)
    lazy var chat = ChatPane(app: self)
    lazy var toolsPop = ToolsPopover(app: self)
    lazy var control = ControlPanel(app: self)
    // status-bar cluster (Status.swift, Probes.swift)
    lazy var keepAwake: KeepAwake = { let k = KeepAwake(); k.onChange = { [weak self] in self?.refreshChips(); self?.awakeTick() }; return k }()
    lazy var portsPop = PortsPopover(app: self)
    lazy var connectionsPop = ConnectionsPopover(app: self)
    lazy var resourcesPop = ResourcesPopover(app: self)
    lazy var updatesPop = UpdatesPopover(app: self)
    lazy var remotePop = RemotePopover(app: self)
    lazy var usagePop = UsagePopover(app: self)
    let scanner = PortScanner(), sampler = ProcSampler(), updater = UpdateChecker()
    var connSnap = ConnSnapshot()
    var portsOurs: Int?, portsOther: Int?
    enum Usage { case today(DayStats), failed }
    var usage: Usage?
    var resSummary: String?
    var updateInfos: [UpdateInfo] = []
    var updateVersions: (bun: String, app: String) = ("?", "?")
    var engineExit: String?
    var awakeTimer: Timer?
    var curLayout = LayoutID.A
    var autoTimer: Timer?, lastSlot: AutoSlot?, splitTab: Tab?
    var layoutC: [NSLayoutConstraint] = []
    var rootView: NSView!
    var sidebarBeforeFocus = true
    // parallel preload (Bun preview over a hidden WebKit load)
    var engineReady = false
    var previewView: PreviewWeb?
    var previewTab: Tab?
    var previewWork: DispatchWorkItem?
    var tab: Tab { tabs[cur] }
    var spaceLead: NSLayoutConstraint!, toolbarTrail: NSLayoutConstraint!   // adjusted for right-to-left layouts (traffic lights stay on the physical left)

    // MARK: speed: tracker blocking (WebKit content rules), DNS prewarm
    var config = WKWebViewConfiguration()   // replaced by makeConfig(profile) at launch and on every profile switch
    let passkeys = Passkeys()
    var ruleList: WKContentRuleList?
    var blocking = true
    static let trackerDomains = ["doubleclick.net", "googlesyndication.com", "google-analytics.com", "googletagmanager.com",
        "googleadservices.com", "facebook.net", "connect.facebook.com", "hotjar.com", "scorecardresearch.com", "adnxs.com",
        "taboola.com", "outbrain.com", "criteo.com", "amazon-adsystem.com", "segment.io", "mixpanel.com", "fullstory.com",
        "quantserve.com", "chartbeat.com", "moatads.com", "adsrvr.org", "rubiconproject.com", "pubmatic.com", "openx.net"]
    func compileRules(_ done: @escaping () -> Void) {
        let rules = App.trackerDomains.map { d -> [String: Any] in
            ["trigger": ["url-filter": d.replacingOccurrences(of: ".", with: "\\.")], "action": ["type": "block"]] }
        let json = String(data: try! JSONSerialization.data(withJSONObject: rules), encoding: .utf8)!
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "trackers", encodedContentRuleList: json) { list, _ in
            self.ruleList = list; self.applyBlocking(); done()
        }
    }
    func applyBlocking() {
        guard let l = ruleList else { return }
        let u = config.userContentController   // every tab shares this; never touch a discarded tab's web view
        u.remove(l); if blocking { u.add(l) }
    }
    @objc func toggleBlocking() {
        blocking.toggle(); applyBlocking(); tab.web.reload()
        ToastCenter.show(ToastSpec(body: L(blocking ? "toast.block.on" : "toast.block.off"), id: "block")); refreshChrome()
    }
    func refreshChrome() {
        let has = tabs.indices.contains(cur)
        statusBar.update(bunMode: bunMode, fellBack: has ? tab.fellBack : false, blocking: blocking, bunMs: has ? tab.bunMs : nil, webkitMs: has ? tab.webkitMs : nil)
        refreshChips()
    }
    func prewarm(_ host: String) { DispatchQueue.global(qos: .utility).async { var r: UnsafeMutablePointer<addrinfo>?; getaddrinfo(host, "443", nil, &r); if r != nil { freeaddrinfo(r) } } }
    func controlTextDidEndEditing(_ n: Notification) { if (n.object as? NSTextField) === bar { suggestions.hide() } }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool { c === bar ? barCommand(textView, sel) : false }
    func controlTextDidChange(_ n: Notification) {
        if (n.object as? NSTextField) === bar { barTextChanged() }
        let u = resolve(bar.stringValue)
        if u.host != "search.flisk.si", let h = u.host { prewarm(h) }
    }

    // MARK: launch / UI
    func applicationDidFinishLaunching(_ n: Notification) {
        startWindow(); AgentControl.shared.startIfRequested()
        // After the first paint: load the terminal page and start its shell, so New Agent does not wait for WebKit, xterm.js, bun or the login shell.
        DispatchQueue.main.async { [weak self] in self?.term.warm() }
    }
    /// Builds the window. The main window and each private window run this same setup.
    func startWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 820),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        TrafficLights.keepAligned(window)

        // Whole window is frosted glass; the page floats on top as a rounded card.
        let root = NSVisualEffectView()
        root.material = .sidebar; root.blendingMode = .behindWindow; root.state = .active
        window.contentView = root
        let first = Space(name: L("space.default")); spaces = [first]; curSpace = first
        tint.set(spaceTint(first), animated: false)

        // Tint layer (per-space colour) sits between the vibrancy and all content.
        root.addSubview(tint)
        tint.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([tint.leadingAnchor.constraint(equalTo: root.leadingAnchor), tint.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tint.topAnchor.constraint(equalTo: root.topAnchor), tint.bottomAnchor.constraint(equalTo: root.bottomAnchor)])

        let side = NSView(); side.translatesAutoresizingMaskIntoConstraints = false
        side.wantsLayer = true; side.layer?.masksToBounds = true
        sideView = side

        spaceBtn.isBordered = false; spaceBtn.isHidden = true; spaceBtn.alignment = .left; spaceBtn.target = self; spaceBtn.action = #selector(renameSpace)
        spaceBtn.translatesAutoresizingMaskIntoConstraints = false
        LocalizedTip.bind(spaceBtn, "ax.space_name")

        let c = PaddedCell(textCell: ""); c.isEditable = true; c.isScrollable = true; c.usesSingleLineMode = true
        c.font = .systemFont(ofSize: 13); c.placeholderString = L("url.placeholder")
        bar.cell = c
        bar.isBordered = false; bar.drawsBackground = false; bar.focusRingType = .none
        bar.textColor = Theme.text
        bar.delegate = self; bar.target = self; bar.action = #selector(go)
        bar.onEndEditing = { [weak self] in self?.showAddress() }
        bar.onFocus = { [weak self] in self?.barFocused() }
        bar.translatesAutoresizingMaskIntoConstraints = false

        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.onDelete = { [weak self] ids in self?.closePinned(ids) }
        table.onDelete = { [weak self] in if let s = self, !s.markedRows.isEmpty { let ids = s.markedRows; s.markedRows = []; s.rowAnchor = nil; s.closePinned(ids) } }
        table.onPlainClick = { [weak self] r in
            guard let s = self, s.rows.indices.contains(r), case .tab(let t, _) = s.rows[r] else { return }
            s.rowAnchor = t.id
            if !s.markedRows.isEmpty { s.markedRows = []; s.paintRows() }
        }
        table.onClickDone = { [weak self] r in
            guard let s = self, s.rows.indices.contains(r), case .nav(let k) = s.rows[r], k.isInput else { return }
            s.window.makeFirstResponder(s.navField(k))   // a click anywhere on the Search / Ask row puts the cursor in its field
        }
        table.onShiftClick = { [weak self] r in
            guard let s = self, s.rows.indices.contains(r), case .tab(let t, _) = s.rows[r] else { return false }
            s.rowShiftSelect(t); return true   // select a range, do not switch tabs
        }
        table.onEscape = { [weak self] in self?.markedRows = []; self?.rowAnchor = nil; self?.paintRows() }
        // a custom box filled with the separator colour: it has no intrinsic height, so the 1 pt constraint below sets it
        sep1.translatesAutoresizingMaskIntoConstraints = false; sep1.boxType = .custom; sep1.borderWidth = 0
        sep1.fillColor = .separatorColor; sep1.contentViewMargins = .zero

        let col = NSTableColumn(identifier: .init("t")); col.resizingMask = .autoresizingMask
        table.addTableColumn(col); table.headerView = nil
        table.dataSource = self; table.delegate = self
        table.style = .plain; table.rowHeight = SB.rowH; table.intercellSpacing = NSSize(width: 0, height: 2)
        table.backgroundColor = .clear; table.selectionHighlightStyle = .regular
        table.target = self; table.doubleAction = #selector(rowDouble)
        let scroll = NSScrollView(); scroll.documentView = table
        scroll.drawsBackground = false; scroll.hasVerticalScroller = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        // footer: toggle sidebar glyph, space dots, space menu
        let footer = NSView(); footer.translatesAutoresizingMaskIntoConstraints = false
        func fbtn(_ sym: String, _ key: String, _ a: Selector, args: [String: Any] = [:]) -> NSButton {
            let b = NSButton(); b.isBordered = false; b.bezelStyle = .regularSquare; b.imagePosition = .imageOnly
            b.image = NSImage(systemSymbolName: sym, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
            LocalizedTip.bind(b, key, args: args)
            b.contentTintColor = .tertiaryLabelColor; b.target = self; b.action = a; b.translatesAutoresizingMaskIntoConstraints = false; return b
        }
        let lib = fbtn("sidebar.leading", "tip.sidebar", #selector(toggleSidebar))
        let chev = fbtn("chevron.down", "tip.space_menu", #selector(spaceMenu(_:)))
        dots.translatesAutoresizingMaskIntoConstraints = false
        dots.onSelect = { [weak self] i in self?.switchSpace(i) }
        let pb = fbtn("plus.circle", "tip.quick_panel", #selector(togglePlus), args: ["keys": "\u{21E7}\u{2318}J"]); plusBtn = pb
        footer.addSubview(lib); footer.addSubview(pb); footer.addSubview(dots); footer.addSubview(chev)
        NSLayoutConstraint.activate([
            lib.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 16), lib.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            pb.leadingAnchor.constraint(equalTo: lib.trailingAnchor, constant: 10), pb.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            chev.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -16), chev.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            dots.centerXAnchor.constraint(equalTo: footer.centerXAnchor), dots.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            dots.heightAnchor.constraint(equalToConstant: 16),
        ])

        profileBtn.isBordered = false; profileBtn.font = .systemFont(ofSize: 15); profileBtn.target = self; profileBtn.action = #selector(showProfileMenu)
        profileBtn.translatesAutoresizingMaskIntoConstraints = false; profileBtn.imagePosition = .imageOnly
        LocalizedTip.bind(profileBtn, "ax.profile"); refreshProfileButton()
        side.addSubview(profileBtn); profileBtn.widthAnchor.constraint(equalToConstant: 28).isActive = true; profileBtn.heightAnchor.constraint(equalToConstant: 28).isActive = true
        side.addSubview(toolbar.sideToggle); side.addSubview(toolbar.sideDownloads)
        toolbar.sideToggle.widthAnchor.constraint(equalToConstant: 28).isActive = true; toolbar.sideToggle.heightAnchor.constraint(equalToConstant: 28).isActive = true
        toolbar.sideDownloads.widthAnchor.constraint(equalToConstant: 28).isActive = true; toolbar.sideDownloads.heightAnchor.constraint(equalToConstant: 28).isActive = true
        side.addSubview(spaceBtn); side.addSubview(grid); side.addSubview(sep1)
        side.addSubview(scroll); side.addSubview(footer)
        gridH = grid.heightAnchor.constraint(equalToConstant: 0)
        scrollTop = scroll.topAnchor.constraint(equalTo: sep1.bottomAnchor, constant: 4)
        sideW = side.widthAnchor.constraint(equalToConstant: SB.width)
        spaceLead = spaceBtn.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 76)
        let sideHeaderY = spaceBtn.centerYAnchor
        NSLayoutConstraint.activate([
            spaceLead,
            spaceBtn.centerYAnchor.constraint(equalTo: side.topAnchor, constant: 23),
            toolbar.sideToggle.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 106), toolbar.sideToggle.centerYAnchor.constraint(equalTo: sideHeaderY),
            profileBtn.leadingAnchor.constraint(equalTo: toolbar.sideToggle.trailingAnchor, constant: 6), profileBtn.centerYAnchor.constraint(equalTo: sideHeaderY),
            toolbar.sideDownloads.leadingAnchor.constraint(equalTo: profileBtn.trailingAnchor, constant: 6), toolbar.sideDownloads.centerYAnchor.constraint(equalTo: sideHeaderY),
            grid.topAnchor.constraint(equalTo: side.topAnchor, constant: 48),
            grid.leadingAnchor.constraint(equalTo: side.leadingAnchor), grid.trailingAnchor.constraint(equalTo: side.trailingAnchor), gridH,
            sep1.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 8),
            sep1.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 9), sep1.trailingAnchor.constraint(equalTo: side.trailingAnchor, constant: -9),
            sep1.heightAnchor.constraint(equalToConstant: 1),   // a 1 pt hairline, as the split row divider; NSBox separators otherwise size to 5 pt
            scrollTop,
            scroll.leadingAnchor.constraint(equalTo: side.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: side.trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -2),
            footer.leadingAnchor.constraint(equalTo: side.leadingAnchor), footer.trailingAnchor.constraint(equalTo: side.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: side.bottomAnchor), footer.heightAnchor.constraint(equalToConstant: SB.footerH),
            sideW,
        ])

        container.radius = 14; container.clips = true
        container.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: container, queue: .main) { [weak self] _ in self?.arrangeSplit() }
        container.stroke = .separatorColor; container.strokeWidth = 0.5
        container.fill = .textBackgroundColor

        // chrome: top toolbar over the page card, bottom status bar across the whole window
        toolbar.toggle.onClick = { [weak self] in self?.toggleSidebar() }
        toolbar.sideToggle.onClick = { [weak self] in self?.toggleSidebar() }
        toolbar.sideDownloads.onClick = { [weak self] in self?.toggleDownloads() }
        toolbar.back.onClick = { [weak self] in self?.goBack() }
        toolbar.forward.onClick = { [weak self] in self?.goForward() }
        toolbar.reload.onClick = { [weak self] in self?.reloadOrStop() }
        toolbar.chat.onClick = { [weak self] in self?.toggleChat() }
        toolbar.tools.onClick = { [weak self] in self?.toggleTools() }
        toolbar.control.onClick = { [weak self] in self?.toggleControl() }
        toolbar.device.onClick = { [weak self] in self?.toggleDevice() }
        toolbar.downloads.onClick = { [weak self] in self?.toggleDownloads() }
        statusBar.engine.onClick = { [weak self] in self?.toggleEngine() }
        statusBar.trackers.onClick = { [weak self] in self?.toggleBlocking() }
        statusBar.refresh.onClick = { [weak self] in self?.reloadOrStop() }
        for (k, c) in statusChipList {
            switch k {
            case "usage": c.onClick = { [weak self] in self?.toggleUsage() }
            case "keepAwake": c.onClick = { [weak self] in self?.toggleKeepAwake() }; c.onSecondary = { [weak self, weak c] in if let c = c { self?.keepAwakeMenu(from: c) } }
            case "updates": c.onClick = { [weak self] in self?.toggleUpdates() }
            case "resources": c.onClick = { [weak self] in self?.toggleResources() }
            case "terminal": c.onClick = { [weak self] in self?.toggleTerminal() }
            case "ports": c.onClick = { [weak self] in self?.togglePorts() }
            case "remote": c.onClick = { [weak self] in self?.toggleRemote() }
            default: c.onClick = { [weak self] in self?.toggleConnections() }
            }
        }
        updater.localVersions { [weak self] b, a in self?.updateVersions = (b, a); self?.refreshChips() }
        counter.app = self
        config = makeConfig(profile)
        loadExtensionsAtLaunch()
        stats.seed(from: statsURL)
        palette.provider = { [weak self] q in self?.paletteItems(query: q) ?? [] }
        palette.onClose = { [weak self] in
            guard let s = self else { return }
            if s.paletteFromBar { s.focusBar() } else if s.tabs.indices.contains(s.cur) { s.window.makeFirstResponder(s.tab.web) }
        }

        rootView = root
        root.addSubview(side); root.addSubview(container); root.addSubview(chat); root.addSubview(toolbar); root.addSubview(statusBar); root.addSubview(term)
        toolbarTrail = toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10)
        NSLayoutConstraint.activate([
            side.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            side.topAnchor.constraint(equalTo: root.topAnchor),
            side.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor), statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            toolbar.leadingAnchor.constraint(equalTo: side.trailingAnchor), toolbarTrail,
            toolbar.topAnchor.constraint(equalTo: root.topAnchor), toolbar.heightAnchor.constraint(equalToConstant: Theme.toolbarH),
        ])   // container, terminal and chat are placed by applyLayout (Layout.swift)
        control.install(in: root, over: container)
        toolbar.setPrivate(isPrivate)
        toolbar.downloads.isHidden = sideShown
        refreshChrome()
        claimFocus()
        observeLanguage()
        applyLayout(ProcessInfo.processInfo.environment["BROWSER_LAYOUT"].flatMap { LayoutID(rawValue: $0.uppercased()) } ?? App.storedLayout)
        // Toasts and the menu bar follow whichever window is key (menu actions target that window's App).
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in self?.claimFocus() }
        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        prewarm("search.flisk.si")
        compileRules {
            if ProcessInfo.processInfo.environment["BENCH"] != nil { self.startBench() }
            else {
                // Auto mode: Bun reader first, WebKit (with tracker blocking) when a page needs JS.
                // Run in parallel, none blocking the window: Bun engine boot, the first WebKit load (see load) and tab restore.
                if !self.isPrivate {   // the Bun engine keeps its own cache and cookies, so a private window does not start it
                    self.bunMode = true; self.startEngine()
                    self.bunMode = ProcessInfo.processInfo.environment["ENGINE_PARALLEL"] != "0"
                    self.pollEngine()
                }
                if self.tabs.isEmpty && (self.isPrivate || !self.restore()) { self.addTab(url: home) }   // private windows never restore the saved session
                for u in self.pendingURLs { self.addTab(url: u) }; self.pendingURLs = []
                self.startAutoLayout(); self.finishLaunchLayout()
                if let demo = ProcessInfo.processInfo.environment["BROWSER_DEMO"] {   // debug: open a UI state at launch
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                        NSApp.activate(ignoringOtherApps: true); self.window.makeKeyAndOrderFront(nil)   // transient popovers close if the app is not active
                        switch demo {
                        case "palette": self.showPalette()
                        case "plus": self.togglePlus()
                        case "tip": self.showTips()
                        case "toast": ToastCenter.show(ToastSpec(body: "Demo toast", id: "demo"))
                        case "terminal": self.applyLayout(.B)
                        case "layouts": self.showChooser()
                        case "language": self.showLanguage()
                        case "welcome": self.showWelcome()
                        case "sidechat": self.applyLayout(.C)
                        case "tools": self.toggleTools()
                        case "device": self.setDevice("iphone15")
                        case "simulator": self.setDevice("iphone15"); self.openInSimulator()
                        case "ports": self.togglePorts()
                        case "connections": self.toggleConnections()
                        case "resources": self.toggleResources()
                        case "updates": self.toggleUpdates()
                        case "remote": self.toggleRemote()
                        case "profile":   // creates a throwaway profile and switches to it, then back to Default
                            let p = Profile(id: UUID(), name: "Demo", emoji: "\u{1F680}", colour: "blue"); ProfileStore.shared.add(p); self.switchProfile(p)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.showProfileMenu() }
                        case "private-test":   // debug: a login cookie set in one private window must not reach the next one
                            let base = ProcessInfo.processInfo.environment["BROWSER_PRIVATE_BASE"] ?? "http://127.0.0.1:8765"
                            let w = self.openPrivateWindow(url: URL(string: base + "/login"))
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { w.app.addTab(url: URL(string: base + "/check")) }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { w.app.window.close() }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { _ = self.openPrivateWindow(url: URL(string: base + "/check")) }
                        case "agent-harness": self.showAgentSettings()
                        case "agent-model": self.showAgentSettings(); AgentChooser.current?.step2(Harness.all[0])
                        case "agent-run": self.runAgent(Harness.all[0], model: "sonnet")
                        case "awake": self.keepAwake.start(.h1)
                        case "pins":   // pin every tab but the last two, put the second-to-last in a folder
                            let loose = self.tabs.filter { !$0.pinned }
                            for t in loose.dropLast(2) { self.pin(t) }
                            if loose.count >= 2 { self.newFolder(with: loose[loose.count - 2]) }
                        default: break
                        }
                    }
                }
            }
        }
    }
    var pendingURLs: [URL] = []
    // URL scheme flisk-browser://open?url=...  (used by the MCP server's open_in_browser)
    func application(_ application: NSApplication, open urls: [URL]) {
        for u in urls {
            if ["http", "https"].contains(u.scheme?.lowercased() ?? "") { if tabs.isEmpty { pendingURLs.append(u) } else { addTab(url: u) }; continue }   // links opened from other apps
            if u.scheme == "flisk-browser", u.host == "agent-control" {   // asks the user; nothing is enabled without their click
                if URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: { $0.name == "enable" && $0.value == "1" }) == true { AgentControl.requestEnableWhenReady() }
                continue
            }
            guard let c = URLComponents(url: u, resolvingAgainstBaseURL: false), c.host == "open",
                  let raw = c.queryItems?.first(where: { $0.name == "url" })?.value, let target = URL(string: raw), ["http", "https"].contains(target.scheme?.lowercased() ?? "") else { continue }   // never file:, javascript: or app schemes
            if tabs.isEmpty { pendingURLs.append(target) } else { addTab(url: target) }
        }
    }
    // MARK: session restore + pinned tabs + spaces (~/Library/Application Support/browser/session.json, version 2)
    var sessionURL: URL { ProfileStore.shared.sessionURL(profile) }   // per profile; Default keeps the original file
    func tabURL(_ t: Tab) -> String { t.pending?.absoluteString ?? t.shown }
    func save() {
        if benchActive || ProcessInfo.processInfo.environment["BROWSER_DEMO"] != nil { return }   // demo launches never touch the saved session
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }
    func isAsk(_ s: String) -> Bool { if let c = URLComponents(string: s), c.host == "chat.flisk.si", c.queryItems?.contains(where: { $0.name == "q" }) == true { return true }; return false }
    /// Session file writes run here, one at a time and in order. The snapshot is built on the main thread; the atomic write is not.
    static let sessionWriteQueue = DispatchQueue(label: "browser.session.write", qos: .utility)
    /// wait: true blocks until the file is written (used at quit, where a late async write would be lost).
    func saveNow(wait: Bool = false) {
        if benchActive || spaces.isEmpty || isPrivate { return }
        let saved = tabs.filter { tabURL($0).hasPrefix("http") && !isAsk(tabURL($0)) }
        let ids = Set(saved.map { $0.id })
        let tabRows: [[String: Any]] = saved.map { t in
            ["id": t.id.uuidString, "url": tabURL(t), "title": t.title, "pinnedURL": t.pinnedURL?.absoluteString ?? NSNull()] }
        let sp: [[String: Any]] = spaces.map { s in
            let mine = saved.filter { $0.space == s.id }
            let fl: [[String: Any]] = folders.filter { $0.space == s.id }.map { f in
                ["id": f.id.uuidString, "name": f.name, "expanded": f.expanded, "icon": f.icon ?? NSNull(),
                 "tabs": mine.filter { !$0.pinned && $0.folder == f.id }.map { $0.id.uuidString }] }
            let fids = Set(folders.map { $0.id })
            return ["id": s.id.uuidString, "name": s.name, "color": s.colorName,
                    "selected": (s.selected.flatMap { ids.contains($0) ? $0.uuidString : nil }) ?? NSNull(),
                    "pins": mine.filter { $0.pinned }.map { $0.id.uuidString },
                    "folders": fl,
                    "today": mine.filter { !$0.pinned && ($0.folder == nil || !fids.contains($0.folder!)) }.map { $0.id.uuidString }]
        }
        let obj: [String: Any] = ["version": 2, "currentSpace": curSpace.id.uuidString, "spaces": sp, "tabs": tabRows]
        guard let d = try? JSONSerialization.data(withJSONObject: obj) else { return }
        let url = sessionURL   // read on the main thread: it depends on the current profile
        let write = { () -> Void in do { try d.write(to: url, options: .atomic) } catch {} }
        if wait { App.sessionWriteQueue.sync(execute: write) } else { App.sessionWriteQueue.async(execute: write) }
    }
    func makeTab(space: UUID) -> Tab {
        let t = Tab(config: config)
        t.space = space; t.isPrivate = isPrivate
        t.navigationDelegate = self
        t.onCreate = { [weak self] w in w.uiDelegate = self; w.autoresizingMask = [.width, .height]
            if self?.control.mic.live == true { w.setAllMediaPlaybackSuspended(true) } }   // Control is listening: no page may talk to it
        return t
    }
    func restore() -> Bool {
        guard let d = try? Data(contentsOf: sessionURL), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return false }
        if (o["version"] as? Int) == 2 { return restoreV2(o) }
        // v1: {"tabs":[{url,title,pinned}], "current": url}. One space "Personal", pins in file order, the rest in today.
        guard let rows = o["tabs"] as? [[String: Any]], !rows.isEmpty else { return false }
        let curURL = o["current"] as? String ?? ""
        var pick = 0
        let sp = spaces[0]
        for r in rows {
            guard let us = r["url"] as? String, let u = URL(string: us) else { continue }
            let t = makeTab(space: sp.id)
            t.title = r["title"] as? String ?? us; t.shown = us; t.pending = u
            t.pinned = r["pinned"] as? Bool ?? false
            if t.pinned { t.pinnedURL = u }
            loadCachedFavicon(t)
            tabs.append(t)
            if us == curURL { pick = tabs.count - 1 }
        }
        if tabs.isEmpty { return false }
        curSpace = sp; show(pick)
        return true
    }
    func restoreV2(_ o: [String: Any]) -> Bool {
        guard let sps = o["spaces"] as? [[String: Any]], !sps.isEmpty, let trows = o["tabs"] as? [[String: Any]] else { return false }
        var rowByID: [String: [String: Any]] = [:]
        for r in trows { if let i = r["id"] as? String { rowByID[i] = r } }
        var built = Set<String>()
        spaces = []; folders = []
        func build(_ id: String, _ s: Space, pinned: Bool, folder: Folder?) {
            guard !built.contains(id), let r = rowByID[id], let us = r["url"] as? String, let u = URL(string: us) else { return }
            built.insert(id)
            let t = makeTab(space: s.id)
            if let uid = UUID(uuidString: id) { t.id = uid }
            t.title = r["title"] as? String ?? us; t.shown = us; t.pending = u
            t.pinned = pinned; t.folder = folder?.id
            if pinned { t.pinnedURL = (r["pinnedURL"] as? String).flatMap { URL(string: $0) } ?? u }
            loadCachedFavicon(t)
            tabs.append(t)
        }
        for s in sps {
            let sc = Space(id: (s["id"] as? String).flatMap { UUID(uuidString: $0) } ?? UUID(), name: s["name"] as? String ?? "Space", colorName: s["color"] as? String ?? "brown")
            sc.selected = (s["selected"] as? String).flatMap { UUID(uuidString: $0) }
            spaces.append(sc)
            for id in s["pins"] as? [String] ?? [] { build(id, sc, pinned: true, folder: nil) }
            for f in s["folders"] as? [[String: Any]] ?? [] {
                let fo = Folder(id: (f["id"] as? String).flatMap { UUID(uuidString: $0) } ?? UUID(), name: f["name"] as? String ?? "Folder",
                                expanded: f["expanded"] as? Bool ?? false, space: sc.id, icon: f["icon"] as? String)
                folders.append(fo)
                for id in f["tabs"] as? [String] ?? [] { build(id, sc, pinned: false, folder: fo) }
            }
            for id in s["today"] as? [String] ?? [] { build(id, sc, pinned: false, folder: nil) }
        }
        for r in trows { if let id = r["id"] as? String { build(id, spaces[0], pinned: false, folder: nil) } }
        if tabs.isEmpty { spaces = [Space(name: L("space.default"))]; curSpace = spaces[0]; return false }
        curSpace = spaces.first { $0.id.uuidString == (o["currentSpace"] as? String) } ?? spaces[0]
        tint.set(spaceTint(curSpace), animated: false)
        if let k = tabs.firstIndex(where: { $0.space == curSpace.id && $0.id == curSpace.selected }) ?? tabs.firstIndex(where: { $0.space == curSpace.id }) { show(k) }
        else { addTab(url: home) }
        return true
    }
    @objc func togglePin() { pin(tab) }
    func pin(_ t: Tab) {
        t.pinned.toggle()
        if t.pinned { t.pinnedURL = URL(string: tabURL(t)); t.folder = nil } else { t.pinnedURL = nil }
        reloadSidebar(); save()
        ToastCenter.show(ToastSpec(body: L(t.pinned ? "toast.pinned" : "toast.unpinned"), id: "pin"))
    }
    func setStatus(_ t: String) { statusBar.flash(t); window.title = t }
    // MARK: "+" quick panel
    @objc func togglePlus() {
        if plus.isShown { plus.performClose(nil); return }
        if PopoverToggle.justClosed(plus) { return }
        if !sideShown { toggleSidebar() }
        plus.reload()
        plus.show(relativeTo: plusBtn.bounds, of: plusBtn, preferredEdge: .maxY)
        DispatchQueue.main.async { self.plus.focusAsk() }
        if let out = ProcessInfo.processInfo.environment["PLUS_SNAP"], let v = plus.contentViewController?.view {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                if let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out)) }
            }
        }
    }
    func openAsk(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.contains("://") || (!t.contains(" ") && t.contains(".")) { addTab(url: resolve(t)); return }
        if let u = AskComposer.askURL(t) { trustedAsk = u; addTab(url: u) }
    }
    func openChip(_ base: String, _ q: String) {
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s }
        switch base {
        case "site": if q.isEmpty { focusBar() } else { addTab(url: resolve(q)) }
        case "weather": addTab(url: searchURL(q.isEmpty ? "weather" : "weather " + q))
        default: addTab(url: URL(string: q.isEmpty ? base : base + "?q=" + enc(q)))
        }
    }
    /// Setup page for the MCP server: the config an agent needs, with the script path resolved from the app bundle
    /// (engineDir), or a plain note when engine/mcp.ts is not present in this build.
    @objc func showMCP() {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
        let found = FileManager.default.fileExists(atPath: engineDir().appendingPathComponent("mcp.ts").path)
        let body = found
            ? "<p>\(esc(L("mcp.add")))</p><pre dir=\"ltr\" style='background:#8882;padding:1rem;border-radius:8px;white-space:pre-wrap'>\(esc(mcpConfigJSON()))</pre>"
            : "<p>\(esc(L("mcp.not_found")))</p>"
        let h = "<!doctype html><html lang=\"\(Localizer.shared.code)\" dir=\"\(Localizer.shared.isRTL ? "rtl" : "ltr")\"><meta charset=utf-8><body style='font:15px system-ui;margin:2rem;max-width:42rem'><h2>\(esc(L("mcp.title")))</h2><p>\(esc(L("mcp.tools")))</p>\(body)<p>\(esc(L("mcp.open_hint"))) <code dir=\"ltr\">flisk-browser://open?url=https%3A%2F%2Fexample.com</code></p>"
        addTab(url: nil); tab.title = L("mcp.tab_title"); reloadSidebar()
        tab.web.loadHTMLString(h, baseURL: nil)
    }
    @objc func toggleTools() {
        if toolsPop.isShown { toolsPop.performClose(nil); return }
        if PopoverToggle.justClosed(toolsPop) { return }
        toolsPop.reload()
        toolsPop.show(relativeTo: toolbar.tools.bounds, of: toolbar.tools, preferredEdge: .maxY)
    }
    @objc func showTips() { TipModal.show(in: window.contentView!) }
    var paletteFromBar = false
    @objc func showPalette() {
        if let t = TipModal.current { t.dismiss(animated: false) }
        if palette.isOpen { palette.close(); return }
        paletteFromBar = (window.firstResponder as? NSText)?.delegate === bar
        palette.present(in: window.contentView!, focus: window)
    }
    func paletteItems(query q: String) -> [PaletteItem] {
        var out: [PaletteItem] = []
        let cur = tabs.indices.contains(cur) ? tabs[cur] : nil
        let order = tabs.sorted { ($0 === cur ? Date.distantFuture : $0.lastUsed) > ($1 === cur ? Date.distantFuture : $1.lastUsed) }
        for t in order {
            let h = URL(string: tabURL(t))?.host ?? tabURL(t)
            out.append(PaletteItem(id: t.id.uuidString, kind: .tab, title: t.title, subtitle: h, keywords: ["tab"], isCurrent: t === cur, isPinned: t.pinned, used: t.lastUsed,
                                   run: { [weak self] in if let i = self?.idx(t.id) { self?.show(i) } }))
        }
        func cmd(_ id: String, _ title: String, _ sym: String, _ key: String?, _ sub: String? = nil, _ kw: [String] = [], _ f: @escaping () -> Void) {
            let en = Localizer.shared.english("cmd." + id)
            out.append(PaletteItem(id: id, kind: .command, title: title, subtitle: sub, symbol: sym, shortcut: key, keywords: kw + (en.map { [$0] } ?? []), run: f))
        }
        cmd("new", L("cmd.new"), "plus", "⌘T") { [weak self] in self?.newTab() }
        cmd("agent", L("cmd.agent"), "sparkles", nil, L("cmd.agent_sub"), ["agent", "claude", "codex", "ai"]) { [weak self] in self?.newAgent() }
        cmd("control", L("cmd.control"), "waveform", "\u{2303}\u{2325}Space", L("cmd.control_sub"), ["control", "voice", "talk", "speak", "dictate", "click", "ai"]) { [weak self] in self?.control.open() }
        cmd("annotate", L("cmd.annotate"), "pencil.tip.crop.circle", nil, L("cmd.annotate_sub"), ["annotate", "fix", "contrast", "highlight", "feedback"]) { [weak self] in self?.toggleAnnotate() }
        cmd("close", L("cmd.close"), "xmark", "⌘W") { [weak self] in self?.closeTab() }
        cmd("pin", cur?.pinned == true ? L("cmd.unpin") : L("cmd.pin"), "pin", "⌘D", nil, ["pin", "unpin"]) { [weak self] in self?.togglePin() }
        cmd("engine", L("cmd.engine", ["mode": L(bunMode ? "eng.parallel" : "eng.webkit")]), "bolt", "⌘E", L("cmd.engine_sub"), ["engine", "bun", "webkit", "reader"]) { [weak self] in self?.toggleEngine() }
        cmd("block", L(blocking ? "cmd.block_on" : "cmd.block_off"), "shield", "⌘B", nil, ["trackers", "ads", "privacy"]) { [weak self] in self?.toggleBlocking() }
        let avg = stats.avg(engine: "webkit").map { L("cmd.stats_avg", ["ms": $0]) + " · " } ?? ""
        cmd("stats", L("cmd.stats"), "chart.bar", "⌘Y", avg + L("cmd.stats_sub", ["n": stats.blocked]), ["stats", "speed", "benchmark"]) { [weak self] in self?.showStats() }
        cmd("back", L("cmd.back"), "chevron.backward", "⌘[") { [weak self] in self?.goBack() }
        cmd("fwd", L("cmd.fwd"), "chevron.forward", "⌘]") { [weak self] in self?.goForward() }
        cmd("reload", L("cmd.reload"), "arrow.clockwise", "⌘R") { [weak self] in self?.reloadPage() }
        cmd("addr", L("cmd.addr"), "link", "⌘L") { [weak self] in self?.focusBar() }
        cmd("sidebar", L("cmd.sidebar"), "sidebar.leading", "⌘S") { [weak self] in self?.toggleSidebar() }
        cmd("terminal", L("cmd.terminal"), "terminal", "⌘J", L("cmd.terminal_sub"), ["terminal", "shell", "console", "zsh"]) { [weak self] in self?.toggleTerminal() }
        cmd("chat", L("cmd.chat"), "bubble.left.fill", "⌘;", L("cmd.chat_sub"), ["chat", "ask", "assistant"]) { [weak self] in self?.toggleChat() }
        let dOn = cur?.device.on == true
        cmd("device", dOn ? L("cmd.device_exit") : L("cmd.device"), "ipad.and.iphone", "\u{2325}\u{2318}M", L("cmd.device_sub"), ["device", "responsive", "mobile", "iphone", "ipad", "android", "viewport", "resize"]) { [weak self] in self?.toggleDevice() }
        if dOn { cmd("rotate", L("cmd.rotate"), "rotate.right", "\u{2325}\u{2318}R", nil, ["rotate", "landscape", "portrait"]) { [weak self] in self?.rotateDevice() } }
        if dOn || !q.isEmpty { for p in DeviceCatalog.all where p.id != "responsive" { cmd("device." + p.id, L("cmd.preview_as", ["name": p.display]), p.symbol, nil, "\(Int(p.page(landscape: false).width)) x \(Int(p.page(landscape: false).height))", [p.group.lowercased(), "ua", "device", "preview"]) { [weak self] in self?.setDevice(p.id) } } }
        if dOn { for (n, v) in UAs.options { cmd("ua." + n, L("cmd.ua", ["name": uaName(n)]), "person.crop.rectangle", nil, nil, ["ua", "user agent"]) { [weak self] in self?.setUserAgent(v) } } }
        if let c = cur, let u = Simulator.webURL(for: tabURL(c)) { cmd("sim", L("cmd.sim"), "iphone.gen3", "\u{21E7}\u{2318}I", u.host, ["simulator", "xcode", "ios", "simctl", "iphone"]) { [weak self] in self?.openInSimulator() } }
        cmd("layout", L("cmd.layout"), "rectangle.split.3x1", "⇧⌘L", L("cmd.layout_sub"), ["layout", "panes", "split"]) { [weak self] in self?.showChooser() }
        cmd("tools", L("cmd.tools"), "square.grid.2x2", nil) { [weak self] in self?.toggleTools() }
        cmd("ports", L("cmd.ports"), "powerplug", "⇧⌘P", L("cmd.ports_sub"), ["ports", "listen", "localhost", "lsof"]) { [weak self] in self?.togglePorts() }
        cmd("resources", L("cmd.resources"), "memorychip", "⇧⌘M", L("cmd.resources_sub"), ["memory", "ram", "cpu", "discard", "tabs"]) { [weak self] in self?.toggleResources() }
        cmd("connections", L("cmd.connections"), "server.rack", "⇧⌘C", L("cmd.connections_sub"), ["engine", "mcp", "agents", "status"]) { [weak self] in self?.toggleConnections() }
        cmd("awake", L(keepAwake.isOn ? "cmd.awake_on" : "cmd.awake_off"), "cup.and.saucer", "⇧⌘K", L("cmd.awake_sub"), ["caffeinate", "sleep", "awake"]) { [weak self] in self?.toggleKeepAwake() }
        cmd("updates", L("cmd.updates"), "arrow.down.circle", nil, L("cmd.updates_sub"), ["update", "upgrade", "version"]) { [weak self] in self?.toggleUpdates() }
        cmd("tips", L("cmd.tips"), "lightbulb", nil) { [weak self] in self?.showTips() }
        let langKW = ["language", "langue", "idioma", "Sprache", "язык", "мова", "语言", "言語", "언어", "لغة", "भाषा", "שפה", "lingua", "taal", "dil"]
        cmd("profiles", L("cmd.profiles"), "person.crop.circle", "\u{2325}\u{2318}P", L("cmd.profiles_sub"), ["profile", "account", "flisk", "sso", "login", "passkey"]) { [weak self] in self?.showProfileMenu() }
        cmd("language", L("cmd.language"), "globe", nil, L("cmd.language_sub"), langKW) { [weak self] in self?.showLanguage() }
        cmd("welcome", L("cmd.welcome"), "hand.wave", nil, L("cmd.welcome_sub"), ["welcome", "hello", "greeting", "вітаємо", "hola", "bonjour"]) { [weak self] in self?.showWelcome() }
        if !q.isEmpty {
            let u = resolve(q)
            let isURL = !q.contains(" ") && (q.contains(".") || q.contains("://"))
            out.append(PaletteItem(id: "create", kind: .create, title: L(isURL ? "cmd.open_q" : "cmd.search_q", ["q": q]), run: { [weak self] in self?.addTab(url: u) }))
        }
        return out
    }
    @objc func showFind() { tab.find.open(in: container) }
    @objc func findNext() { tab.find.step(backwards: false, in: container) }
    @objc func findPrevious() { tab.find.step(backwards: true, in: container) }
    @objc func reloadOrStop() { if tab.web.isLoading { tab.web.stopLoading() } else { reloadPage() } }

    func buildMenu() {
        func item(_ m: NSMenu, _ t: String, _ a: Selector, _ k: String, _ mask: NSEvent.ModifierFlags? = nil, tag: Int = 0) {
            let i = m.addItem(withTitle: t, action: a, keyEquivalent: k)
            i.target = (k.isEmpty || a == #selector(NSApplication.terminate(_:)) || ["cut:", "copy:", "paste:", "selectAll:"].contains(NSStringFromSelector(a))) ? nil : self
            if let mk = mask { i.keyEquivalentModifierMask = mk }
            i.tag = tag
        }
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem); let app = NSMenu(); appItem.submenu = app
        item(app, L("menu.quit"), #selector(NSApplication.terminate(_:)), "q")
        let tabItem = NSMenuItem(title: L("menu.tab"), action: nil, keyEquivalent: ""); main.addItem(tabItem); let tm = NSMenu(title: L("menu.tab")); tabItem.submenu = tm
        item(tm, L("menu.new_tab"), #selector(newTab), "t")
        item(tm, L("menu.close_tab"), #selector(closeTab), "w")
        item(tm, L("menu.pin_toggle"), #selector(togglePin), "d")
        item(tm, L("menu.new_private"), #selector(newPrivateWindow), "n", [.command, .shift])   // File > New Private Window
        item(tm, L("menu.new_folder"), #selector(newFolderCmd), "n", [.command, .option, .shift])   // moved from Cmd+Shift+N, which is now the private window
        item(tm, L("menu.palette"), #selector(showPalette), "k")
        item(tm, L("menu.quick_panel"), #selector(togglePlus), "j", [.command, .shift])
        item(tm, L("menu.tips"), #selector(showTips), "")
        item(tm, L("menu.focus_bar"), #selector(focusBar), "l")
        item(tm, L("menu.back"), #selector(goBack), "[")
        item(tm, L("menu.forward"), #selector(goForward), "]")
        item(tm, L("menu.reload"), #selector(reloadPage), "r")
        let printItem = tm.addItem(withTitle: L("menu.print"), action: #selector(printPage), keyEquivalent: "p")   // File > Print
        printItem.target = self; printItem.image = sym("printer", 13, desc: L("menu.print"))
        let pdfItem = tm.addItem(withTitle: L("menu.save_pdf"), action: #selector(savePageAsPDF), keyEquivalent: "")   // File > Save Page as PDF
        pdfItem.target = self; pdfItem.image = sym("doc.richtext", 13, desc: L("menu.save_pdf"))
        let importItem = tm.addItem(withTitle: L("menu.import"), action: isPrivate ? nil : #selector(importFromBrowser), keyEquivalent: ""); importItem.target = self
        item(tm, L("menu.engine"), #selector(toggleEngine), "e")
        item(tm, L("menu.stats"), #selector(showStats), "y")
        item(tm, L("menu.block"), #selector(toggleBlocking), "b")
        item(tm, L("menu.sidebar"), #selector(toggleSidebar), "s")
        item(tm, L("menu.next_tab"), #selector(nextTab), "}")
        item(tm, L("menu.prev_tab"), #selector(prevTab), "{")
        let toolItem = NSMenuItem(title: L("menu.tools"), action: nil, keyEquivalent: ""); main.addItem(toolItem); let tlm = NSMenu(title: L("menu.tools")); toolItem.submenu = tlm
        item(tlm, L("menu.browser"), #selector(focusBrowser), "b", [.command, .shift])
        item(tlm, L("menu.files"), #selector(revealFiles), "f", [.command, .shift])
        item(tlm, L("menu.terminal"), #selector(toggleTerminal), "j")
        item(tlm, L("menu.chat"), #selector(toggleChat), ";")
        item(tlm, L("menu.control"), #selector(toggleControl), "")
        item(tlm, L("menu.annotate"), #selector(toggleAnnotate), "")
        item(tlm, L("menu.agent_settings"), #selector(showAgentSettings), "")
        item(tlm, L("menu.device"), #selector(toggleDevice), "m", [.command, .option])
        item(tlm, L("menu.rotate"), #selector(rotateDevice), "r", [.command, .option])
        item(tlm, L("menu.prev_device"), #selector(prevPreset), "[", [.command, .option])
        item(tlm, L("menu.next_device"), #selector(nextPreset), "]", [.command, .option])
        item(tlm, L("menu.sim"), #selector(openInSimulator), "i", [.command, .shift])
        item(tlm, L("menu.android"), #selector(openInAndroid), "")
        item(tlm, L("menu.tasks"), #selector(showStats), "")
        item(tlm, L("menu.layout"), #selector(showChooser), "l", [.command, .shift])
        for (n, id) in LayoutID.allCases.enumerated() { item(tlm, L("menu.layout_pick", ["id": id.key, "title": id.spec.title]), #selector(pickLayout(_:)), id.key.lowercased(), [.command, .option], tag: n) }
        let autoMenu = NSMenuItem(title: L("menu.auto_layout"), action: #selector(toggleAutoLayout), keyEquivalent: ""); autoMenu.target = self
        autoMenu.state = App.autoOn ? .on : .off; tlm.addItem(autoMenu)
        item(tlm, L("menu.ports"), #selector(togglePorts), "p", [.command, .shift])
        item(tlm, L("menu.resources"), #selector(toggleResources), "m", [.command, .shift])
        item(tlm, L("menu.connections"), #selector(toggleConnections), "c", [.command, .shift])
        item(tlm, L("menu.awake"), #selector(toggleKeepAwake), "k", [.command, .shift])
        item(tlm, L("menu.updates"), #selector(toggleUpdates), "")
        item(tlm, L("menu.profiles"), #selector(showProfileMenu), "p", [.command, .option])
        item(tlm, L("menu.language"), #selector(showLanguage), "")
        item(tlm, L("menu.welcome"), #selector(showWelcome), "")
        let acItem = NSMenuItem(title: L("menu.agent_control"), action: isPrivate ? nil : #selector(toggleAgentControl), keyEquivalent: ""); acItem.target = self
        acItem.state = AgentControl.shared.isOn ? .on : .off; tlm.addItem(acItem)   // off by default; see AgentControl.swift
        let spItem = NSMenuItem(title: L("menu.space"), action: nil, keyEquivalent: ""); main.addItem(spItem); let sm = NSMenu(title: L("menu.space")); spItem.submenu = sm
        item(sm, L("menu.new_space"), #selector(newSpace), "n", [.command, .option])
        item(sm, L("menu.next_space"), #selector(nextSpace), "\t", [.control])
        for n in 1...9 { item(sm, L("space.n", ["n": n]), #selector(goSpace(_:)), String(n), [.control], tag: n - 1) }
        for n in 1...9 { item(tm, L("menu.goto_tab", ["n": n]), #selector(goTab(_:)), String(n), [.command], tag: n - 1) }
        let editItem = NSMenuItem(title: L("menu.edit"), action: nil, keyEquivalent: ""); main.addItem(editItem); let em = NSMenu(title: L("menu.edit")); editItem.submenu = em
        item(em, L("menu.cut"), Selector(("cut:")), "x"); item(em, L("menu.copy"), Selector(("copy:")), "c")
        item(em, L("menu.paste"), Selector(("paste:")), "v"); item(em, L("menu.select_all"), Selector(("selectAll:")), "a")
        em.addItem(.separator())
        item(em, L("menu.find"), #selector(showFind), "f")
        item(em, L("menu.find_next"), #selector(findNext), "g")
        item(em, L("menu.find_prev"), #selector(findPrevious), "g", [.command, .shift])
        NSApp.mainMenu = main
    }

    // MARK: tabs
    var visible: [Tab] { tabs.filter { $0.space == curSpace.id } }
    func idx(_ id: UUID?) -> Int? { guard let id = id else { return nil }; return tabs.firstIndex { $0.id == id } }
    func orderedVisible() -> [Tab] {
        let v = visible
        let fl = folders.filter { $0.space == curSpace.id }.flatMap { f in v.filter { !$0.pinned && $0.folder == f.id } }
        return v.filter { $0.pinned } + fl + v.filter { !$0.pinned && $0.folder == nil }
    }
    func addTab(url: URL?) {
        let t = makeTab(space: curSpace.id)
        tabs.append(t); cur = tabs.count - 1
        show(cur)
        if let u = url { load(u) } else { focusBar() }
    }
    func show(_ i: Int) {
        guard tabs.indices.contains(i) else { return }
        dropPreview()
        if tabs.indices.contains(cur) { tabs[cur].findIfMade?.hide() }
        container.subviews.forEach { $0.removeFromSuperview() }
        cur = i
        if tab.space != curSpace.id, let s = spaces.first(where: { $0.id == tab.space }) { curSpace = s; tint.set(spaceTint(s), animated: true) }
        curSpace.selected = tab.id
        tab.lastUsed = Date()
        toolbar.bind(to: tab.web)
        deviceStage = nil
        tab.web.frame = container.bounds
        container.addSubview(tab.web)
        splitTab = nil
        if tab.device.on { applyDevice() } else { tab.web.customUserAgent = UAs.macSafari; arrangeSplit() }
        bar.stringValue = AddressBarDisplay.compact(url: tab.shown, title: tab.title)
        bar.toolTip = tab.shown
        syncSidebarSelection()
        window.title = tab.title; statusBar.setTitle(tab.title); refreshChrome()
        if let u = tab.pending {
            tab.pending = nil
            if let st = tab.savedState { tab.savedState = nil; tab.t0 = Date(); tab.web.interactionState = st } else { load(u) }
        }
        save()
    }
    @objc func newTab() { addTab(url: nil); bar.stringValue = "" }
    @objc func closeTab() { closeOrReset(tab) }
    func closeOrReset(_ t: Tab) {
        if t.pinned {
            guard let p = t.pinnedURL, tabURL(t) != p.absoluteString else { return }
            if t === tab { load(p) } else { t.pending = p; t.shown = p.absoluteString }
            ToastCenter.show(ToastSpec(body: L("toast.pin_reset"), id: "pin")); return
        }
        if let i = idx(t.id) { close(at: i) }
    }
    func close(at i: Int) {
        guard i >= 0 && i < tabs.count, !tabs[i].pinned else { return }
        let t = tabs[i]
        if visible.count == 1 { t.web.load(URLRequest(url: home)); return }
        let order = orderedVisible(), pos = order.firstIndex { $0 === t } ?? 0
        let was = tab
        tabs.remove(at: i)
        if t === was {
            let rest = order.filter { $0 !== t }
            if let n = idx(rest[min(pos, rest.count - 1)].id) { show(n) }
        } else { cur = tabs.firstIndex { $0 === was } ?? 0; reloadSidebar(); save() }
    }
    @objc func nextTab() { step(1) }
    @objc func prevTab() { step(-1) }
    func step(_ d: Int) {
        let o = orderedVisible(); guard !o.isEmpty else { return }
        let p = o.firstIndex { $0 === tab } ?? 0
        let t = o[(p + d + o.count) % o.count]
        // a tab inside a collapsed folder has no sidebar row until its folder opens, so open it before showing the tab
        if let f = folders.first(where: { $0.id == t.folder }), !f.expanded { f.expanded = true; save() }
        if let i = idx(t.id) { show(i) }
    }
    @objc func goTab(_ s: NSMenuItem) { let o = orderedVisible(); if o.indices.contains(s.tag), let i = idx(o[s.tag].id) { show(i) } }

    // MARK: sidebar rendering
    func rebuildRows() {
        rows = []
        let v = visible.filter { !$0.pinned }
        for f in folders where f.space == curSpace.id {
            rows.append(.folder(f))
            if f.expanded { for t in v where t.folder == f.id { rows.append(.tab(t, true)) } }
        }
        rows.append(.newTab)
        if navShown { rows.append(contentsOf: NavKind.allCases.map { .nav($0) }) }
        for t in v where t.folder == nil || !folders.contains(where: { $0.id == t.folder }) { rows.append(.tab(t, false)) }
    }
    /// Full rebuild: used when titles, favicons, folders, pins or the row list change.
    func reloadSidebar() {
        guard tabs.indices.contains(cur), curSpace != nil else { return }
        markedRows.removeAll { id in !tabs.contains { $0.id == id } }
        rebuildRows(); table.reloadData()
        let me = tabs[cur]
        if let r = rows.firstIndex(where: { if case .tab(let t, _) = $0 { return t === me }; return false }) { table.selectRowIndexes(IndexSet(integer: r), byExtendingSelection: false) }
        else { table.deselectAll(nil) }
        updateSidebarHeader(current: me)
    }
    /// Called on every tab switch. A full reloadData here rebuilt every visible row view on each switch, so when the row
    /// list is unchanged only the previously highlighted and newly highlighted rows are reloaded.
    func syncSidebarSelection() {
        guard tabs.indices.contains(cur), curSpace != nil else { return }
        let before = rows, prev = table.selectedRow
        rebuildRows()
        let sameShape = !before.isEmpty && before.count == rows.count && zip(before, rows).allSatisfy { sameRow($0, $1) }
        guard sameShape else { reloadSidebar(); return }
        let me = tabs[cur]
        let now = rows.firstIndex(where: { if case .tab(let t, _) = $0 { return t === me }; return false })
        var dirty = IndexSet()
        if prev >= 0 && prev < rows.count { dirty.insert(prev) }
        if let r = now { dirty.insert(r) }
        if !dirty.isEmpty { table.reloadData(forRowIndexes: dirty, columnIndexes: IndexSet(integer: 0)) }
        if let r = now { table.selectRowIndexes(IndexSet(integer: r), byExtendingSelection: false) }
        else { table.deselectAll(nil) }
        updateSidebarHeader(current: me)
    }
    private func sameRow(_ a: Row, _ b: Row) -> Bool {
        switch (a, b) {
        case (.folder(let x), .folder(let y)): return x === y
        case (.tab(let x, let i), .tab(let y, let j)): return x === y && i == j
        case (.newTab, .newTab): return true
        case (.nav(let x), .nav(let y)): return x == y
        default: return false
        }
    }
    private func updateSidebarHeader(current me: Tab) {
        let pins = visible.filter { $0.pinned }
        for t in pins where t.pinnedURL != nil && t.faviconHost != safeHost(t.pinnedURL?.host ?? "") { fetchFavicon(t) }   // once per tile: the cache answers it, else one request to the pinned host
        gridH.constant = SB.gridHeight(pins.count)
        sep1.isHidden = true   // the New Tab | New Agent row draws its own divider; a second hairline above it showed as a double line
        scrollTop.constant = pins.isEmpty ? -3 : 8
        grid.set(pins.map { ($0, $0 === me) }, onClick: { [weak self] t in if let i = self?.idx(t.id) { self?.show(i) } }, menu: { self.tabMenu($0) }, selectionMenu: { self.pinSelectionMenu($0) })
        spaceBtn.attributedTitle = NSAttributedString(string: curSpace.name, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor.withAlphaComponent(0.85)])
        dots.count = min(spaces.count, 8); dots.active = spaces.firstIndex { $0 === curSpace } ?? 0
    }
    func numberOfRows(in t: NSTableView) -> Int { rows.count }
    func tableView(_ t: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { PillRow() }
    func tableView(_ t: NSTableView, heightOfRow row: Int) -> CGFloat { if case .newTab = rows[row] { return SB.rowH + 9 }; return SB.rowH }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row), tabs.indices.contains(cur) else { return nil }
        var isCur = false
        if case .tab(let tb, _) = rows[row] { isCur = tb === tabs[cur] }
        return RowCell(app: self, row: rows[row], current: isCur)
    }
    func tableView(_ t: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard rows.indices.contains(row) else { return false }
        switch rows[row] {
        case .tab(let tb, _):
            if !markedRows.isEmpty { markedRows = []; rowAnchor = nil; paintRows() }
            DispatchQueue.main.async { if let i = self.idx(tb.id) { self.show(i) } }
        case .folder(let f):
            // a double click renames the folder (rowDouble); only the first click of the pair toggles it
            let clicks = NSApp.currentEvent?.clickCount ?? 1
            DispatchQueue.main.async { self.folderClick(f, clickCount: clicks) }
        case .nav(let k):
            // Search and Ask rows are text fields: a click anywhere on the row (not only on the text strip) puts the cursor in the field
            if !k.isInput { DispatchQueue.main.async { self.openNav(k) } }
        case .newTab: break   // two buttons (New Tab | New Agent) handle their own clicks; selecting the row must not open a tab
        }
        return false
    }
    /// Shift-click in the tab list: mark every tab row from the anchor (the open tab until one is set) to the clicked row.
    func rowShiftSelect(_ tb: Tab) {
        let ids: [UUID] = rows.compactMap { if case .tab(let t, _) = $0 { return t.id }; return nil }
        let a = rowAnchor.flatMap { ids.contains($0) ? $0 : nil } ?? (tabs.indices.contains(cur) && ids.contains(tabs[cur].id) ? tabs[cur].id : ids.first)
        guard let anchor = a, let i = ids.firstIndex(of: anchor), let j = ids.firstIndex(of: tb.id) else { return }
        markedRows = Array(ids[min(i, j)...max(i, j)]); rowAnchor = anchor
        window?.makeFirstResponder(table); paintRows()
    }
    func paintRows() {
        for r in rows.indices { if let c = table.view(atColumn: 0, row: r, makeIfNecessary: false) as? RowCell { c.marked = c.tabID.map { markedRows.contains($0) } ?? false } }
    }
    func rowSelectionMenu(_ ids: [UUID]) -> NSMenu {
        let m = NSMenu()
        let close = m.addItem(withTitle: L("ctx.close_n", ["n": "\(ids.count)"]), action: #selector(menuCloseSelected(_:)), keyEquivalent: ""); close.target = self; close.representedObject = ids
        return m
    }
    @objc func closeRow(_ b: TabButton) { if let i = idx(b.tabID) { close(at: i) } }

    // MARK: nav block (Sidebar.swift). Each action opens in a tab; a tab already on the same host is reused.
    /// The block is left out when the sidebar is too narrow for it.
    var navShown: Bool { sideW.constant >= SB.navMinWidth }
    func openInTab(_ u: URL) {
        if let h = u.host, let i = tabs.firstIndex(where: { URL(string: tabURL($0))?.host == h }) { show(i); load(u) }
        else { addTab(url: u) }
    }
    func openNav(_ k: NavKind) { if let u = k.page { openInTab(u) } }
    /// Return in the Search or Ask row. Search always searches (no URL guessing); Ask builds the chat question URL.
    /// The Search or Ask field for a nav kind, created once. Return in it runs navFieldSubmit.
    func navField(_ k: NavKind) -> NavField {
        if let f = navFields[k] { return f }
        let f = NavField(kind: k, placeholder: L(k.titleKey))
        f.target = self; f.action = #selector(navFieldSubmit(_:))
        f.toolTip = L(k.tipKey); f.setAccessibilityHelp(L(k.tipKey))
        navFields[k] = f
        return f
    }
    @objc func navFieldSubmit(_ f: NavField) {
        let q = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        let u = f.kind == .search ? searchURL(q) : AskComposer.askURL(q)
        if f.kind == .ask { trustedAsk = u }
        f.stringValue = ""
        if let u = u { openInTab(u) }
    }
    /// One click toggles the folder; a click that is part of a double click leaves it alone.
    func folderClick(_ f: Folder, clickCount: Int) {
        guard clickCount < 2, folders.contains(where: { $0 === f }) else { return }
        f.expanded.toggle(); reloadSidebar(); save()
    }
    @objc func rowDouble() {
        let r = table.clickedRow
        if rows.indices.contains(r), case .folder(let f) = rows[r] { renameFolder(f) }
    }

    // MARK: menus for rows and tiles
    final class Ref: NSObject { let tab: UUID; let folder: UUID?; init(_ t: UUID, _ f: UUID?) { tab = t; folder = f } }
    func tabMenu(_ t: Tab) -> NSMenu {
        let m = NSMenu()
        func add(_ title: String, _ sel: Selector, to menu: NSMenu = m, _ obj: Any? = nil) {
            let i = menu.addItem(withTitle: title, action: sel, keyEquivalent: ""); i.target = self; i.representedObject = obj ?? t.id
        }
        add(t.pinned ? L("ctx.unpin") : L("ctx.pin"), #selector(menuPin(_:)))
        if !t.pinned {
            let mv = NSMenuItem(title: L("ctx.move"), action: nil, keyEquivalent: ""); let sub = NSMenu()
            for f in folders where f.space == t.space { add(f.name, #selector(menuMove(_:)), to: sub, Ref(t.id, f.id)) }
            add(L("ctx.today"), #selector(menuMove(_:)), to: sub, Ref(t.id, nil))
            mv.submenu = sub; m.addItem(mv)
            add(L("ctx.new_folder_tab"), #selector(menuNewFolder(_:)))
        }
        m.addItem(.separator())
        if Simulator.webURL(for: tabURL(t)) != nil { add(L("ctx.sim"), #selector(menuSimulator(_:))) }
        add(L("ctx.copy_url"), #selector(menuCopy(_:)))
        add(L("ctx.duplicate"), #selector(menuDup(_:)))
        add(t.pinned ? L("ctx.reset_pin") : L("ctx.close"), #selector(menuClose(_:)))
        add(L("ctx.close_others"), #selector(menuCloseOthers(_:)))
        return m
    }
    /// Right-click on a multi-selection in the pinned grid: one menu for all selected tiles.
    func pinSelectionMenu(_ ids: [UUID]) -> NSMenu {
        let m = NSMenu()
        let close = m.addItem(withTitle: L("ctx.close_n", ["n": "\(ids.count)"]), action: #selector(menuCloseSelected(_:)), keyEquivalent: ""); close.target = self; close.representedObject = ids
        let unpin = m.addItem(withTitle: L("ctx.unpin_n", ["n": "\(ids.count)"]), action: #selector(menuUnpinSelected(_:)), keyEquivalent: ""); unpin.target = self; unpin.representedObject = ids
        return m
    }
    @objc func menuCloseSelected(_ s: NSMenuItem) { if let ids = s.representedObject as? [UUID] { closePinned(ids) } }
    @objc func menuUnpinSelected(_ s: NSMenuItem) {
        guard let ids = s.representedObject as? [UUID] else { return }
        for t in tabs where ids.contains(t.id) { t.pinned = false; t.pinnedURL = nil }
        reloadSidebar(); save()
        ToastCenter.show(ToastSpec(body: L("toast.unpinned"), id: "pin"))
    }
    /// Really closes pinned tabs (unlike closeOrReset, which only resets a pin). Never closes the last tab of the window.
    func closePinned(_ ids: [UUID]) {
        let was = tab
        var gone = tabs.filter { ids.contains($0.id) }
        if gone.count >= visible.count { gone.removeAll { $0 === was } }   // keep one tab alive
        guard !gone.isEmpty else { return }
        let order = orderedVisible(), pos = order.firstIndex { $0 === was } ?? 0
        tabs.removeAll { t in gone.contains { $0 === t } }
        if gone.contains(where: { $0 === was }) {
            let rest = order.filter { t in !gone.contains { $0 === t } }
            if !rest.isEmpty, let n = idx(rest[min(pos, rest.count - 1)].id) { show(n); save(); return }
        }
        cur = tabs.firstIndex { $0 === was } ?? 0; reloadSidebar(); save()
    }
    func tabFrom(_ s: NSMenuItem) -> Tab? { tabs.first { $0.id == (s.representedObject as? UUID) } }
    @objc func menuPin(_ s: NSMenuItem) { if let t = tabFrom(s) { pin(t) } }
    @objc func menuCopy(_ s: NSMenuItem) { if let t = tabFrom(s) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(tabURL(t), forType: .string) } }
    @objc func menuDup(_ s: NSMenuItem) {
        guard let t = tabFrom(s) else { return }
        let n = makeTab(space: t.space)
        let at = (idx(t.id) ?? (tabs.count - 1)) + 1
        tabs.insert(n, at: at)
        show(at)
        if let u = URL(string: tabURL(t)) { load(u) } else { focusBar() }
    }
    @objc func menuClose(_ s: NSMenuItem) { if let t = tabFrom(s) { closeOrReset(t) } }
    @objc func menuCloseOthers(_ s: NSMenuItem) {
        guard let keep = tabFrom(s) else { return }
        let was = tab
        tabs.removeAll { $0.space == keep.space && !$0.pinned && $0 !== keep }
        let target = tabs.contains { $0 === was } ? was : keep
        if let i = idx(target.id) { show(i) }
    }
    @objc func menuMove(_ s: NSMenuItem) {
        guard let r = s.representedObject as? Ref, let t = tabs.first(where: { $0.id == r.tab }) else { return }
        t.pinned = false; t.pinnedURL = nil; t.folder = r.folder
        if let f = folders.first(where: { $0.id == r.folder }) { f.expanded = true }
        reloadSidebar(); save()
    }
    @objc func menuNewFolder(_ s: NSMenuItem) { newFolder(with: tabFrom(s)) }
    @objc func newFolderCmd() { newFolder(with: tab) }
    @objc func spaceNewFolder(_ s: NSMenuItem) { newFolder(with: nil) }
    func newFolder(with t: Tab?) {
        let f = Folder(name: L("folder.new"), expanded: true, space: curSpace.id)
        folders.append(f)
        if let t = t, !t.pinned { t.folder = f.id }
        reloadSidebar(); save()
    }
    func renameFolder(_ f: Folder) { if let n = prompt(L("dlg.rename_folder"), f.name), !n.isEmpty { f.name = n; reloadSidebar(); save() } }
    @objc func menuRenameFolder(_ s: NSMenuItem) { if let f = folders.first(where: { $0.id == (s.representedObject as? UUID) }) { renameFolder(f) } }
    @objc func menuDeleteFolder(_ s: NSMenuItem) {
        guard let f = folders.first(where: { $0.id == (s.representedObject as? UUID) }) else { return }
        let was = tab
        let moved = tabs.filter { $0.folder == f.id }
        moved.forEach { $0.folder = nil }
        folders.removeAll { $0 === f }
        tabs = moved + tabs.filter { t in !moved.contains { $0 === t } }   // fall to the top of today
        cur = tabs.firstIndex { $0 === was } ?? 0
        reloadSidebar(); save()
    }
    func prompt(_ title: String, _ initial: String) -> String? {
        let a = NSAlert(); a.messageText = title
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24)); f.stringValue = initial
        a.accessoryView = f; a.addButton(withTitle: L("dlg.ok")); a.addButton(withTitle: L("dlg.cancel"))
        a.window.initialFirstResponder = f
        return a.runModal() == .alertFirstButtonReturn ? f.stringValue.trimmingCharacters(in: .whitespaces) : nil
    }

    // MARK: spaces
    func switchSpace(_ i: Int) {
        guard spaces.indices.contains(i), spaces[i] !== curSpace else { return }
        curSpace = spaces[i]; tint.set(spaceTint(curSpace), animated: true)
        if let t = tabs.first(where: { $0.space == curSpace.id && $0.id == curSpace.selected }) ?? tabs.first(where: { $0.space == curSpace.id }), let k = idx(t.id) { show(k) }
        else { addTab(url: home) }
    }
    @objc func goSpace(_ s: NSMenuItem) { switchSpace(s.tag) }
    @objc func nextSpace() { if let p = spaces.firstIndex(where: { $0 === curSpace }) { switchSpace((p + 1) % spaces.count) } }
    @objc func newSpace() {
        guard spaces.count < 8, let n = prompt(L("dlg.new_space"), L("space.n", ["n": spaces.count + 1])), !n.isEmpty else { return }
        spaces.append(Space(name: n, colorName: SpaceColor.palette[spaces.count % SpaceColor.palette.count].name))
        switchSpace(spaces.count - 1)
    }
    @objc func renameSpace() { if let n = prompt(L("dlg.rename_space"), curSpace.name), !n.isEmpty { curSpace.name = n; reloadSidebar(); save() } }
    /// Asks first: the space's tabs and folders are closed with it, and there is no undo.
    @objc func deleteSpace() {
        guard spaces.count > 1, let gone = curSpace else { return }
        let a = NSAlert()
        a.messageText = L("dlg.delete_space_title", ["name": gone.name])
        a.informativeText = L("dlg.delete_space_body", ["n": tabs.filter { $0.space == gone.id }.count])
        a.alertStyle = .warning
        a.addButton(withTitle: L("dlg.delete")); a.addButton(withTitle: L("dlg.cancel"))
        a.beginSheetModal(for: window) { [weak self] r in
            if r == .alertFirstButtonReturn { self?.removeSpace(gone) }
        }
    }
    func removeSpace(_ gone: Space) {
        guard spaces.count > 1, let p = spaces.firstIndex(where: { $0 === gone }) else { return }
        let wasCurrent = gone === curSpace
        tabs.removeAll { $0.space == gone.id }; folders.removeAll { $0.space == gone.id }
        spaces.remove(at: p)
        guard wasCurrent else { reloadSidebar(); save(); return }   // the sheet can outlive a space switch
        curSpace = spaces[max(0, p - 1)]
        tint.set(spaceTint(curSpace), animated: true)
        if let k = tabs.firstIndex(where: { $0.space == curSpace.id }) { show(k) } else { addTab(url: home) }
    }
    @objc func setSpaceColor(_ s: NSMenuItem) {
        guard let n = s.representedObject as? String else { return }
        curSpace.colorName = n; tint.set(spaceTint(curSpace), animated: true); save()
    }
    @objc func spaceMenu(_ b: NSButton) {
        let m = NSMenu()
        func add(_ t: String, _ a: Selector, to: NSMenu = m) -> NSMenuItem { let i = to.addItem(withTitle: t, action: a, keyEquivalent: ""); i.target = self; return i }
        _ = add(L("space.new"), #selector(newSpace)); _ = add(L("space.rename"), #selector(renameSpace))
        let ci = NSMenuItem(title: L("space.colour"), action: nil, keyEquivalent: ""); let cm = NSMenu()
        for c in SpaceColor.palette { let i = add(L("color." + c.name), #selector(setSpaceColor(_:)), to: cm); i.representedObject = c.name; i.state = c.name == curSpace.colorName ? .on : .off }
        ci.submenu = cm; m.addItem(ci)
        _ = add(L("menu.new_folder"), #selector(spaceNewFolder(_:)))
        m.addItem(.separator())
        let d = add(L("space.delete"), #selector(deleteSpace)); d.isEnabled = spaces.count > 1
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height), in: b)
    }
    var sideShown = true
    @objc func toggleSidebar() {
        sideShown.toggle()
        toolbar.toggle.isHidden = sideShown
        toolbar.downloads.isHidden = sideShown
        NSAnimationContext.runAnimationGroup { $0.duration = reduceMotion ? 0 : 0.2
            self.sideW.animator().constant = self.sideShown ? SB.width : 0
            self.toolbar.lead.animator().constant = self.sideShown ? 12 : (Localizer.shared.isRTL ? 12 : 116) }
    }

    // MARK: favicons (cached in memory and ~/Library/Application Support/browser/favicons/<host>.png)
    var faviconDir: URL { statsURL.deletingLastPathComponent().appendingPathComponent("favicons") }
    var faviconCache: [String: NSImage] = [:]
    func safeHost(_ h: String) -> String { String(h.filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }) }
    func loadCachedFavicon(_ t: Tab) {
        guard let h = URL(string: tabURL(t))?.host else { return }
        let k = safeHost(h)
        if let i = faviconCache[k] ?? NSImage(contentsOf: faviconDir.appendingPathComponent(k + ".png")) { faviconCache[k] = i; t.favicon = i; t.faviconHost = k }
    }
    func fetchFavicon(_ t: Tab) {
        guard !t.isPrivate else { return }   // no icon fetch: it would use URLSession.shared and the favicon cache on disk
        // a pinned tab shows the icon of the site it is pinned to, not of whatever page it last navigated to (a Gmail pin that
        // redirected to the sign-in page must not wear the Accounts icon); that icon is the pinned host's own /favicon.ico
        let src = t.pinned ? (t.pinnedURL ?? URL(string: t.shown)) : URL(string: t.shown)
        guard let u = src, u.scheme?.hasPrefix("http") == true, let h = u.host else { return }
        let k = safeHost(h)
        if t.faviconHost == k { return }
        t.faviconHost = k
        if let i = faviconCache[k] ?? NSImage(contentsOf: faviconDir.appendingPathComponent(k + ".png")) { faviconCache[k] = i; t.favicon = i; reloadSidebar(); return }
        if t.pinned { fetchIcon(from: URL(string: "\(u.scheme!)://\(h)/favicon.ico")!, key: k, tab: t); return }
        t.web.evaluateJavaScript("(document.querySelector('link[rel~=icon]')||{}).href||''") { [weak self, weak t] r, _ in
            guard let self = self, let t = t else { return }
            var icon = URL(string: "\(u.scheme!)://\(h)/favicon.ico")!
            if let s = r as? String, let x = URL(string: s), x.scheme?.hasPrefix("http") == true, x.host != "127.0.0.1" { icon = x }
            self.fetchIcon(from: icon, key: k, tab: t)
        }
    }
    func fetchIcon(from icon: URL, key k: String, tab t: Tab) {
        URLSession.shared.dataTask(with: icon) { data, _, _ in
            guard let data = data, let img = NSImage(data: data), img.size.width > 0 else { return }
            DispatchQueue.main.async {
                self.faviconCache[k] = img; t.favicon = img
                try? FileManager.default.createDirectory(at: self.faviconDir, withIntermediateDirectories: true)
                if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: self.faviconDir.appendingPathComponent(k + ".png"))
                }
                self.reloadSidebar()
            }
        }.resume()
    }

    // MARK: navigation
    @objc func focusBar() { bar.stringValue = tab.shown; bar.toolTip = tab.shown; window.makeFirstResponder(bar) }
    func showAddress() { guard bar.currentEditor() == nil else { return }; bar.stringValue = AddressBarDisplay.compact(url: tab.shown, title: tab.title); bar.toolTip = tab.shown }
    @objc func goBack() { tab.web.goBack() }
    @objc func goForward() { tab.web.goForward() }
    @objc func reloadPage() {
        if bunMode, !benchActive, let u = URL(string: tab.shown), readerEligible(u) { load(u) } else { tab.web.reload() }
    }
    @objc func go() { load(resolve(bar.stringValue)); window.makeFirstResponder(tab.web) }

    /// Parallel mode: WebKit loads the real URL at once (hidden under the preview) while the Bun reader paints a preview.
    /// Bench mode keeps the old single-engine loader (loadSingle) so BENCH numbers stay comparable.
    func load(_ u: URL) {
        let t = tab
        t.t0 = Date(); t.fellBack = false; t.loadID += 1; t.bunMs = nil; t.webkitMs = nil; t.shownLeg = "webkit"
        dropPreview()
        if bunMode, !benchActive, !t.device.on, readerEligible(u) {
            startPreview(for: u, tab: t)
            t.web.load(URLRequest(url: u))
            return
        }
        loadSingle(u)
    }
    /// Skip the reader for local hosts, Ask questions and one-time links (a double fetch could burn a token).
    func readerEligible(_ u: URL) -> Bool {
        guard u.scheme == "http" || u.scheme == "https", let h = u.host?.lowercased() else { return false }
        if h == "127.0.0.1" || h == "localhost" || h.hasSuffix(".local") || h.hasSuffix(".localhost") { return false }
        if isAsk(u.absoluteString) { return false }
        if let skip = UserDefaults.standard.stringArray(forKey: "readerSkipHosts"), skip.contains(where: { h == $0 || h.hasSuffix("." + $0) }) { return false }
        let q = (URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { $0.name.lowercased() }
        if q.contains(where: { ["token", "code", "key", "reset"].contains($0) }) || u.path.lowercased().contains("reset") { return false }
        return true
    }
    func loadSingle(_ u: URL) {
        if bunMode, benchActive, u.scheme?.hasPrefix("http") == true, u.host != "127.0.0.1" {
            var c = URLComponents(string: "http://127.0.0.1:7777/")!
            c.queryItems = [URLQueryItem(name: "url", value: u.absoluteString)]
            tab.web.load(URLRequest(url: c.url!))
        } else {
            var req = URLRequest(url: u)
            // chat.flisk.si sends an Ask question at once only when the request says it came from this browser's own Ask box. A link
            // on a page cannot add a header to a navigation, and a pasted address never matches trustedAsk, so only our Ask UI gets it.
            if let t = trustedAsk, t == u { req.setValue("1", forHTTPHeaderField: "X-Flisk-Browser"); trustedAsk = nil }
            tab.web.load(req)
        }
    }
    // MARK: parallel preload: Bun preview first, then WebKit takes over
    /// Polls the engine in the background (never blocks the window); any HTTP answer means it is listening.
    func pollEngine() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var req = URLRequest(url: URL(string: "http://127.0.0.1:7777/")!); req.timeoutInterval = 0.3
            let end = Date().addingTimeInterval(3)
            while Date() < end {
                let sem = DispatchSemaphore(value: 0); var ok = false
                URLSession.shared.dataTask(with: req) { _, r, _ in ok = r != nil; sem.signal() }.resume()
                sem.wait()
                if ok { DispatchQueue.main.async { self?.engineReady = true; self?.previewView?.kick() }; return }
                Thread.sleep(forTimeInterval: 0.04)
            }
        }
    }
    func startPreview(for u: URL, tab t: Tab) {
        dropPreview()
        let pv = PreviewWeb(target: u)
        let id = t.loadID
        pv.onFallback = { [weak self] in t.fellBack = true; self?.revealReal(t, markWebKit: false) }
        pv.onLoaded = { [weak self] in
            guard let s = self, t.loadID == id, s.previewTab === t else { return }
            t.bunMs = Int(Date().timeIntervalSince(t.t0) * 1000); t.shownLeg = "bun"
            if t === s.tab { s.refreshChrome() }
        }
        pv.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(pv)
        NSLayoutConstraint.activate([pv.leadingAnchor.constraint(equalTo: container.leadingAnchor), pv.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                                     pv.topAnchor.constraint(equalTo: container.topAnchor), pv.bottomAnchor.constraint(equalTo: container.bottomAnchor)])
        previewView = pv; previewTab = t
        t.web.alphaValue = 0
        if engineReady { pv.kick() }
        scheduleReveal(t, after: 2.5)
    }
    /// Without a reader answer the hidden page is shown after 2.5 s; with one, the preview stays until WebKit finishes (30 s cap).
    func scheduleReveal(_ t: Tab, after: Double) {
        previewWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let s = self, s.previewTab === t else { return }
            if t.bunMs != nil && after < 30 { s.scheduleReveal(t, after: 30) } else { s.revealReal(t, markWebKit: true) }
        }
        previewWork = w; DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: w)
    }
    func dropPreview() {
        previewWork?.cancel(); previewWork = nil
        previewView?.removeFromSuperview(); previewView = nil
        previewTab?.webIfLoaded?.alphaValue = 1; previewTab = nil
    }
    /// Crossfade preview -> real WebKit page (0.18 s), then drop the preview.
    func revealReal(_ t: Tab, markWebKit: Bool) {
        guard previewTab === t else { return }
        previewWork?.cancel(); previewWork = nil
        let pv = previewView; previewView = nil; previewTab = nil
        if t.bunMs == nil { t.shownLeg = markWebKit ? "webkit" : "skeleton" }
        if t === tab { refreshChrome() }
        if reduceMotion || pv == nil { t.web.alphaValue = 1; pv?.removeFromSuperview(); return }
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.18
            t.web.animator().alphaValue = 1; pv?.animator().alphaValue = 0
        }, completionHandler: { pv?.removeFromSuperview() })
    }
    func startEngine() {
        guard !isPrivate else { return }
        // The same resolver as the terminal pane (PATH, ~/.bun/bin, /opt/homebrew/bin, ...); without Bun, pages load straight in WebKit.
        guard let bun = TerminalPane.bunPath() else {
            bunMode = false
            engineExit = L("term.no_bun", ["cmd": TerminalPane.bunInstall])
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bun)
        p.arguments = [engineDir().appendingPathComponent("engine.ts").path]
        var env = ProcessInfo.processInfo.environment
        env["EXIT_WITH_PARENT"] = "1"           // the engine quits if the app is killed, so no stray server stays on 7777
        p.environment = env
        // Report why the engine died (for example port 7777 already taken) instead of failing silently.
        let err = Pipe(); p.standardError = err
        let tail = Box(Data())
        err.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { tail.v.append(d); if tail.v.count > 2048 { tail.v = tail.v.suffix(2048) } }
        }
        p.terminationHandler = { [weak self, weak p] q in DispatchQueue.main.async {
            guard let s = self, s.engine === p else { return }
            let last = String(data: tail.v, encoding: .utf8)?.split(separator: "\n").last.map(String.init) ?? ""
            s.engineExit = last.contains("EADDRINUSE") || last.contains("in use") ? "port 7777 in use" : "exit \(q.terminationStatus)"
            s.engine = nil; s.engineReady = false; s.refreshChrome()
        } }
        engineExit = nil
        do { try p.run(); engine = p } catch {
            err.fileHandleForReading.readabilityHandler = nil
            engineExit = error.localizedDescription; bunMode = false
        }
    }
    @objc func toggleEngine() {
        bunMode.toggle()
        if bunMode && engine == nil { startEngine(); pollEngine() }
        if !bunMode { dropPreview() }
        // No reload: the mode applies to the next navigation (a reload would lose form state).
        ToastCenter.show(ToastSpec(body: L(bunMode ? "toast.engine.auto" : "toast.engine.webkit"), id: "engine")); refreshChrome()
    }

    // MARK: WKNavigationDelegate
    func owner(_ w: WKWebView) -> Tab? { tabs.first { $0.webIfLoaded === w } }
    /// Cmd-click on a link opens it grouped; Shift+Cmd-click also brings it to the front. A plain click is unchanged.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard a.navigationType == .linkActivated, a.modifierFlags.contains(.command),
              let u = a.request.url, isOpenableWeb(u), let src = owner(w) else { decisionHandler(.allow); return }
        decisionHandler(.cancel)
        openGrouped(u, from: src, foreground: a.modifierFlags.contains(.shift))
    }

    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let h = r.response as? HTTPURLResponse {
            owner(w)?.status = h.statusCode
            // Bun reader can't render this page (needs JS, or it errored): hand the real URL to WebKit.
            if h.url?.host == "127.0.0.1", h.url?.port == 7777, h.value(forHTTPHeaderField: "x-engine-fallback") != nil,
               let c = URLComponents(url: h.url!, resolvingAgainstBaseURL: false),
               let real = c.queryItems?.first(where: { $0.name == "url" })?.value, let u = URL(string: real), let t = owner(w),
               ["http", "https"].contains(u.scheme?.lowercased() ?? "") {
                t.fellBack = true; t.status = 200
                if t === tab { ToastCenter.show(ToastSpec(body: L("toast.fallback_webkit"), id: "fallback")); refreshChrome() }
                decisionHandler(.cancel)
                DispatchQueue.main.async { t.web.load(URLRequest(url: u)) }
                return
            }
        }
        if #available(macOS 11.3, *), DownloadManager.wantsDownload(r) { decisionHandler(.download); return }
        decisionHandler(.allow)
    }
    func webView(_ w: WKWebView, didCommit n: WKNavigation!) {
        guard let t = owner(w) else { return }
        if t === tab { statusBar.setLastError(nil) }
        var u = w.url?.absoluteString ?? ""
        if let c = URLComponents(string: u), c.host == "127.0.0.1", let r = c.queryItems?.first(where: { $0.name == "url" })?.value { u = r }
        t.shown = u
        if t === tab {
            if bar.currentEditor() == nil { bar.stringValue = AddressBarDisplay.compact(url: u, title: t.title); bar.toolTip = u }
            stats.resetBlocked(); refreshChrome()
        }
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        guard let t = owner(w) else { return }
        let ms = Int(Date().timeIntervalSince(t.t0) * 1000)
        t.webkitMs = ms
        if previewTab === t { revealReal(t, markWebKit: true) }
        if benchActive { benchDone(t, ms: ms, err: nil); return }
        t.title = (w.title?.isEmpty == false ? w.title! : t.shown)
        reloadSidebar(); save(); fetchFavicon(t)
        if t === tab { statusBar.setTitle(t.title); window.title = t.title; if bar.currentEditor() == nil { bar.stringValue = AddressBarDisplay.compact(url: t.shown, title: t.title); bar.toolTip = t.shown } }
        if !t.shown.isEmpty && t.shown != "about:blank" {
            record(t, ms: ms, error: nil)
            if !tipScheduled, let root = window.contentView {
                tipScheduled = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.showFirstRunUI(in: root) }
            }
        }
    }
    func fail(_ w: WKWebView, _ e: Error) {
        if (e as NSError).code == NSURLErrorCancelled || (e as NSError).code == 102 { return }  // our own fallback cancel
        guard let t = owner(w) else { return }
        if benchActive { benchDone(t, ms: Int(Date().timeIntervalSince(t.t0) * 1000), err: e.localizedDescription); return }
        t.webkitMs = nil
        if previewTab === t, t.bunMs != nil {   // keep the reader copy rather than a blank error
            previewWork?.cancel(); previewWork = nil
            if t === tab { ToastCenter.show(ToastSpec(body: L("toast.reader_copy"), id: "fallback")) }
        }
        record(t, ms: Int(Date().timeIntervalSince(t.t0) * 1000), error: e.localizedDescription)
        if t === tab {
            let msg = L("status.error", ["msg": e.localizedDescription])
            statusBar.flash(msg); statusBar.setLastError(msg); A11y.say(msg)
            window.title = L("win.error")
        }
    }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { fail(w, e) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        let code = (e as NSError).code
        if code == NSURLErrorCancelled || code == 102 { return }
        fail(w, e)
        if bunMode && benchActive { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { w.reload() } }
    }

    // MARK: local-only stats (~/Library/Application Support/browser/stats.jsonl)
    /// The folder is created on the first access only; later calls just build the same URL.
    private static var statsDirMade = false
    var statsURL: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("browser")
        if !App.statsDirMade { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); App.statsDirMade = true }
        return d.appendingPathComponent("stats.jsonl")
    }
    func record(_ t: Tab, ms: Int, error: String?) {
        if isAsk(t.shown) { return }   // Ask questions are never stored
        let par = bunMode && !benchActive
        var row: [String: Any] = ["ts": Int(Date().timeIntervalSince1970), "engine": par ? "parallel" : (bunMode ? "bun" : "webkit"), "url": t.shown, "ms": ms, "status": t.status]
        if par {
            row["webkit_ms"] = error == nil ? ms : NSNull(); row["bun_ms"] = t.bunMs.map { $0 as Any } ?? NSNull()
            row["fallback"] = t.fellBack; row["shown"] = t.shownLeg
            if let b = t.bunMs { row["perceived_ms"] = min(b, ms) }
            if let b = t.bunMs { stats.add(engine: "bun", ms: b, error: nil) }
            stats.add(engine: "webkit", ms: ms, error: error)
        } else { stats.add(engine: bunMode ? "bun" : "webkit", ms: ms, error: error) }
        if let e = error { row["error"] = e }
        refreshChrome()
        if t.isPrivate { return }   // private loads are not written to the stats log (the browsing history file)
        guard let data = try? JSONSerialization.data(withJSONObject: row), var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        let url = statsURL   // resolved on main (creates the folder once); the append itself runs on the serial write queue
        App.sessionWriteQueue.async { [weak self] in
            if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
            else { try? line.write(to: url, atomically: true, encoding: .utf8) }
            DispatchQueue.main.async { if case .today = self?.usage { self?.usage = nil; self?.refreshChips() } }   // a failed read stays failed until the user presses Refresh
        }
    }
    @objc func showStats() {
        addTab(url: nil)
        let text = (try? String(contentsOf: statsURL, encoding: .utf8)) ?? ""
        var g: [String: (n: Int, ms: Int, err: Int)] = [:]
        var recent: [String] = []
        for l in text.split(separator: "\n") {
            guard let o = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any] else { continue }
            var e = o["engine"] as? String ?? "?", ms = o["ms"] as? Int ?? 0
            if e == "parallel" { e = "parallel (webkit)"; if let b = o["bun_ms"] as? Int { var bv = g["parallel (bun preview)"] ?? (0, 0, 0); bv.n += 1; bv.ms += b; g["parallel (bun preview)"] = bv } }
            let bad = o["error"] != nil || (o["status"] as? Int ?? 200) >= 400
            var v = g[e] ?? (0, 0, 0); v.n += 1; v.ms += ms; if bad { v.err += 1 }; g[e] = v
            recent.append("\(e) \(ms) ms \(bad ? "ERROR " : "")\(o["url"] as? String ?? "")")
        }
        var h = "<!doctype html><html lang=\"\(Localizer.shared.code)\" dir=\"\(Localizer.shared.isRTL ? "rtl" : "ltr")\"><meta charset=utf-8><body style='font:15px system-ui;margin:2rem'><h2>\(L("stats.title"))</h2><table cellpadding=6><tr><th>\(L("stats.col_engine"))<th>\(L("stats.col_loads"))<th>\(L("stats.col_avg"))<th>\(L("stats.col_errors"))"
        for (e, v) in g.sorted(by: { $0.key < $1.key }) { h += "<tr><td>\(e)<td>\(v.n)<td>\(v.ms / max(v.n, 1))<td>\(v.err)" }
        h += "</table><h3>\(L("stats.last30"))</h3><pre dir=\"ltr\">" + recent.suffix(30).reversed().joined(separator: "\n").replacingOccurrences(of: "<", with: "&lt;") + "</pre><p>\(L("stats.file")) <code dir=\"ltr\">\(statsURL.path)</code></p>"
        tab.title = L("stats.tab_title"); reloadSidebar()
        tab.web.loadHTMLString(h, baseURL: nil)
    }

    // MARK: benchmark: BENCH=1 ./browser  -> cold-cache load of the same URLs in 3 modes, writes bench.md
    static let benchURLs = ["https://example.com/", "https://news.ycombinator.com/", "https://en.wikipedia.org/wiki/WebKit",
        "https://search.flisk.si/", "https://www.bbc.com/news", "https://edition.cnn.com/", "https://www.theverge.com/"]
    static let benchModes = ["webkit", "webkit+block", "bun"]
    var benchActive = false
    var benchQueue: [(String, String)] = []
    var benchRows: [String: [Int?]] = [:]
    var benchCurrent: (String, String)?
    var benchWork: DispatchWorkItem?
    func startBench() {
        benchActive = true
        startEngine()
        for m in App.benchModes { for u in App.benchURLs { benchQueue.append((m, u)) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.benchNext() }
    }
    func benchNext() {
        guard !benchQueue.isEmpty else { return benchFinish() }
        let (m, u) = benchQueue.removeFirst(); benchCurrent = (m, u)
        bunMode = (m == "bun"); blocking = (m == "webkit+block")
        config.websiteDataStore = WKWebsiteDataStore.nonPersistent()   // cold cache every load
        applyBlocking()
        let old = tabs; addTab(url: nil)
        old.forEach { $0.webIfLoaded?.removeFromSuperview() }; tabs = [tab]; cur = 0; reloadSidebar()
        load(URL(string: u)!)
        let w = DispatchWorkItem { [weak self] in if let t = self?.tabs.first { self?.benchDone(t, ms: 20000, err: "timeout") } }
        benchWork = w; DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: w)
    }
    func benchDone(_ t: Tab, ms: Int, err: String?) {
        guard let (m, u) = benchCurrent else { return }
        benchCurrent = nil; benchWork?.cancel()
        let bad = err != nil || t.status >= 400
        benchRows[u, default: []].append(bad ? nil : ms)
        if bad { let line = "\(m) \(u) status=\(t.status) err=\(err ?? "none")\n"
            let f = statsURL.deletingLastPathComponent().appendingPathComponent("bench-errors.log")
            if let h = try? FileHandle(forWritingTo: f) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() } else { try? line.write(to: f, atomically: true, encoding: .utf8) } }
        _ = m
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.benchNext() }
    }
    func benchFinish() {
        var md = "# Benchmark: cold-cache load time (ms, lower is better)\n\nwebkit = plain WebKit, webkit+block = with tracker blocking, bun = Bun reader (HTML only, no JS/CSS). `-` = failed.\n\n| URL | webkit | webkit+block | bun |\n|---|---|---|---|\n"
        var sums = [Int](repeating: 0, count: 3), counts = [Int](repeating: 0, count: 3)
        for u in App.benchURLs {
            // rows were appended in mode order for each url: queue is mode-major, so per-url array index == mode index
            let r = benchRows[u] ?? []
            md += "| \(u) | " + (0..<3).map { i in
                if i < r.count, let v = r[i] { sums[i] += v; counts[i] += 1; return String(v) } else { return "-" } }.joined(separator: " | ") + " |\n"
        }
        md += "| **average** | " + (0..<3).map { counts[$0] > 0 ? String(sums[$0] / counts[$0]) : "-" }.joined(separator: " | ") + " |\n"
        try? md.write(to: statsURL.deletingLastPathComponent().appendingPathComponent("bench.md"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ n: Notification) { saveNow(wait: true); keepAwake.stop(notify: false); engine?.terminate(); term.terminate() }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
}



