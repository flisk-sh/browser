import Cocoa

// Second pass of measured alignment checks for the status bar (StatusBar in Chrome.swift, chips in Status.swift) and the
// toolbar's URL text (PageToolbar in Chrome.swift). Every number is read on screen with view.convert(bounds, to: nil).
// Ids are unique across seedChecks(); this file only adds the seedAlign2_status(_:) call's checks.
//
//   align2-status-value-baselines-shared     the stat values on the bar share one text baseline (1 pt)
//   align2-status-value-font-metrics        the stat values use one font size, weight and line height
//   align2-status-chip-content-padding      every chip's content has equal left and right padding (1 pt) and its icon centre on the chip centre
//   align2-toolbar-url-text-centre          the URL text's cap centre sits on the centre of its box (1 pt)
//   align2-toolbar-row-heights-equal        the toolbar's controls and the address box share one height (0.5 pt)

extension SelfTest {

    // MARK: helpers (file-private, prefixed a2 so they do not clash with the other align files)

    /// Layout A has the status bar. Switch to it when the bar is hidden, lay out, and report whether the bar is on screen.
    fileprivate static func a2Ready(_ app: App) -> Bool {
        if app.statusBar.isHidden { app.switchLayout(.A) }
        app.statusBar.window?.contentView?.layoutSubtreeIfNeeded()
        return app.statusBar.window != nil && !app.statusBar.isHiddenOrHasHiddenAncestor
    }

    /// A view's bounds in window coordinates, or nil when it is not on screen.
    fileprivate static func a2Rect(_ v: NSView) -> NSRect? {
        guard v.window != nil, !v.isHiddenOrHasHiddenAncestor else { return nil }
        return v.convert(v.bounds, to: nil)
    }

    /// Distance of a window-space y from the top edge of the window that holds `v`.
    fileprivate static func a2FromTop(_ y: CGFloat, in v: NSView) -> CGFloat {
        (v.window?.frame.height ?? 0) - y
    }

    /// The baseline of a text field's first line, as a distance from the window's top edge.
    fileprivate static func a2BaselineFromTop(_ v: NSView) -> CGFloat? {
        guard v.window != nil, !v.isHiddenOrHasHiddenAncestor else { return nil }
        let off = v.firstBaselineOffsetFromTop
        let y = v.isFlipped ? v.bounds.minY + off : v.bounds.maxY - off
        return a2FromTop(v.convert(NSPoint(x: v.bounds.midX, y: y), to: nil).y, in: v)
    }

    /// Every visible view under `root`, depth first, `root` excluded.
    fileprivate static func a2Tree(_ root: NSView) -> [NSView] {
        func walk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(walk) }
        return walk(root).dropFirst().filter { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor }
    }

    // MARK: checks

    static func seedAlign2_status(_ app: App) {

        register("align2-status-value-baselines-shared") { app, done in
            guard a2Ready(app) else { return done(.skip("status bar not on screen in this layout")) }
            let bar = app.statusBar
            let pills: [(String, StatPill)] = [("engine", bar.engine), ("last", bar.last), ("trackers", bar.trackers), ("avg", bar.avg)]
            let shown: [(String, CGFloat)] = pills.compactMap { n, p in
                guard let b = a2BaselineFromTop(p.value), !p.value.stringValue.isEmpty else { return nil }
                return (n, b)
            }
            guard shown.count > 1 else { return done(.skip("fewer than two stat values are shown")) }
            let ref = shown[0].1
            let off = shown.filter { abs($0.1 - ref) > 1 }
            done(off.isEmpty ? .pass("\(shown.count) stat values share one baseline (\(ref) pt from the top)")
                             : .fail("baselines off \(ref) pt: " + off.map { "\($0.0) \($0.1) pt" }.joined(separator: ", ")))
        }

        register("align2-status-value-font-metrics") { app, done in
            guard a2Ready(app) else { return done(.skip("status bar not on screen in this layout")) }
            let bar = app.statusBar
            let pills: [(String, StatPill)] = [("engine", bar.engine), ("last", bar.last), ("trackers", bar.trackers), ("avg", bar.avg)]
            let shown = pills.filter { $0.1.value.window != nil && !$0.1.value.isHiddenOrHasHiddenAncestor }
            guard shown.count > 1 else { return done(.skip("fewer than two stat values are shown")) }
            // line height (ascender minus descender plus leading) decides how far a line sits from its neighbour
            let lines: [(String, CGFloat, CGFloat)] = shown.compactMap { n, p in
                guard let f = p.value.font else { return nil }
                return (n, f.pointSize, f.ascender - f.descender + f.leading)
            }
            let size0 = lines[0].1, line0 = lines[0].2
            let bad = lines.filter { abs($0.1 - size0) > 0.01 || abs($0.2 - line0) > 0.5 }
            done(bad.isEmpty ? .pass("\(lines.count) stat values share \(size0) pt type and a \(String(format: "%.1f", line0)) pt line")
                             : .fail("stat values differ: " + bad.map { "\($0.0) \($0.1) pt line \(String(format: "%.1f", $0.2))" }.joined(separator: ", ") + " (first \(size0) pt, line \(String(format: "%.1f", line0)))"))
        }

        register("align2-status-chip-content-padding") { app, done in
            guard a2Ready(app) else { return done(.skip("status bar not on screen in this layout")) }
            let chips = app.statusChipList.map { $0.1 }.filter { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor }
            guard !chips.isEmpty else { return done(.skip("no status chip is shown")) }
            var bad: [String] = []
            for c in chips {
                guard let cr = a2Rect(c) else { continue }
                // the chip's icon and shown text: the visible content, not the badge that sits on the icon's corner
                let parts = a2Tree(c).filter { v in
                    if let t = v as? NSTextField { return !t.stringValue.isEmpty }
                    return v is NSImageView
                }.compactMap { a2Rect($0) }
                guard let l = parts.map({ $0.minX }).min(), let r = parts.map({ $0.maxX }).max(),
                      let icon = a2Rect(c.icon) else { continue }
                let lp = l - cr.minX, rp = cr.maxX - r
                if abs(lp - rp) > 1 { bad.append("\(c.base) padding \(lp) pt left, \(rp) pt right") }
                if lp < 0 || rp < 0 { bad.append("\(c.base) content overhangs the chip") }
                if abs(icon.midY - cr.midY) > 1 { bad.append("\(c.base) icon centre \(icon.midY) pt, chip centre \(cr.midY) pt") }
            }
            done(bad.isEmpty ? .pass("\(chips.count) chips: equal left and right padding, icon on the chip centre")
                             : .fail(bad.joined(separator: "; ")))
        }

        register("align2-toolbar-url-text-centre") { app, done in
            let tb = app.toolbar
            let text = tb.url
            guard let box = a2Rect(tb.box), let base = a2BaselineFromTop(text) else { return done(.fail("address text not on screen")) }
            // the text's visual centre is half a cap height above its baseline, measured from the top edge
            let capMid: CGFloat = base - (text.font?.capHeight ?? 0) / 2
            let boxMid = a2FromTop(box.midY, in: tb.box)
            done(abs(capMid - boxMid) <= 1 ? .pass("URL text cap centre \(String(format: "%.1f", capMid)) pt, box centre \(String(format: "%.1f", boxMid)) pt")
                                           : .fail("URL text cap centre \(String(format: "%.1f", capMid)) pt, box centre \(String(format: "%.1f", boxMid)) pt"))
        }

        register("align2-toolbar-row-heights-equal") { app, done in
            let tb = app.toolbar
            let named: [(String, NSView)] = [("sidebar", tb.toggle), ("back", tb.back), ("forward", tb.forward), ("reload", tb.reload),
                                             ("address box", tb.box), ("device", tb.device), ("downloads", tb.downloads),
                                             ("tools", tb.tools), ("chat", tb.chat)]
            let hs: [(String, CGFloat)] = named.compactMap { n, v in a2Rect(v).map { (n, $0.height) } }
            guard let ref = hs.first?.1, hs.count > 1 else { return done(.fail("toolbar not on screen")) }
            let off = hs.filter { abs($0.1 - ref) > 0.5 }
            done(off.isEmpty ? .pass("\(hs.count) toolbar controls share a \(ref) pt height")
                             : .fail("heights off \(ref) pt: " + off.map { "\($0.0) \($0.1) pt" }.joined(separator: ", ")))
        }
    }
}
