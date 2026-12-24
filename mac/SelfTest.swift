import Cocoa

// In-app self-test. Runs only when the environment has BROWSER_SELFTEST=1 (see armIfRequested, called from main.swift).
//
// Each check drives a control the way the user does (accessibilityPerformPress on the view found by its accessibility
// label, performClick on a button found by its action, a table row selection, a menu item's action, or the field's own
// action for Return), waits briefly, then asserts an observable effect: tab count and URL, popover open, the chooser sheet,
// the current layout and its stored default. Each check writes one line to
//   ~/Library/Application Support/browser/selftest.log
// as "PASS <id> <detail>" or "FAIL <id> <detail>", and a final "END <n> checks, <f> failed" line. Then the app quits.
//
// Add a check: append one `register("area-verb-object") { app, done in ... }` call to `seedChecks()` below.
// The body calls `done(.pass("what was seen"))` or `done(.fail("what was wrong"))`, possibly after a wait via `expect`.
// Look controls up by the same L("key") the UI uses, so the check matches in every language.
enum SelfTest {
    /// skip: the check could not look at its control without opening a blocking dialog or menu. It is reported, not failed.
    enum Outcome { case pass(String), fail(String), skip(String) }
    typealias Done = (Outcome) -> Void
    typealias Body = (App, @escaping Done) -> Void

    private static var checks: [(id: String, body: Body)] = []
    /// Registers a check. Ids are lowercase words joined with dashes, unique across the list.
    static func register(_ id: String, _ body: @escaping Body) { checks.append((id, body)) }

    static let logURL: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("browser")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("selftest.log")
    }()

    // MARK: entry

    /// Called once from main.swift. Does nothing unless BROWSER_SELFTEST=1.
    static func armIfRequested(_ app: App) {
        guard ProcessInfo.processInfo.environment["BROWSER_SELFTEST"] == "1" else { return }
        waitUntilReady(app, tries: 0)
    }

    private static func waitUntilReady(_ app: App, tries: Int) {
        let ready = app.window != nil && !app.tabs.isEmpty
        if ready || tries >= 240 {   // 240 * 0.25s = 60s to reach a window and a first tab
            guard ready else {
                truncateLog(); record("app-ready", .fail("window or first tab not up after 60s"))
                writeLine("END 0 checks, 1 failed"); finishRun()
                return
            }
            // let the first layout and the sidebar settle before the first click
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { run(app) }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { waitUntilReady(app, tries: tries + 1) }
    }

    // MARK: runner

    private static func run(_ app: App) {
        truncateLog()
        seedChecks(app)
        // BROWSER_SELFTEST_ONLY=prefix runs just the checks whose id starts with it, for one area after a change to it.
        if let only = ProcessInfo.processInfo.environment["BROWSER_SELFTEST_ONLY"], !only.isEmpty {
            checks = checks.filter { $0.id.hasPrefix(only) }
        }
        dismissOverlays()
        // The checks need the sidebar (New Tab, New Agent, Search, Artifacts) and the quick panel button, which some
        // layouts hide. Start from layout A and put the user's layout back at the end.
        let startLayout = app.curLayout
        let startTabs = Set(app.tabs.map { ObjectIdentifier($0) })
        if !app.curLayout.spec.sidebar { app.switchLayout(.A) }
        if !app.sideShown { app.toggleSidebar() }
        var index = 0
        var failures = 0

        func next() {
            guard index < checks.count else {
                // undo what the checks changed: tabs they opened (a layout can open one too), and the user's layout
                for t in app.tabs.reversed() where !startTabs.contains(ObjectIdentifier(t)) && !t.pinned {
                    if let i = app.tabs.firstIndex(where: { $0 === t }) { app.close(at: i) }
                }
                if app.curLayout != startLayout { app.switchLayout(startLayout) }
                writeLine("END \(checks.count) checks, \(failures) failed")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { finishRun() }
                return
            }
            let c = checks[index]; index += 1
            var finished = false
            var timer: DispatchWorkItem?
            func finish(_ o: Outcome) {
                guard !finished else { return }
                finished = true; timer?.cancel()
                if case .fail = o { failures += 1 }
                record(c.id, o)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { next() }
            }
            timer = DispatchWorkItem { finish(.fail("no result within 8s")) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: timer!)
            c.body(app) { finish($0) }
        }
        // let the layout switch and sidebar settle before the first click
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { next() }
    }

    private static func finishRun() { NSApp.terminate(nil) }

    private static func dismissOverlays() {
        TipModal.current?.dismiss(animated: false)
        LayoutChooser.current?.dismiss()
        LanguagePicker.current?.dismiss(animated: false)
    }

    // MARK: log

    private static func truncateLog() { try? "".write(to: logURL, atomically: true, encoding: .utf8) }

    private static func record(_ id: String, _ o: Outcome) {
        switch o {
        case .pass(let d): writeLine("PASS \(id) \(d)")
        case .fail(let d): writeLine("FAIL \(id) \(d)")
        case .skip(let d): writeLine("SKIP \(id) \(d)")
        }
    }

    /// Appends one line to the log (creating it if needed) and echoes it to stderr.
    private static func writeLine(_ line: String) {
        FileHandle.standardError.write((line + "\n").data(using: .utf8)!)
        guard let h = try? FileHandle(forWritingTo: logURL) else {
            try? (line + "\n").write(to: logURL, atomically: true, encoding: .utf8); return
        }
        _ = h.seekToEndOfFile(); h.write((line + "\n").data(using: .utf8)!); h.closeFile()
    }

    // MARK: helpers for checks

    /// Waits up to `within` seconds (polling every 0.1s) for `cond`, then reports pass or fail.
    static func expect(within: TimeInterval = 2, _ cond: @escaping () -> Bool, pass: String, fail: String, _ done: @escaping Done) {
        let deadline = Date().addingTimeInterval(within)
        func tick() {
            if cond() { done(.pass(pass)) }
            else if Date() >= deadline { done(.fail(fail)) }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: tick) }
        }
        tick()
    }

    /// The view that receives a click at `p` (in `v`'s coordinates): the front-most visible subview under it, depth first.
    /// Passthrough surfaces take no clicks, as in the app.
    static func topmostView(at p: NSPoint, in v: NSView) -> NSView? {
        for sub in v.subviews.reversed() where !sub.isHidden {
            if let s = sub as? Surface, s.passthrough { continue }
            let q = sub.convert(p, from: v)
            guard sub.bounds.contains(q) else { continue }
            return topmostView(at: q, in: sub) ?? sub
        }
        return nil
    }

    /// Every view in the main window, depth first.
    static func allViews(_ app: App) -> [NSView] {
        func walk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(walk) }
        guard let root = app.window?.contentView else { return [] }
        return walk(root).filter { !$0.isHiddenOrHasHiddenAncestor }
    }

    /// The visible view whose accessibility label is `label` (the same L() string the UI sets).
    static func control(_ app: App, label: String) -> NSView? {
        app.table.scrollRowToVisible(0); app.table.layoutSubtreeIfNeeded()
        return allViews(app).first { $0.accessibilityLabel() == label }
    }

    static func navField(_ app: App, _ kind: NavKind) -> NavField? {
        // the nav rows sit at the top of the table; a long run of earlier checks leaves it scrolled down, where rows are not built
        app.table.scrollRowToVisible(0); app.table.layoutSubtreeIfNeeded()
        return allViews(app).compactMap { $0 as? NavField }.first { $0.kind == kind }
    }

    /// The tab's address: where it is going, or where it is.
    static func address(_ app: App, _ t: Tab) -> String {
        let s = app.tabURL(t)
        return s.isEmpty ? (t.web.url?.absoluteString ?? "") : s
    }

    /// A main-menu item by its action and tag (the menu is the control; performing it is what a keystroke does).
    static func menuItem(action: Selector, tag: Int) -> NSMenuItem? {
        func walk(_ m: NSMenu?) -> NSMenuItem? {
            for i in m?.items ?? [] {
                if i.action == action && i.tag == tag { return i }
                if let f = walk(i.submenu) { return f }
            }
            return nil
        }
        return walk(NSApp.mainMenu)
    }

    // MARK: checks

    static func seedChecks(_ app: App) {
        checks = []

        register("new-tab-opens-tab") { app, done in
            guard let v = control(app, label: L("row.new_tab")) else { return done(.fail("New Tab control not on screen")) }
            let before = app.tabs.count
            _ = v.accessibilityPerformPress()
            expect(within: 2, { app.tabs.count == before + 1 && app.cur == app.tabs.count - 1 },
                   pass: "tabs \(before) -> \(app.tabs.count), new tab selected",
                   fail: "tabs \(before) -> \(app.tabs.count), no new selected tab", done)
        }

        register("tab-menu-duplicate-opens-next-to-source") { app, done in
            guard app.tabs.indices.contains(app.cur) else { return done(.fail("no current tab to duplicate")) }
            let src = app.tab
            let before = app.tabs.count
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.representedObject = src.id
            app.menuDup(item)
            expect(within: 2, {
                guard let i = app.idx(src.id), app.tabs.count == before + 1, app.tabs.indices.contains(i + 1) else { return false }
                let dup = app.tabs[i + 1]
                return dup !== src && dup.space == src.space && app.cur == i + 1
            }, pass: "duplicate inserted after source, same space, selected",
               fail: "tabs \(before) -> \(app.tabs.count), duplicate not placed after source", done)
        }

        register("new-agent-opens-chooser") { app, done in
            guard let v = control(app, label: L("row.new_agent")) else { return done(.fail("New Agent control not on screen")) }
            // With a saved harness, New Agent would start a coding agent in the terminal. Clear the saved choice for
            // this check so the chooser is the path under test, then put it back.
            let d = UserDefaults.standard, key = AgentPrefs.harnessKey
            let saved = d.object(forKey: key)
            d.removeObject(forKey: key)
            func restore() { if let s = saved { d.set(s, forKey: key) } else { d.removeObject(forKey: key) } }
            _ = v.accessibilityPerformPress()
            expect(within: 2, { AgentChooser.current != nil }, pass: "chooser sheet opened",
                   fail: "no chooser sheet after New Agent") { o in
                AgentChooser.current?.dismiss(); restore(); done(o)
            }
        }

        register("search-row-builds-search-url") { app, done in
            guard let f = navField(app, .search) else { return done(.fail("Search field not on screen (sidebar too narrow or row not rendered)")) }
            let prefix = "https://search.flisk.si/?q="
            let before = app.tabs.count, loadsBefore = app.tab.loadID
            f.stringValue = "selftest cats"
            _ = f.sendAction(f.action, to: f.target)   // Return in the field
            // a same-host tab is reused (openInTab), so the tab count may not change; the current tab's address must move
            expect(within: 10, { address(app, app.tab).hasPrefix(prefix) },
                   pass: "current tab is \(address(app, app.tab))",
                   fail: "address \(address(app, app.tab)), tabs \(before) -> \(app.tabs.count), loads \(loadsBefore) -> \(app.tab.loadID), loading \(app.tab.web.isLoading), field '\(f.stringValue)'", done)
        }

        register("a11y-toast-announced") { app, done in
            let saved = A11y.announce; var heard: [String] = []
            A11y.announce = { heard.append($0) }
            defer { A11y.announce = saved }
            ToastCenter.show(ToastSpec(body: "selftest toast a11y one", id: "selftest-a11y"))
            ToastCenter.show(ToastSpec(body: "selftest toast a11y two", id: "selftest-a11y"))   // replacement announces the new text once
            A11y.say("selftest error a11y"); A11y.say("selftest error a11y")                     // coalesced
            ToastCenter.dismiss(id: "selftest-a11y")
            let want = ["selftest toast a11y one", "selftest toast a11y two", "selftest error a11y"]
            done(heard == want ? .pass("announced \(heard.count) times as expected") : .fail("heard \(heard)"))
        }

        register("address-bar-localhost") { app, done in
            let cases: [(String, String)] = [
                ("localhost:3000", "http://localhost:3000"),
                ("localhost:8080/app", "http://localhost:8080/app"),
                ("localhost", "http://localhost"),
                ("127.0.0.1:3000", "http://127.0.0.1:3000"),
                ("[::1]:3000", "http://[::1]:3000"),
                ("app.localhost:5173", "http://app.localhost:5173"),
                ("https://localhost:3000", "https://localhost:3000"),
                ("example.com", "https://example.com"),
                ("my.server:8000", "https://my.server:8000"),
                ("notlocalhost.com", "https://notlocalhost.com"),
                ("hello world", "https://search.flisk.si/?q=hello%20world"),
            ]
            let bad = cases.filter { resolve($0.0).absoluteString != $0.1 }.map { "\($0.0) -> \(resolve($0.0).absoluteString)" }
            done(bad.isEmpty ? .pass("all \(cases.count) address-bar inputs resolve as expected") : .fail(bad.joined(separator: "; ")))
        }

        register("artifacts-row-opens-pages") { app, done in
            guard control(app, label: L("nav.artifacts")) != nil else { return done(.fail("Artifacts row not on screen")) }
            guard let row = app.rows.firstIndex(where: { if case .nav(.artifacts) = $0 { return true }; return false }) else {
                return done(.fail("Artifacts row missing from the sidebar model"))
            }
            // a click on the row selects it; the table delegate turns that selection into the page
            _ = app.tableView(app.table, shouldSelectRow: row)
            expect(within: 3, {
                let host = URL(string: app.tabURL(app.tab))?.host ?? app.tab.web.url?.host
                return host == "pages.flisk.si"
            }, pass: "current tab is pages.flisk.si", fail: "current tab is \(app.tabURL(app.tab))", done)
        }

        register("plus-panel-opens") { app, done in
            let b = allViews(app).compactMap { $0 as? NSButton }.first { $0.action == #selector(App.togglePlus) }
            guard let button = b else { return done(.fail("quick panel button not on screen")) }
            button.performClick(nil)
            expect(within: 2, { app.plus.isShown }, pass: "quick panel popover shown",
                   fail: "quick panel did not open", { o in
                if app.plus.isShown { app.plus.performClose(nil) }
                done(o)
            })
        }

        // sidebar controls: each one does what its label says, or is gone

        register("pin-tile-press-action") { app, done in
            // VoiceOver and the keyboard press a control through accessibilityPerformPress, not the mouse path
            let tile = PinTile(tab: app.tab, selected: false)
            var fired = false
            tile.onClick = { fired = true }
            let accepted = tile.accessibilityPerformPress()
            done(accepted && fired ? .pass("press action ran the tile's click") : .fail("press action did not run onClick"))
        }

        register("pin-grid-shift-select-range") { app, done in
            // shift-click selects every tile between the anchor and the clicked one; cmd-click toggles one; Delete hands the ids over
            let tabs = (0..<5).map { _ in app.makeTab(space: app.curSpace.id) }
            let grid = PinGridView(); grid.frame = NSRect(x: 0, y: 0, width: SB.width, height: 400)
            grid.set(tabs.map { ($0, false) }, onClick: { _ in }, menu: { _ in NSMenu() })
            var deleted: [UUID] = []
            grid.onDelete = { deleted = $0 }
            grid.select(tabs[1].id, .command)           // anchor on tile 1
            grid.select(tabs[3].id, .shift)             // range 1...3
            let range = grid.marked == tabs[1...3].map { $0.id }
            grid.select(tabs[4].id, .command)           // add tile 4
            let added = grid.marked.count == 4
            let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51)
            if let key = key { grid.keyDown(with: key) }
            done(range && added && deleted.count == 4 && grid.marked.isEmpty
                 ? .pass("shift range, cmd toggle and Delete selection work")
                 : .fail("range=\(range) added=\(added) deleted=\(deleted.count) left=\(grid.marked.count)"))
        }

        register("profile-menu-private-locked") { app, done in
            // a private window has no profile to switch to: its menu offers no enabled profile items
            let c = app.openPrivateWindow(url: nil)
            let m = c.app.profileMenu()
            let enabled = m.items.filter { $0.isEnabled && !$0.isSeparatorItem }
            c.app.window.close()
            done(enabled.isEmpty && m.items.count == 1
                 ? .pass("private window menu shows one locked note and no enabled items")
                 : .fail("private window menu has \(m.items.count) items, \(enabled.count) enabled"))
        }

        register("profile-menu-lists-profiles") { app, done in
            let m = app.profileMenu()
            let picks = m.items.filter { $0.action == #selector(App.pickProfile(_:)) && $0.isEnabled }
            done(picks.count >= 1 && picks.count == ProfileStore.shared.profiles.count
                 ? .pass("\(picks.count) profile items enabled")
                 : .fail("\(picks.count) enabled profile items for \(ProfileStore.shared.profiles.count) profiles"))
        }

        register("space-delete-asks-first") { app, done in
            // a throwaway second space, so Delete Space is enabled; the sheet is cancelled, so nothing may go
            let extra = Space(name: "SelfTest tmp", colorName: "brown")
            app.spaces.append(extra)
            let before = app.spaces.count, tabsBefore = app.tabs.count
            app.deleteSpace()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                let sheet = app.window.attachedSheet
                if let s = sheet { app.window.endSheet(s, returnCode: .alertSecondButtonReturn) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    let kept = app.spaces.count == before && app.tabs.count == tabsBefore
                    app.spaces.removeAll { $0 === extra }
                    app.reloadSidebar()
                    done(sheet != nil && kept
                         ? .pass("confirmation sheet shown; cancel removed nothing")
                         : .fail("sheet shown \(sheet != nil), spaces \(before) -> \(app.spaces.count + 1), tabs \(tabsBefore) -> \(app.tabs.count)"))
                }
            }
        }

        register("space-delete-confirm-removes") { app, done in
            // the sheet's Delete button removes the space and its tabs. Only a temporary space is deleted: the check
            // switches to it first, so the user's own space is never the one on the sheet.
            let back = app.curSpace, backTab = app.tab
            let temp = Space(name: "SelfTest confirm", colorName: "brown")
            app.spaces.append(temp)
            app.switchSpace(app.spaces.count - 1)
            let t = app.makeTab(space: temp.id)
            app.tabs.append(t)
            let before = app.spaces.count
            app.deleteSpace()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                let sheet = app.window.attachedSheet
                if let s = sheet { app.window.endSheet(s, returnCode: .alertFirstButtonReturn) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    let gone = !app.spaces.contains { $0 === temp }
                    let tabsGone = !app.tabs.contains { $0.space == temp.id }
                    let counted = app.spaces.count == before - 1
                    if !gone { app.spaces.removeAll { $0 === temp }; app.tabs.removeAll { $0.space == temp.id } }
                    if let i = app.spaces.firstIndex(where: { $0 === back }) { app.switchSpace(i) }
                    if let k = app.idx(backTab.id) { app.show(k) }   // back on the tab the check started from
                    app.reloadSidebar(); app.save()
                    done(sheet != nil && gone && tabsGone && counted
                         ? .pass("Delete on the sheet removed the temporary space and its tab")
                         : .fail("sheet \(sheet != nil), space removed \(gone), its tabs removed \(tabsGone), spaces \(before) -> \(app.spaces.count)"))
                }
            }
        }

        register("space-delete-disabled-alone") { app, done in
            // with one space left, the Delete Space menu item must validate as disabled (it used to re-enable itself)
            let saved = app.spaces
            app.spaces = [saved[0]]
            let item = NSMenuItem(title: "Delete", action: #selector(App.deleteSpace), keyEquivalent: "")
            let enabled = app.validateMenuItem(item)
            app.spaces = saved
            done(!enabled && app.spaces.count == saved.count
                 ? .pass("Delete Space disabled with one space")
                 : .fail("Delete Space enabled with one space (validate returned \(enabled))"))
        }

        register("nav-field-keeps-text") { app, done in
            guard let f = navField(app, .search) else { return done(.fail("Search field not on screen")) }
            f.stringValue = "keep this"
            app.reloadSidebar()
            expect(within: 2, { navField(app, .search).map { $0 === f && $0.stringValue == "keep this" } ?? false },
                   pass: "same field keeps its text after a sidebar rebuild",
                   fail: "field was replaced or lost its text on rebuild", { o in f.stringValue = ""; done(o) })
        }

        register("nav-field-placeholder-readable") { app, done in
            for k in [NavKind.search, .ask] {
                guard let f = navField(app, k) else { return done(.fail("\(k) field not on screen")) }
                let c = f.placeholderAttributedString?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
                if c == nil || !c!.isEqual(NSColor.secondaryLabelColor) { return done(.fail("\(k) placeholder is not secondaryLabelColor")) }
            }
            done(.pass("search and ask placeholders use secondaryLabelColor"))
        }

        register("ask-row-builds-chat-url") { app, done in
            guard let f = navField(app, .ask) else { return done(.fail("Ask field not on screen")) }
            f.stringValue = "selftest question"
            _ = f.sendAction(f.action, to: f.target)
            expect(within: 10, { address(app, app.tab).hasPrefix("https://chat.flisk.si/?mode=search&q=") },
                   pass: "current tab is \(address(app, app.tab))",
                   fail: "address \(address(app, app.tab)), field '\(f.stringValue)'", done)
        }

        register("folder-double-click-no-toggle") { app, done in
            // the first click of a double click toggles; the second (clickCount 2, the rename gesture) must not
            let f = Folder(name: "SelfTest folder", space: app.curSpace.id)
            app.folders.append(f)
            app.folderClick(f, clickCount: 1)
            let afterOne = f.expanded
            app.folderClick(f, clickCount: 2)
            let afterTwo = f.expanded
            app.folders.removeAll { $0 === f }
            app.reloadSidebar()
            done(afterOne && afterTwo
                 ? .pass("one click expanded the folder; the double-click's second click left it")
                 : .fail("after click 1 expanded=\(afterOne), after click 2 expanded=\(afterTwo)"))
        }

        register("space-menu-new-folder-leaves-open-tab") { app, done in
            // the Space menu's New Folder makes an empty folder in the current space and does not move the open tab into it
            let before = app.folders.count
            let tabFolder = app.tab.folder
            app.spaceNewFolder(NSMenuItem())
            let added = app.folders.count == before + 1 ? app.folders.last : nil
            let inSpace = added?.space == app.curSpace.id
            let tabKept = app.tab.folder == tabFolder
            if let f = added { app.folders.removeAll { $0 === f } }
            app.reloadSidebar(); app.save()
            done(added != nil && inSpace && tabKept
                 ? .pass("new folder in the current space; the open tab stayed where it was")
                 : .fail("added=\(added != nil), inSpace=\(inSpace), tabFolderKept=\(tabKept)"))
        }

        register("tab-step-opens-collapsed-folder") { app, done in
            // Next Tab onto a tab in a collapsed folder opens the folder and selects that tab's sidebar row
            let home = app.tab
            let f = Folder(name: "SelfTest step", expanded: false, space: app.curSpace.id)
            app.folders.append(f)
            let t = app.makeTab(space: app.curSpace.id)
            t.folder = f.id
            app.tabs.append(t)
            var reached = false
            for _ in 0...app.orderedVisible().count {
                app.step(1)
                if app.tab === t { reached = true; break }
            }
            let expanded = f.expanded
            let row = app.table.selectedRow
            let selectedIsT: Bool = {
                guard app.rows.indices.contains(row), case .tab(let r, _) = app.rows[row] else { return false }
                return r === t
            }()
            app.tabs.removeAll { $0 === t }
            app.folders.removeAll { $0 === f }
            if let i = app.tabs.firstIndex(where: { $0 === home }) { app.show(i) }
            done(reached && expanded && selectedIsT
                 ? .pass("Next Tab reached the folder tab; the folder opened and its row is selected")
                 : .fail("reached=\(reached), folderExpanded=\(expanded), rowSelected=\(selectedIsT)"))
        }

        register("nav-rows-only-real-pages") { app, done in
            // Scheduled and Connectors were rows that opened the chat home: they were removed, not kept as mocks
            let titles = NavKind.allCases.map { $0.titleKey }
            let pages = NavKind.allCases.compactMap { $0.page?.host }
            done(titles == ["nav.search", "nav.ask", "nav.artifacts"] && pages == ["pages.flisk.si"]
                 ? .pass("nav rows: search, ask, artifacts (pages.flisk.si)")
                 : .fail("nav rows \(titles), pages \(pages)"))
        }

        // quick panel ("+"): each control does what its label says, or is not there. withPlus opens the panel; the
        // checks find a control by its label and press it through accessibilityPerformPress (the VoiceOver path).
        func plusControls(_ app: App) -> [Pressable] {
            func walk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(walk) }
            guard let root = app.plus.contentViewController?.view else { return [] }
            return walk(root).compactMap { $0 as? Pressable }
        }
        func plusText(_ app: App) -> [NSTextField] {
            func walk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(walk) }
            guard let root = app.plus.contentViewController?.view else { return [] }
            return walk(root).compactMap { $0 as? NSTextField }
        }
        func withPlus(_ app: App, _ done: @escaping Done, _ body: @escaping (App, @escaping Done) -> Void) {
            guard let button = allViews(app).compactMap({ $0 as? NSButton }).first(where: { $0.action == #selector(App.togglePlus) }) else {
                return done(.fail("quick panel button not on screen"))
            }
            if app.plus.isShown { app.plus.performClose(nil) }
            button.performClick(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard app.plus.isShown else { return done(.fail("quick panel did not open")) }
                body(app, done)
            }
        }
        func pressPlus(_ app: App, _ label: String) -> Bool {
            guard let p = plusControls(app).first(where: { $0.accessibilityLabel() == label }) else { return false }
            return p.accessibilityPerformPress()
        }

        register("plus-panel-controls-exact") { app, done in
            withPlus(app, done) { app, done in
                // exactly the controls that work: no plugins, connectors, dictate, computers, model or account rows
                let want = Set([L("chip.search"), L("chip.maps"), L("chip.weather"), L("chip.website"), L("plus.mcp_setup"), L("plus.block"),
                                L("plus.stats"), L("plus.open_files"), L("tip.stats"), L("tip.pin"), L("tip.send"),
                                app.bunMode ? L("tip.engine_auto") : L("tip.engine_webkit")])
                let got = Set(plusControls(app).compactMap { $0.accessibilityLabel() })
                app.plus.performClose(nil)
                done(got == want ? .pass("\(got.count) controls, each one wired")
                     : .fail("extra \(got.subtracting(want).sorted()), missing \(want.subtracting(got).sorted())"))
            }
        }

        register("plus-trackers-row-counts-requests") { app, done in
            withPlus(app, done) { app, done in
                // the count is requests seen, not blocked: the row is relabelled and draws no bar scaled to nothing
                let title = plusText(app).first { $0.stringValue == L("plus.trackers_seen") }
                app.plus.performClose(nil)
                guard let row = title?.superview else { return done(.fail("'Tracker requests seen' row not in the panel")) }
                let bars = row.subviews.compactMap { $0 as? CapsuleBar }
                done(!bars.isEmpty && bars.allSatisfy { $0.isHidden }
                     ? .pass("requests-seen row, bar hidden")
                     : .fail("row missing or still draws a bar (\(bars.count) bar views)"))
            }
        }

        register("plus-time-saved-removed") { app, done in
            withPlus(app, done) { app, done in
                // the time-saved figure was an invented 50 ms per block: no value shaped like "N ms" or "N s" remains
                let timeLike = plusText(app).map { $0.stringValue }.filter { $0.range(of: #"^[\d.,]+ (ms|s)$"#, options: .regularExpression) != nil }
                app.plus.performClose(nil)
                done(timeLike.isEmpty ? .pass("no time-saved value in the panel") : .fail("time-like values: \(timeLike)"))
            }
        }

        register("plus-no-account-badge-gone") { app, done in
            withPlus(app, done) { app, done in
                let texts = plusText(app).map { $0.stringValue }
                app.plus.performClose(nil)
                done(!texts.contains("No account") ? .pass("no account badge in the panel") : .fail("account badge still shown"))
            }
        }

        register("plus-chip-maps-opens-maps") { app, done in
            withPlus(app, done) { app, done in
                let before = app.tabs.count
                let pressed = pressPlus(app, L("chip.maps"))
                expect(within: 5, { address(app, app.tab).hasPrefix("https://maps.flisk.si/") },
                       pass: "current tab is \(address(app, app.tab))",
                       fail: "pressed \(pressed), address \(address(app, app.tab)), tabs \(before) -> \(app.tabs.count)", done)
            }
        }

        register("plus-mcp-setup-row-opens-config") { app, done in
            withPlus(app, done) { app, done in
                let script = engineDir().appendingPathComponent("mcp.ts").path
                let pressed = pressPlus(app, L("plus.mcp_setup"))
                expect(within: 5, { app.tab.title == L("mcp.tab_title") && FileManager.default.fileExists(atPath: script) },
                       pass: "setup page open, engine script at \(script)",
                       fail: "pressed \(pressed), tab title '\(app.tab.title)', engine script present: \(FileManager.default.fileExists(atPath: script))", done)
            }
        }

        register("plus-open-files-opens-chosen") { app, done in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-open-files.txt")
            try? "selftest".write(to: file, atomically: true, encoding: .utf8)
            PlusPopover.testURLs = [file]   // the row would show the modal file panel; the seam answers with this file
            withPlus(app, done) { app, done in
                let before = app.tabs.count
                let pressed = pressPlus(app, L("plus.open_files"))
                PlusPopover.testURLs = nil
                expect(within: 3, { app.tabs.count == before + 1 && app.tabs.contains { address(app, $0).hasSuffix(file.lastPathComponent) } },
                       pass: "chosen file opened in a new tab",
                       fail: "pressed \(pressed), tabs \(before) -> \(app.tabs.count)", done)
            }
        }

        register("plus-block-row-toggles-blocking") { app, done in
            withPlus(app, done) { app, done in
                let before = app.blocking
                let pressed = pressPlus(app, L("plus.block"))
                expect(within: 3, { app.blocking != before },
                       pass: "tracker blocking \(before) -> \(app.blocking)",
                       fail: "pressed \(pressed), blocking stayed \(before)") { o in
                    if app.blocking != before { app.toggleBlocking() }   // put the user's setting back
                    app.plus.performClose(nil)
                    done(o)
                }
            }
        }

        // chrome-status controls: each one does what its label says, or is not there

        // A click on a button whose popover is open closes it and leaves it closed. The system closes a transient popover
        // on mouseDown (`close`), then the button's action runs on mouseUp (`toggle`, the same click).
        func closeThenClick(_ toggle: @escaping () -> Void, _ isShown: @escaping () -> Bool, _ close: @escaping () -> Void, _ done: @escaping Done) {
            toggle()
            expect(within: 2, isShown, pass: "popover open", fail: "popover did not open", { o in
                guard case .pass = o else { return done(o) }
                close()
                toggle()
                let reopened = isShown()
                if reopened { close() }
                done(reopened ? .fail("the click that closed it reopened it") : .pass("the click that closed it left it closed"))
            })
        }
        register("tools-click-closes-open-popover") { app, done in
            closeThenClick({ app.toggleTools() }, { app.toolsPop.isShown }, { PopoverToggle.closeAsMouseDown(app.toolsPop) }, done)
        }
        register("ports-chip-click-closes-open-popover") { app, done in
            closeThenClick({ app.togglePorts() }, { app.portsPop.isShown }, { PopoverToggle.closeAsMouseDown(app.portsPop) }, done)
        }
        register("usage-chip-click-closes-open-popover") { app, done in
            closeThenClick({ app.toggleUsage() }, { app.usagePop.isShown }, { PopoverToggle.closeAsMouseDown(app.usagePop) }, done)
        }
        register("downloads-click-closes-open-popover") { app, done in
            closeThenClick({ app.toggleDownloads() }, { DownloadsPopover.shared.isShown }, { PopoverToggle.closeAsMouseDown(DownloadsPopover.shared) }, done)
        }
        register("plus-click-closes-open-popover") { app, done in
            closeThenClick({ app.togglePlus() }, { app.plus.isShown }, { PopoverToggle.closeAsMouseDown(app.plus) }, done)
        }

        register("private-badge-is-a-label-not-a-button") { app, done in
            // the badge only shows in a private window; it must not be a control, since it has no action
            let c = app.openPrivateWindow(url: nil)
            let badge = c.app.toolbar.badge
            let isControl = (badge as Any) is NSControl, shown = !badge.isHidden   // dynamic cast: a static one is always false
            c.app.window.close()
            done(!isControl && shown ? .pass("Private badge shown in a private window, not a control")
                 : .fail("badge is a control \(isControl), shown \(shown)"))
        }

        register("tools-profile-anchor-is-visible") { app, done in
            // Tools > Profile pops the profile menu from a control on screen: the sidebar button, or the Tools button
            let a = app.profileAnchor()
            let visible = a.window != nil && !a.isHiddenOrHasHiddenAncestor
            done(visible ? .pass("profile menu anchored to \(a === app.profileBtn ? "the sidebar profile button" : "the Tools button")")
                 : .fail("profile menu anchored to a hidden view"))
        }

        register("usage-chip-shows-count-not-target") { app, done in
            // the chip shows today's page loads as counted; no percentage of an invented daily budget
            let text = app.statusBar.chips["usage"]?.text.stringValue ?? ""
            done(Int(text) != nil ? .pass("usage chip reads \(text) page loads") : .fail("usage chip reads '\(text)'"))
        }

        register("usage-chip-opens-breakdown") { app, done in
            app.toggleUsage()
            expect(within: 2, { app.usagePop.isShown }, pass: "breakdown popover opened", fail: "usage chip opened no popover") { o in
                app.usagePop.performClose(nil)
                done(o)
            }
        }

        register("connections-no-placeholder-chat-row") { app, done in
            // the Chat row was a fixed "Not built yet"; it is gone until there is a real chat state to show
            let ids = app.connectionRows().map { $0.id }
            done(!ids.contains("chat") ? .pass("connection rows: \(ids.joined(separator: ", "))") : .fail("a Chat placeholder row is still listed"))
        }

        register("updates-card-button-says-what-it-does") { app, done in
            // the card button types the command without Return: its label is "Type in Terminal", not "Update"
            let saved = app.updateInfos
            app.updateInfos.append(UpdateInfo(name: "Bun", current: "1.0.0", latest: "1.1.0", behind: 1, checkedAt: Date(), error: nil, notes: nil))
            app.toggleUpdates()   // shows the popover: its rows are built on first show
            func walk(_ x: NSView) -> [NSView] { [x] + x.subviews.flatMap(walk) }
            let labels = (app.updatesPop.contentViewController?.view).map { walk($0).compactMap { $0.accessibilityLabel() } } ?? []
            app.updatesPop.performClose(nil)
            app.updateInfos = saved; app.updatesPop.refresh()
            let ok = labels.contains(L("upd.type_term")) && !labels.contains(L("upd.update"))
            done(ok ? .pass("card button reads '\(L("upd.type_term"))'") : .fail("card labels \(labels.filter { $0.contains("pdat") || $0.contains("Type") })"))
        }

        register("resources-column-header-click-sorts") { app, done in
            // the header labels sit under their click areas: a click on the text itself must reach the header
            app.toggleResources()
            expect(within: 2, { app.resourcesPop.isShown }, pass: "resources open", fail: "resources did not open") { o in
                guard case .pass = o else { return done(o) }
                let pop = app.resourcesPop
                guard let root = pop.contentViewController?.view else { pop.performClose(nil); return done(.fail("no content view")) }
                func find(_ s: String) -> NSTextField? {
                    func walk(_ x: NSView) -> [NSView] { [x] + x.subviews.flatMap(walk) }
                    return walk(root).compactMap { $0 as? NSTextField }.first { $0.stringValue == s && !$0.isHiddenOrHasHiddenAncestor }
                }
                func pressAt(_ s: String) -> (Bool, Bool)? {
                    guard let l = find(s) else { return nil }
                    let hit = topmostView(at: l.convert(NSPoint(x: l.bounds.midX, y: l.bounds.midY), to: root), in: root)
                    guard let p = hit as? Pressable else { return (false, pop.sortMem) }
                    _ = p.accessibilityPerformPress()
                    return (true, pop.sortMem)
                }
                let cpu = pressAt(L("res.cpu"))
                let mem = pressAt(L("res.mem"))
                pop.performClose(nil)
                guard let c = cpu, let m = mem else { return done(.fail("CPU or MEMORY header not on screen")) }
                done(c.0 && !c.1 && m.0 && m.1 ? .pass("clicking the CPU and MEMORY text sorts by each")
                     : .fail("CPU header reached a control \(c.0), sort memory \(c.1); MEMORY header reached a control \(m.0), sort memory \(m.1)"))
            }
        }

        register("resources-rows-hover-only-when-they-act") { app, done in
            // a row with no action must not look clickable: no hover fill exists where nothing opens
            app.toggleResources()
            expect(within: 4, { !app.resourcesPop.resRows.isEmpty }, pass: "rows rendered", fail: "no rows rendered within 4 s") { o in
                guard case .pass = o else { app.resourcesPop.performClose(nil); return done(o) }
                let rows = app.resourcesPop.resRows
                let mismatched = rows.filter { ($0.hoverFill != nil) != $0.hasAction }.count
                let inert = rows.filter { !$0.hasAction }.count
                app.resourcesPop.performClose(nil)
                done(mismatched == 0 && inert >= 1 ? .pass("\(rows.count) rows, \(inert) with no action and no hover")
                     : .fail("\(mismatched) rows whose hover disagrees with their action, \(inert) inert of \(rows.count)"))
            }
        }

        register("resources-engine-row-opens-connections") { app, done in
            app.toggleResources()
            expect(within: 2, { app.resourcesPop.isShown }, pass: "resources open", fail: "resources did not open") { o in
                guard case .pass = o else { return done(o) }
                app.resourcesPop.showEngineDetails()
                expect(within: 2, { app.connectionsPop.isShown }, pass: "Bun row opened the Connections popover", fail: "Bun row opened no Connections popover") { o2 in
                    app.connectionsPop.performClose(nil)
                    done(o2)
                }
            }
        }

        register("resources-terminal-row-shows-terminal") { app, done in
            let was = app.visibleTerminal
            app.toggleResources()
            expect(within: 2, { app.resourcesPop.isShown }, pass: "resources open", fail: "resources did not open") { o in
                guard case .pass = o else { return done(o) }
                app.resourcesPop.showTerminalPane()
                let shown = app.visibleTerminal
                if !was { app.setPane(.terminal, on: false) }   // put the pane back as it was
                done(shown ? .pass("Terminal row shows the terminal pane") : .fail("terminal pane not shown by the Terminal row"))
            }
        }

        // menus and panes changed to be real: each control does what its label says, or says why it cannot

        register("files-app-data-folder-exists") { app, done in
            // Files (Tools row and Tools menu) reveal the browser's data folder: it must exist, and the item must say that
            let dir = app.appDataFolder()
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir) && isDir.boolValue
            let title = menuItem(action: #selector(App.revealFiles), tag: 0)?.title
            done(exists && title == L("menu.files")
                 ? .pass("'\(title ?? "")' reveals \(dir.path)")
                 : .fail("folder exists \(exists), menu item '\(title ?? "none")'"))
        }

        register("tasks-menu-opens-statistics") { app, done in
            // the item is called Statistics because that is what it opens: a statistics tab
            func find(_ m: NSMenu?) -> NSMenuItem? {
                for i in m?.items ?? [] {
                    if i.title == L("menu.tasks") { return i }
                    if let f = find(i.submenu) { return f }
                }
                return nil
            }
            let item = find(NSApp.mainMenu)
            let before = app.tabs.count
            app.showStats()
            let opened = app.tabs.count == before + 1 && app.cur == app.tabs.count - 1
            done(item?.action == #selector(App.showStats) && opened
                 ? .pass("'\(L("menu.tasks"))' opened a statistics tab")
                 : .fail("menu item \(item != nil), tabs \(before) -> \(app.tabs.count)"))
        }

        register("terminal-no-bun-says-why") { app, done in
            // without Bun the pane shows the install command in place of the shell; it does not stay blank and silent
            let savedNoBun = TerminalPane.testNoBun
            TerminalPane.testNoBun = true
            let started = app.term.launch()
            let note = app.term.problem
            let visible = !note.isHidden && app.term.web.isHidden   // the reason replaces the shell
            let text = note.stringValue
            TerminalPane.testNoBun = savedNoBun
            if app.term.proc != nil { app.term.showShell() }
            done(!started && visible && text.contains(TerminalPane.bunInstall)
                 ? .pass("pane shows the install command: \(TerminalPane.bunInstall)")
                 : .fail("started \(started), note visible \(visible), text '\(text)'"))
        }

        register("terminal-paste-sends-to-shell") { app, done in
            // Edit > Paste on the terminal reaches the shell as keystrokes (the clipboard is put back afterwards)
            let pb = NSPasteboard.general
            let saved = pb.string(forType: .string)
            pb.clearContents(); pb.setString("selftest paste", forType: .string)
            var sent: [[String: Any]] = []
            TerminalPane.sentHook = { sent.append($0) }
            app.term.web.paste(nil)
            TerminalPane.sentHook = nil
            pb.clearContents(); if let s = saved { pb.setString(s, forType: .string) }
            let want = Data("selftest paste".utf8).base64EncodedString()
            let got = sent.first { $0["t"] as? String == "in" }?["d"] as? String
            done(got == want ? .pass("paste reached the shell as keystrokes") : .fail("paste sent \(got ?? "nothing")"))
        }

        register("terminal-colors-apply-under-the-page-policy") { app, done in
            // the page's policy has no 'unsafe-inline': xterm's <style> elements (the palette) and style attributes (true colour) must still apply
            guard TerminalPane.bunPath() != nil else { return done(.skip("needs Bun for the terminal page")) }
            let wasShown = app.term.shown
            if !wasShown { app.setPane(.terminal, on: true) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                let text = "\r\n\u{1b}[38;2;10;200;30mTRUE\u{1b}[0m \u{1b}[31mRED\u{1b}[0m\r\n"
                app.term.runJS("window.__term.out('\(Data(text.utf8).base64EncodedString())')")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    let js = "['TRUE','RED'].map(w => { const s = [...document.querySelectorAll('.xterm-rows span')].find(s => s.textContent === w); return s ? getComputedStyle(s).color : 'absent' }).join(' ')"
                    app.term.web.evaluateJavaScript(js) { v, _ in
                        if !wasShown { app.setPane(.terminal, on: false) }
                        let got = v as? String ?? "nil"
                        done(got == "rgb(10, 200, 30) rgb(204, 0, 0)" ? .pass("true colour and palette colour applied") : .fail("colours: \(got)"))
                    }
                }
            }
        }

        register("new-agent-without-bun-types-nothing") { app, done in
            // no Bun, no shell: New Agent must not type the command into nothing, and must show the pane with the reason
            guard let h = Harness.all.first(where: { $0.installed }) else { return done(.fail("no agent CLI installed to test with")) }
            let d = UserDefaults.standard, key = AgentPrefs.harnessKey
            let savedPref = d.object(forKey: key)
            d.set(h.id, forKey: key)
            let savedNoBun = TerminalPane.testNoBun, wasShown = app.term.shown
            // a shell already running in the pane is shown as it is: the check only needs the no-Bun path to type nothing
            let shellRunning = app.term.proc != nil
            TerminalPane.testNoBun = true
            var sent: [[String: Any]] = []
            TerminalPane.sentHook = { sent.append($0) }
            app.newAgent()
            TerminalPane.sentHook = nil
            TerminalPane.testNoBun = savedNoBun
            if let p = savedPref { d.set(p, forKey: key) } else { d.removeObject(forKey: key) }
            let chooser = AgentChooser.current != nil
            let noteShown = !app.term.problem.isHidden
            let detail = "sent \(sent.count), chooser \(chooser), note shown \(noteShown), was shown \(wasShown), now shown \(app.term.shown), proc \(app.term.proc != nil)"
            if !wasShown { app.setPane(.terminal, on: false) }
            done(sent.isEmpty && !chooser && (noteShown || shellRunning)
                 ? .pass(noteShown ? "nothing typed; pane shows why" : "nothing typed; a shell is already running in the pane")
                 : .fail(detail))
        }

        register("agent-install-hint-copies-command") { app, done in
            // a harness that is not installed: its row copies the install command (the function its row calls)
            let h = Harness.all[0]
            let pb = NSPasteboard.general
            let saved = pb.string(forType: .string)
            AgentChooser.copyInstallHint(h)
            let got = pb.string(forType: .string)
            if let s = saved { pb.clearContents(); pb.setString(s, forType: .string) } else { pb.clearContents() }
            done(got == h.installHint ? .pass("copied '\(h.installHint)'") : .fail("clipboard has '\(got ?? "nothing")'"))
        }

        register("language-picker-esc-closes") { app, done in
            // Esc closes the language picker (no first responder needed: the key goes to the picker itself)
            guard let root = app.window.contentView else { return done(.fail("no window content")) }
            let d = UserDefaults.standard, seenKey = "greeter.seen"
            let savedSeen = d.object(forKey: seenKey)
            LanguagePicker.show(in: root, app: app)
            guard let p = LanguagePicker.current else { return done(.fail("picker did not open")) }
            guard let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) else {
                p.dismiss(animated: false); return done(.fail("could not make the Esc event"))
            }
            p.keyDown(with: ev)
            if let v = savedSeen { d.set(v, forKey: seenKey) } else { d.removeObject(forKey: seenKey) }
            done(LanguagePicker.current == nil ? .pass("Esc closed the language picker") : .fail("picker still open after Esc"))
        }

        // one check per layout key (cmd+opt+A..L): the menu item for it must carry the key, perform it, and store it
        for (n, id) in LayoutID.allCases.enumerated() {
            register("layout-key-\(id.key.lowercased())") { app, done in
                guard let item = menuItem(action: #selector(App.pickLayout(_:)), tag: n) else {
                    return done(.fail("Layouts menu item \(id.key) missing"))
                }
                let keyOK = item.keyEquivalent == id.key.lowercased() && item.keyEquivalentModifierMask.isSuperset(of: [.command, .option])
                guard keyOK else { return done(.fail("menu item for \(id.key) has key '\(item.keyEquivalent)' with wrong modifiers")) }
                _ = NSApp.sendAction(item.action!, to: item.target, from: item)
                expect(within: 2, {
                    app.curLayout == id && UserDefaults.standard.string(forKey: App.layoutKey) == id.rawValue
                }, pass: "layout \(id.key) active and stored",
                   fail: "layout is \(app.curLayout.key), stored \(UserDefaults.standard.string(forKey: App.layoutKey) ?? "nil")", done)
            }
        }
        seedPress_menus(app)
        seedPress_plus(app)
        seedPress_sidebar(app)
        seedPress_status(app)
        seedPress_toolbar(app)
        seedPress_tools(app)
        seedAgentControl(app)
        seedAlign(app)
        seedAlign_sidebar(app)
        seedAlign_status(app)
        seedAlign_popovers(app)
        seedAlign_overlays(app)
        seedFirstClick(app)
        seedImport()
        seedAlign2_device(app)
        seedDevice(app)
        seedAlign2_status(app)
        seedAlign2_sidebar(app)
        seedAlign2_overlays(app)
        seedAlign2_popovers(app)
        seedPasskey(app)
        seedPasskeyNoKey(app)
        seedFullscreen(app)
        seedAutocomplete(app)
        seedControl(app)
    }
}
