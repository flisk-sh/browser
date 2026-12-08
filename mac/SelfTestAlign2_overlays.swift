import Cocoa

// Second alignment pass for the overlays: the parts the first pass could not see. Text in draw-based rows is measured
// from pixels (the glyphs' ink, not the frames they are drawn into), baselines are compared on screen, and centre lines
// are compared between a control and the text beside it. Every check opens its surface the way the app does, measures it,
// and closes it again. Tolerance is 1 pt unless a check says otherwise.
//
// Wire-up: seedAlign2_overlays(app) is called from seedChecks(app) after seedAlign_overlays(app).
extension SelfTest {
    static func seedAlign2_overlays(_ app: App) {

        // MARK: palette rows, measured from pixels

        register("align2-overlays-palette-row-text-block-centred") { _, done in
            let row = a2PaletteRow(PaletteItem(id: "t", kind: .tab, title: "Git workflow notes", subtitle: "github.com"), height: 52)
            guard let ink = a2Ink(row, x0: row.bounds.minX + 48, x1: row.bounds.maxX - 14) else { return done(.fail("palette row drew no text")) }
            let c = (ink.top + ink.bottom) / 2
            let off = c - row.bounds.midY
            done(abs(off) <= 1 ? .pass("two-line text block centre \(a2F(c)) pt, row centre \(a2F(row.bounds.midY)) pt")
                               : .fail("two-line text block centre \(a2F(c)) pt, row centre \(a2F(row.bounds.midY)) pt (\(a2F(off)) pt off)"))
        }

        register("align2-overlays-palette-row-single-line-centred") { _, done in
            let row = a2PaletteRow(PaletteItem(id: "s", kind: .command, title: "Open settings", symbol: "gearshape"), height: 40)
            guard let text = a2Ink(row, x0: row.bounds.minX + 48, x1: row.bounds.maxX - 14) else { return done(.fail("palette row drew no text")) }
            let c = (text.top + text.bottom) / 2
            guard let glyph = a2Ink(row, x0: row.bounds.minX + 8, x1: row.bounds.minX + 40) else { return done(.fail("palette row drew no glyph")) }
            let g = (glyph.top + glyph.bottom) / 2
            var bad: [String] = []
            if abs(c - row.bounds.midY) > 1 { bad.append("title centre \(a2F(c)) pt, row centre \(a2F(row.bounds.midY)) pt") }
            if abs(g - row.bounds.midY) > 1 { bad.append("glyph centre \(a2F(g)) pt, row centre \(a2F(row.bounds.midY)) pt") }
            done(bad.isEmpty ? .pass("title and glyph centred on the row (\(a2F(row.bounds.midY)) pt)") : .fail(bad.joined(separator: "; ")))
        }

        // MARK: palette header

        register("align2-overlays-palette-header-field-keycap-centre") { app, done in
            guard let root = app.window.contentView else { return done(.fail("no window content to open the palette in")) }
            app.palette.present(in: root, focus: app.window)
            a2After(0.5) {
                let p = app.palette
                let mag = p.panel.subviews.compactMap { $0 as? NSImageView }.first
                let keys = p.panel.subviews.compactMap { $0 as? Keycap }
                let items: [(String, NSView)] = [("field", p.field)] + (mag.map { [("magnifier", $0 as NSView)] } ?? []) + keys.map { ("keycap", $0 as NSView) }
                let cs = items.compactMap { n, v in centreFromTop(v).map { (n, $0) } }
                p.close()
                guard cs.count >= 2, let ref = cs.first?.1 else { return done(.fail("palette header not on screen")) }
                let off = cs.filter { abs($0.1 - ref) > 1 }
                done(off.isEmpty ? .pass("palette field, magnifier and keycap on one centre line (\(a2F(ref)) pt)")
                                 : .fail("palette header off the line (\(a2F(ref)) pt): " + off.map { "\($0.0) \(a2F($0.1)) pt" }.joined(separator: ", ")))
            }
        }

        // MARK: find bar baseline with the "no matches" note

        register("align2-overlays-find-field-shares-baseline-with-note") { app, done in
            guard let root = app.window.contentView else { return done(.fail("no window content to open the find bar in")) }
            let bar = app.tab.find
            bar.open(in: root)
            a2After(0.4) {
                bar.noMatches.isHidden = false
                root.layoutSubtreeIfNeeded()
                let f = bar.field, n = bar.noMatches
                let fb = a2Baseline(f), nb = a2Baseline(n)
                let fc = centreFromTop(f), nc = centreFromTop(n)
                bar.noMatches.isHidden = true
                bar.hide()
                guard let fbb = fb, let nbb = nb, let fcc = fc, let ncc = nc else { return done(.fail("find field or note not on screen")) }
                var bad: [String] = []
                if abs(fbb - nbb) > 0.5 { bad.append("baseline field \(a2F(fbb)) pt, note \(a2F(nbb)) pt") }
                if abs(fcc - ncc) > 1 { bad.append("centre field \(a2F(fcc)) pt, note \(a2F(ncc)) pt") }
                done(bad.isEmpty ? .pass("field and note share a baseline (\(a2F(fbb)) pt)") : .fail(bad.joined(separator: "; ")))
            }
        }

        // MARK: toast close button against the title

        register("align2-overlays-toast-close-centred-on-title") { app, done in
            guard let root = app.window.contentView else { return done(.fail("no window content to show a toast in")) }
            let id = "selftest-align2-toast"
            ToastCenter.show(ToastSpec(title: "SelfTest", body: "Alignment check toast body text", sticky: true, id: id))
            a2After(0.6) {
                defer { ToastCenter.dismiss(id: id) }
                guard let t = allViews(app).compactMap({ $0 as? ToastView }).first(where: { $0.spec.id == id }) else {
                    return done(.fail("toast not on screen"))
                }
                _ = root
                let close = t.subviews.compactMap { $0 as? HoverButton }.first
                let title = t.subviews.compactMap { $0 as? NSStackView }.first?.arrangedSubviews.first
                guard let c = close.flatMap({ centreFromTop($0) }), let tt = title.flatMap({ centreFromTop($0) }) else {
                    return done(.fail("toast close button or title not on screen"))
                }
                done(abs(c - tt) <= 1 ? .pass("close button centre \(a2F(c)) pt, title centre \(a2F(tt)) pt")
                                      : .fail("close button centre \(a2F(c)) pt, title centre \(a2F(tt)) pt (\(a2F(c - tt)) pt off)"))
            }
        }

        // MARK: agent chooser back button against the heading

        register("align2-overlays-agent-chooser-back-centred-on-heading") { app, done in
            app.showAgentSettings()
            a2After(0.6) {
                guard let c = AgentChooser.current else { return done(.fail("no agent chooser after the Agent settings action")) }
                // the back button is hidden on step 1; measure its step 2 geometry, then put it back as it was
                let wasHidden = c.back?.isHidden ?? true
                c.back?.isHidden = false
                c.layoutSubtreeIfNeeded()
                let bc = c.back.flatMap { centreFromTop($0) }
                let hc = centreFromTop(c.heading)
                c.back?.isHidden = wasHidden
                c.dismiss()
                guard let b = bc, let h = hc else { return done(.fail("back button or heading not on screen")) }
                done(abs(b - h) <= 1 ? .pass("back button centre \(a2F(b)) pt, heading centre \(a2F(h)) pt")
                                     : .fail("back button centre \(a2F(b)) pt, heading centre \(a2F(h)) pt (\(a2F(b - h)) pt off)"))
            }
        }

        // MARK: language cells: text fits its cell

        register("align2-overlays-language-cell-text-fits") { app, done in
            guard let root = app.window.contentView else { return done(.fail("no window content to show the language picker in")) }
            LanguagePicker.current?.dismiss(animated: false)
            LanguagePicker.show(in: root, app: app)
            a2After(0.6) {
                let cells = a2Tree(root).compactMap { $0 as? LangCell }.filter { centreFromTop($0) != nil }
                var bad: [String] = []
                for (i, cell) in cells.enumerated() {
                    for tf in a2Tree(cell).compactMap({ $0 as? NSTextField }) where !tf.stringValue.isEmpty {
                        guard let fr = a2Frame(tf) else { continue }
                        let need = tf.attributedStringValue.size().width
                        if need > fr.width + 1 { bad.append("cell \(i) \"\(tf.stringValue.prefix(20))\" \(a2F(need)) pt wide in \(a2F(fr.width)) pt") }
                    }
                }
                LanguagePicker.current?.dismiss(animated: false)
                if cells.count < 2 { return done(.fail("\(cells.count) language cells on screen, need 2")) }
                done(bad.isEmpty ? .pass("\(cells.count) language cells: every name and greeting fits its cell")
                                 : .fail(bad.joined(separator: "; ")))
            }
        }
    }

    // MARK: helpers (file-private to this check set)

    fileprivate static func a2After(_ seconds: Double, _ body: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: body)
    }

    fileprivate static func a2F(_ x: CGFloat) -> String { String(format: "%.1f", Double(x)) }

    /// Every visible descendant, depth first.
    fileprivate static func a2Tree(_ v: NSView) -> [NSView] {
        v.subviews.filter { !$0.isHidden }.flatMap { (s: NSView) -> [NSView] in [s] + a2Tree(s) }
    }

    /// The view's frame in window coordinates, or nil when it is not on screen.
    fileprivate static func a2Frame(_ v: NSView) -> NSRect? {
        guard v.window != nil, !v.isHiddenOrHasHiddenAncestor else { return nil }
        return v.convert(v.bounds, to: nil)
    }

    /// A palette row of `height` pt, drawn offscreen at 640 pt wide, unselected.
    fileprivate static func a2PaletteRow(_ item: PaletteItem, height: CGFloat) -> PaletteRow {
        let r = PaletteRow()
        r.frame = NSRect(x: 0, y: 0, width: 640, height: height)
        r.configure(item, selected: false)
        return r
    }

    /// The vertical extent of the ink (pixels drawn, not frames) between x0 and x1, in points from the view's top edge.
    /// The view is drawn into a bitmap at its backing scale, so anti-aliased glyph edges count as ink only above half opacity.
    fileprivate static func a2Ink(_ v: NSView, x0: CGFloat, x1: CGFloat) -> (top: CGFloat, bottom: CGFloat)? {
        guard v.bounds.width > 0, v.bounds.height > 0, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
        v.cacheDisplay(in: v.bounds, to: rep)
        let sx = CGFloat(rep.pixelsWide) / v.bounds.width, sy = CGFloat(rep.pixelsHigh) / v.bounds.height
        let px0 = max(0, Int((x0 * sx).rounded(.down))), px1 = min(rep.pixelsWide, Int((x1 * sx).rounded(.up)))
        var top = -1, bottom = -1
        for py in 0..<rep.pixelsHigh {
            var hit = false
            for px in px0..<max(px0, px1) {
                if let c = rep.colorAt(x: px, y: py), c.alphaComponent > 0.5 { hit = true; break }
            }
            if hit { if top < 0 { top = py }; bottom = py }
        }
        guard top >= 0 else { return nil }
        return (CGFloat(top) / sy, CGFloat(bottom + 1) / sy)
    }

    /// The first baseline of a text field, in window coordinates (y up).
    fileprivate static func a2Baseline(_ v: NSView) -> CGFloat? {
        guard let t = v as? NSTextField, a2Frame(t) != nil else { return nil }
        let off = t.firstBaselineOffsetFromTop
        let y = t.isFlipped ? t.bounds.minY + off : t.bounds.maxY - off
        return t.convert(NSPoint(x: 0, y: y), to: nil).y
    }
}
