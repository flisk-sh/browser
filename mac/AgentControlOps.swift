import Cocoa
import WebKit

// Agent Control, part 2 (see AgentControl.swift): tabs that belong to agents, a screenshot op, and ops that drive the app's own
// controls (app_state, list_controls, press_control, menu). Everything here runs on the main thread, main window only.

/// A tab opened by open_tab. It is not in app.tabs (so not in the sidebar or the saved session) and never takes focus.
final class AgentTab {
    let id: String, tab: Tab, isolated: Bool
    var lastUsed = Date()
    init(id: String, tab: Tab, isolated: Bool) { self.id = id; self.tab = tab; self.isolated = isolated }
}

/// One borderless, non-activating panel far off screen that holds the agents' web views, so pages lay out at a real size and
/// run timers like a visible page, without a window the user sees and without taking key or main status.
final class AgentHost {
    static let shared = AgentHost()
    lazy var panel: NSPanel = {
        let p = NSPanel(contentRect: NSRect(x: -32000, y: -32000, width: 1280, height: 800), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.ignoresMouseEvents = true; p.canHide = false
        p.collectionBehavior = [.stationary, .ignoresCycle, .transient]
        p.orderFrontRegardless()
        return p
    }()
    func add(_ w: WKWebView) { w.frame = NSRect(x: 0, y: 0, width: 1280, height: 800); panel.contentView?.addSubview(w) }
}

extension AgentControl {
    func startReaper() {
        guard reaper == nil else { return }
        reaper = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            guard let s = self else { return }
            let cut = Date().addingTimeInterval(-AgentControl.idleSeconds)
            for (id, a) in s.agentTabs where a.lastUsed < cut { s.closeAgentTab(id) }
        }
    }
    func closeAgentTab(_ id: String) {
        guard let a = agentTabs.removeValue(forKey: id) else { return }
        let w = a.tab.web; w.stopLoading(); w.removeFromSuperview()
    }
    func closeAllAgentTabs() {
        reaper?.invalidate(); reaper = nil
        for id in Array(agentTabs.keys) { closeAgentTab(id) }
    }

    /// Returns true when the op was handled here.
    static func performAppOp(_ op: String, _ o: [String: Any], _ app: App, _ done: @escaping ([String: Any]) -> Void) -> Bool {
        switch op {
        case "open_tab": openTab(o, app, done); return true
        case "close_tab":
            guard let (id, _) = resolveAgent(o["tab"] as? String) else { done(fail("not a tab opened with open_tab")); return true }
            shared.closeAgentTab(id); done(["ok": true, "closed": id, "open": shared.agentTabs.count]); return true
        case "screenshot": screenshot(o, app, done); return true
        case "app_state": done(["ok": true, "state": appState(app)]); return true
        case "list_controls": listControls(app, done); return true
        case "press_control": pressControl(o, app, done); return true
        case "menu": menuItem(o, app, done); return true
        case "context_menu": contextMenu(o, app, done); return true
        case "click_nav": clickNav(o, app, done); return true
        case "type_keys": typeKeys(o, app, done); return true
        case "click_row": clickRow(o, app, done); return true
        case "click_pin": clickPin(o, app, done); return true
        case "select_pins": selectPins(o, app, done); return true
        default: return false
        }
    }

    static func openTab(_ o: [String: Any], _ app: App, _ done: @escaping ([String: Any]) -> Void) {
        guard shared.agentTabs.count < maxTabs else { return done(fail("tab cap reached (\(maxTabs)); close_tab some, or raise BROWSER_AGENT_MAX_TABS")) }
        let isolated = o["isolated"] as? Bool ?? true
        let html = o["html"] as? String
        if html != nil && !isolated { return done(fail("html needs an isolated tab")) }
        var target: URL?
        if let s = o["url"] as? String, !s.isEmpty {
            guard let u = URL(string: s), ["http", "https"].contains(u.scheme?.lowercased() ?? ""), u.host != nil else { return done(fail("url must be an absolute http(s) URL")) }
            target = u
        }
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = isolated ? WKWebsiteDataStore.nonPersistent() : app.config.websiteDataStore
        install(in: cfg.userContentController)
        let t = Tab(config: cfg)
        let w = t.web
        AgentHost.shared.add(w)
        let id = String(t.id.uuidString.lowercased().prefix(8))
        shared.agentTabs[id] = AgentTab(id: id, tab: t, isolated: isolated)
        if let h = html { w.loadHTMLString(h, baseURL: URL(string: "https://agent-fixture.invalid/")) }
        else if let u = target { w.load(URLRequest(url: u)) }
        else { return done(["ok": true, "tab": id, "url": "", "title": "", "loading": false, "isolated": isolated]) }
        let timeout = min(max((o["timeout_ms"] as? Double) ?? 15000, 100), 60000) / 1000
        waitLoaded(t, app, timeout: timeout, grace: 0.3) { r in var r = r; r["isolated"] = isolated; done(r) }
    }

    static func screenshot(_ o: [String: Any], _ app: App, _ done: @escaping ([String: Any]) -> Void) {
        let (tabOpt, err) = resolveTab(app, o["tab"] as? String)
        guard let t = tabOpt, let w = t.webIfLoaded else { return done(fail(err ?? "tab is not loaded")) }
        let c = WKSnapshotConfiguration()
        var width = Double(w.bounds.width)
        if let r = o["region"] as? [Double], r.count == 4 { c.rect = CGRect(x: r[0], y: r[1], width: r[2], height: r[3]); width = r[2] }
        let scale = min(max((o["scale"] as? Double) ?? 0.5, 0.1), 1)
        c.snapshotWidth = NSNumber(value: width * scale)
        w.takeSnapshot(with: c) { img, e in
            guard let img = img, let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                return done(fail(e?.localizedDescription ?? "snapshot failed"))
            }
            if png.count > 1_500_000 { return done(fail("screenshot is \(png.count / 1000) KB; pass a region or a smaller scale")) }
            done(["ok": true, "png": png.base64EncodedString(), "width": Int(img.size.width), "height": Int(img.size.height)])
        }
    }

    static func listControls(_ app: App, _ done: @escaping ([String: Any]) -> Void) {
        var seen = Set<String>(), rows: [[String: Any]] = []
        for v in SelfTest.allViews(app) {
            guard let l = v.accessibilityLabel(), !l.isEmpty, !seen.contains(l) else { continue }
            guard v is NSControl || v is Pressable || v.accessibilityRole() == .button else { continue }
            seen.insert(l)
            var row: [String: Any] = ["label": l, "role": v.accessibilityRole()?.rawValue ?? ""]
            row["enabled"] = (v as? NSControl)?.isEnabled ?? true
            rows.append(row)
        }
        done(["ok": true, "total": rows.count, "controls": Array(rows.prefix(150)), "truncated": rows.count > 150])
    }

    static func pressControl(_ o: [String: Any], _ app: App, _ done: @escaping ([String: Any]) -> Void) {
        guard let label = o["label"] as? String, !label.isEmpty else { return done(fail("label is required")) }
        let low = label.lowercased()
        // several views can share a label (the sidebar and the toolbar both have "Toggle sidebar"): press the one the user can see
        let all = SelfTest.allViews(app)
        func shown(_ v: NSView) -> Bool { !v.isHiddenOrHasHiddenAncestor && v.bounds.width > 0 && v.bounds.height > 0 }
        let found = all.first { $0.accessibilityLabel() == label && shown($0) }
            ?? SelfTest.control(app, label: label)
            ?? all.first { ($0.accessibilityLabel() ?? "").lowercased().contains(low) && ($0 is NSControl || $0 is Pressable) && shown($0) }
            ?? all.first { ($0.accessibilityLabel() ?? "").lowercased().contains(low) && ($0 is NSControl || $0 is Pressable) }
        guard let view = found else { return done(fail("no visible control labelled \"\(label)\"; see list_controls")) }
        let before = appState(app)
        var ok = false
        // a plain NSButton answers accessibilityPerformPress with true without sending its action, so click it for real first
        if let b = view as? NSButton, b.isEnabled, b.action != nil { b.performClick(nil); ok = true }
        if !ok { ok = view.accessibilityPerformPress() }
        if !ok, let c = view as? NSControl, c.isEnabled { c.performClick(nil); ok = true }
        guard ok else { return done(fail("the control did not accept the press")) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            done(["ok": true, "pressed": view.accessibilityLabel() ?? label, "view": String(describing: type(of: view)), "effect": stateDiff(before, appState(app))])
        }
    }

    /// Pinned-grid multi-select, same code path as the mouse: cmd-click `from`, then shift-click `to` for the range (or cmd-click `toggle` indexes);
    /// `delete` closes the selection like the Delete key, `clear` drops it. Indexes are 0-based positions in the pinned grid.
    static func selectPins(_ o: [String: Any], _ app: App, _ done: @escaping ([String: Any]) -> Void) {
        if let n = o["pin"] { guard let k = n as? Int, (0...200).contains(k) else { return done(fail("pin must be an integer 0-200")) }; for t in app.visible.filter({ !$0.pinned }).prefix(k) { app.pin(t) } }   // test setup: pin the first n open tabs
        let pins = app.visible.filter { $0.pinned }
        func id(_ k: String) -> UUID? { (o[k] as? Int).flatMap { pins.indices.contains($0) ? pins[$0].id : nil } }
        if o["clear"] as? Bool == true { app.grid.clearSelection(); app.markedRows = []; app.rowAnchor = nil; app.paintRows() }
        if let f = o["from"] {
            guard let a = id("from") else { return done(fail("from \(f) is not a pinned tile; there are \(pins.count)")) }
            app.grid.clearSelection(); app.grid.select(a, .command)
            if o["to"] != nil { guard let b = id("to") else { return done(fail("to is not a pinned tile; there are \(pins.count)")) }; app.grid.select(b, .shift) }
        }
        if let t = o["toggle"], !(t is [Int]) { return done(fail("toggle must be an array of integers")) }
        for i in (o["toggle"] as? [Int]) ?? [] where pins.indices.contains(i) { app.grid.select(pins[i].id, .command) }
        let marked = pins.indices.filter { app.grid.marked.contains(pins[$0].id) }
        if o["delete"] as? Bool == true {
            let ids = app.grid.marked; app.grid.clearSelection(); app.closePinned(ids)
            return DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { done(["ok": true, "closed": marked, "pins_left": app.visible.filter { $0.pinned }.count]) }
        }
        done(["ok": true, "pins": pins.count, "marked": marked, "hosts": pins.map { "\(URL(string: $0.pinnedURL?.absoluteString ?? $0.shown)?.host ?? "?") icon:\($0.faviconHost) loaded:\($0.webIfLoaded != nil)" }])
    }

    /// A real mouse click (down and up NSEvents through the window) on pinned tile `index`, with `shift` / `cmd` held, or a Delete key press
    /// with `key: "delete"`. This exercises hit-testing, modifier flags and first responder, which select_pins skips.
    static func clickPin(_ o: [String: Any], _ app: App, _ done: @escaping ([String: Any]) -> Void) {
        guard let w = app.window else { return done(fail("no window")) }
        let pins = app.visible.filter { $0.pinned }
        var flags: NSEvent.ModifierFlags = []
        if o["shift"] as? Bool == true { flags.insert(.shift) }
        if o["cmd"] as? Bool == true { flags.insert(.command) }
        func report() { done(["ok": true, "pins": app.visible.filter { $0.pinned }.count, "marked": pins.indices.filter { app.grid.marked.contains(pins[$0].id) },
                              "first_responder": String(describing: type(of: w.firstResponder as Any)), "current": app.cur]) }
        if o["key"] as? String == "delete" {
            guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51) else { return done(fail("no key event")) }
            w.sendEvent(e); return DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { report() }
        }
        guard o["index"] is Int else { return done(fail("index must be an integer")) }
        guard let i = o["index"] as? Int, let tile = app.grid.subviews.compactMap({ $0 as? PinTile }).first(where: { $0.tabID == (pins.indices.contains(i) ? pins[i].id : nil) }) else { return done(fail("index is not a pinned tile")) }
        let p = tile.convert(NSPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
        func ev(_ t: NSEvent.EventType) -> NSEvent? { NSEvent.mouseEvent(with: t, location: p, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) }
        guard let d = ev(.leftMouseDown), let u = ev(.leftMouseUp) else { return done(fail("no mouse event")) }
        w.sendEvent(d); w.sendEvent(u)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { report() }
    }

    /// Real mouse click on tab row `index` (0-based among the tab rows of the list, not the pinned grid), with `shift` held, or `key: "delete"`.
    static func clickRow(_ o: [String: Any], _ app: App, _ done: @escaping ([String: Any]) -> Void) {
        guard let w = app.window else { return done(fail("no window")) }
        let tabRows: [(Int, UUID)] = app.rows.enumerated().compactMap { if case .tab(let t, _) = $0.element { return ($0.offset, t.id) }; return nil }
        func report() { done(["ok": true, "rows": tabRows.count, "marked": tabRows.indices.filter { app.markedRows.contains(tabRows[$0].1) }, "tabs": app.tabs.count]) }
        if o["key"] as? String == "delete" {
            guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51) else { return done(fail("no key event")) }
            w.sendEvent(e); return DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { report() }
        }
        guard o["index"] is Int else { return done(fail("index must be an integer")) }
        guard let i = o["index"] as? Int, tabRows.indices.contains(i) else { return done(fail("index is not a tab row; there are \(tabRows.count)")) }
        let r = tabRows[i].0
        app.table.scrollRowToVisible(r)
        let rect = app.table.rect(ofRow: r)
        let p = app.table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        let flags: NSEvent.ModifierFlags = o["shift"] as? Bool == true ? [.shift] : []
        func ev(_ t: NSEvent.EventType) -> NSEvent? { NSEvent.mouseEvent(with: t, location: p, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) }
        guard let d = ev(.leftMouseDown), let u = ev(.leftMouseUp) else { return done(fail("no mouse event")) }
        NSApp.postEvent(d, atStart: false); NSApp.postEvent(u, atStart: false)   // queued, not sent: NSTableView.mouseDown tracks the mouse and waits for the up event in the queue
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { report() }
    }

    /// Right-click on pinned tile (`kind:"pin"`) or tab row (`kind:"row"`) `index`: asks the view under the pointer for its context menu, like AppKit does,
    /// and returns the item titles. `press` runs the item with that title.
    static func contextMenu(_ o: [String: Any], _ app: App, _ done: @escaping ([String: Any]) -> Void) {
        guard let w = app.window else { return done(fail("no window")) }
        guard let i = o["index"] as? Int else { return done(fail("index must be an integer")) }
        let kind = o["kind"] as? String ?? "pin"
        guard kind == "pin" || kind == "row" else { return done(fail("kind must be pin or row")) }
        var view: NSView?, p = NSPoint.zero
        if kind == "row" {
            let rs: [Int] = app.rows.enumerated().compactMap { if case .tab = $0.element { return $0.offset }; return nil }
            guard rs.indices.contains(i) else { return done(fail("index is not a tab row; there are \(rs.count)")) }
            let r = app.table.rect(ofRow: rs[i]); app.table.scrollRowToVisible(rs[i])
            p = app.table.convert(NSPoint(x: r.midX, y: r.midY), to: nil)
        } else {
            let pins = app.visible.filter { $0.pinned }
            guard pins.indices.contains(i), let t = app.grid.subviews.compactMap({ $0 as? PinTile }).first(where: { $0.tabID == pins[i].id }) else { return done(fail("index is not a pinned tile")) }
            p = t.convert(NSPoint(x: t.bounds.midX, y: t.bounds.midY), to: nil)
        }
        view = w.contentView?.hitTest(w.contentView!.convert(p, from: nil))
        guard let ev = NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return done(fail("no event")) }
        var v = view, menu: NSMenu?
        while let x = v, menu == nil { menu = x.menu(for: ev); v = x.superview }   // AppKit walks up the view chain for a menu
        guard let m = menu else { return done(["ok": true, "menu": [String](), "hit": view.map { String(describing: type(of: $0)) } ?? "nil"]) }
        let titles = m.items.filter { !$0.isSeparatorItem }.map { $0.title }
        if let press = o["press"] as? String, let it = m.items.first(where: { $0.title == press }), let a = it.action { _ = NSApp.sendAction(a, to: it.target, from: it) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { done(["ok": true, "menu": titles, "hit": view.map { String(describing: type(of: $0)) } ?? "nil", "tabs": app.tabs.count]) }
    }

    /// Real mouse click (queued NSEvents, in-app only) on the Search / Ask / Artifacts row of the sidebar. `kind`: search | ask | artifacts.
    static func clickNav(_ o: [String: Any], _ app: App, _ done: @escaping ([String: Any]) -> Void) {
        guard let w = app.window else { return done(fail("no window")) }
        guard let kind = NavKind.allCases.first(where: { "\($0)" == (o["kind"] as? String ?? "") }) else { return done(fail("kind must be search, ask or artifacts")) }
        guard let r = app.rows.firstIndex(where: { if case .nav(let k) = $0 { return k == kind }; return false }) else { return done(fail("that row is not shown (sidebar too narrow or hidden)")) }
        app.table.scrollRowToVisible(r)
        let rect = app.table.rect(ofRow: r)
        let p = app.table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        func ev(_ t: NSEvent.EventType) -> NSEvent? { NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) }
        guard let d = ev(.leftMouseDown), let u = ev(.leftMouseUp) else { return done(fail("no mouse event")) }
        let before = appState(app)
        NSApp.postEvent(d, atStart: false); NSApp.postEvent(u, atStart: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            var s = appState(app); s["first_responder"] = w.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
            if let t = w.firstResponder as? NSTextView { s["field_text"] = t.string; s["editing"] = (t.delegate as? NavField)?.kind.titleKey ?? "other field" }
            if kind.isInput { let f = app.navField(kind); s["nav_field"] = "editable:\(f.isEditable) selectable:\(f.isSelectable) enabled:\(f.isEnabled) inWindow:\(f.window != nil) frame:\(f.frame) hidden:\(f.isHiddenOrHasHiddenAncestor) acceptsFR:\(f.acceptsFirstResponder) isFR:\(w.firstResponder === f || (w.firstResponder as? NSTextView)?.delegate === f)" }
            done(["ok": true, "effect": stateDiff(before, appState(app)), "state": s])
        }
    }

    /// Types `text` into whatever has keyboard focus in the main window (key events, like a user), then Return when `return` is true.
    static func typeKeys(_ o: [String: Any], _ app: App, _ done: @escaping ([String: Any]) -> Void) {
        guard let w = app.window, let text = o["text"] as? String, text.count <= 500 else { return done(fail("text (max 500 chars) is required")) }
        let before = appState(app)
        func key(_ c: String, _ code: UInt16) { if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code) { w.sendEvent(e) } }
        for ch in text { key(String(ch), 0) }
        let typed = (w.firstResponder as? NSTextView)?.string ?? ""
        if o["return"] as? Bool == true { key("\r", 36) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            let after = (w.firstResponder as? NSTextView)?.string ?? ""
            done(["ok": true, "field_before_return": typed, "field_after": after, "first_responder": w.firstResponder.map { String(describing: type(of: $0)) } ?? "nil", "effect": stateDiff(before, appState(app))])
        }
    }

    /// Pinned-grid multi-select, same code path as the mouse: cmd-click `from`, then shift-click `to` for the range (or cmd-click `toggle` indexes);
    /// `delete` closes the selection like the Delete key, `clear` drops it. Indexes are 0-based positions in the pinned grid.
    static func menuItem(_ o: [String: Any], _ app: App, _ done: @escaping ([String: Any]) -> Void) {
        guard let path = o["path"] as? String, !path.isEmpty else { return done(fail("path is required, e.g. Tools>Agent Control")) }
        var menu = NSApp.mainMenu
        var item: NSMenuItem?
        let parts = path.split(whereSeparator: { ">/".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        for part in parts {
            item = menu?.items.first { $0.title.lowercased() == part }
            menu = item?.submenu
            if item == nil { break }
        }
        guard let it = item, let action = it.action else { return done(fail("no menu item \"\(path)\"")) }
        // A menu itself ("Tools") carries AppKit's own submenuAction:, which nothing implements for us: sending it ended the app.
        if it.hasSubmenu { return done(fail("\"\(path)\" is a menu; name one of its items: " + (it.submenu?.items.map(\.title).filter { !$0.isEmpty }.joined(separator: ", ") ?? ""))) }
        if action == #selector(NSApplication.terminate(_:)) { return done(fail("quitting is not available through Agent Control")) }
        let before = appState(app)
        guard NSApp.target(forAction: action, to: it.target, from: it) != nil else { return done(fail("\"\(path)\" cannot run now")) }
        _ = NSApp.sendAction(action, to: it.target, from: it)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { done(["ok": true, "performed": it.title, "effect": stateDiff(before, appState(app))]) }
    }

    static func resolveAgent(_ id: String?) -> (String, AgentTab)? {
        guard let q = id?.lowercased(), !q.isEmpty else { return nil }
        let m = shared.agentTabs.filter { $0.key.hasPrefix(q) || $0.value.tab.id.uuidString.lowercased().hasPrefix(q) }
        guard m.count == 1, let f = m.first else { return nil }
        return (f.key, f.value)
    }

    /// Flat, small snapshot of what the user can see of the app; press_control and menu report what changed in it.
    static func appState(_ app: App) -> [String: Any] {
        var pops: [String] = []
        if app.toolsPop.isShown { pops.append("tools") }
        if app.portsPop.isShown { pops.append("ports") }
        if app.connectionsPop.isShown { pops.append("connections") }
        if app.resourcesPop.isShown { pops.append("resources") }
        if app.updatesPop.isShown { pops.append("updates") }
        if app.remotePop.isShown { pops.append("remote") }
        if app.usagePop.isShown { pops.append("usage") }
        if app.plus.isShown { pops.append("quick-panel") }
        let cur: Tab? = app.tabs.indices.contains(app.cur) ? app.tabs[app.cur] : nil
        var s: [String: Any] = [:]
        s["tabs"] = app.tabs.count; s["agent_tabs"] = shared.agentTabs.count
        s["current_url"] = cur.map { app.tabURL($0) } ?? ""; s["current_title"] = cur?.title ?? ""
        s["spaces"] = app.spaces.map { $0.name }.joined(separator: ","); s["space"] = app.curSpace?.name ?? ""
        s["layout"] = app.curLayout.key; s["sidebar"] = app.sideShown; s["terminal"] = app.visibleTerminal; s["chat"] = app.visibleChat
        s["popovers"] = pops.joined(separator: ","); s["sheet"] = app.window?.attachedSheet != nil
        s["palette"] = app.palette.isOpen; s["tip"] = TipModal.current != nil; s["layout_chooser"] = LayoutChooser.current != nil
        s["language_picker"] = LanguagePicker.current != nil; s["window_title"] = app.window?.title ?? ""
        s["agent_control"] = shared.isOn
        s["agent_chooser"] = AgentChooser.current != nil
        // what has keyboard focus, so a test can check "the cursor is in the address bar" or "in the Search row"
        if let r = app.window?.firstResponder {
            if let t = r as? NSTextView, let d = t.delegate as? NSView { s["focus"] = d === app.bar ? "address-bar" : (d as? NavField).map { "nav-\($0.kind)" } ?? "text:\(type(of: d))" }
            else { s["focus"] = String(describing: type(of: r)) }
        }
        return s
    }

    static func stateDiff(_ a: [String: Any], _ b: [String: Any]) -> [String] {
        var out: [String] = []
        for k in b.keys.sorted() {
            let x = "\(a[k] ?? "")", y = "\(b[k] ?? "")"
            if x != y { out.append("\(k): \(x.prefix(80)) -> \(y.prefix(80))") }
        }
        return out.isEmpty ? ["no visible change"] : out
    }
}
