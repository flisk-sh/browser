import Cocoa

// Measured alignment checks for the Device Preview bar (DeviceStage in Device.swift): the device pill (icon + title), the
// width and height fields, the x, the zoom readout, and the rotate, user agent, simulator and close buttons. Every number is
// read on screen with view.convert(bounds, to: nil) in the window's own space, never from constraints. Each check turns Device
// mode on the way the overlay checks do, measures, and turns it back off again.
//
//   align2-device-row-shares-centre       pill, width, x, height, zoom and the bar's centre line share one y (1 pt)
//   align2-device-row-shares-baseline     the row's text (pill title, fields, x, zoom) shares one baseline (1 pt)
//   align2-device-pill-content-centred    the pill's icon and title have equal left and right padding (1 pt), no float
//   align2-device-pill-icon-title-centre  the pill's icon, title and box share a centre line (1 pt)
//   align2-device-row-equal-gaps          the gaps between the row's visible glyphs are equal (1 pt)
//   align2-device-buttons-share-centre    rotate, user agent, simulator and close share the bar's centre line (1 pt)
//   align2-device-bar-edge-insets         the row's first glyph and the close icon sit the same distance from the bar edges (1 pt)
//   align2-device-text-not-clipped        every row text fits its frame
//
// Registered by seedAlign2_device(app). Call it from seedChecks() after seedAlign_overlays(app).

// MARK: helpers (file-private)

/// Runs `body` on the device stage with Device mode on, then turns Device mode back off as it was.
fileprivate func a2WithDevice(_ app: App, _ done: @escaping SelfTest.Done, _ body: @escaping (DeviceStage) -> SelfTest.Outcome) {
    let wasOn = app.tab.device.on
    if !wasOn { app.toggleDevice() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
        var verdict = SelfTest.Outcome.fail("device preview not on screen after Device mode was turned on")
        if let s = app.deviceStage {
            s.window?.contentView?.layoutSubtreeIfNeeded()
            verdict = body(s)
        }
        if app.tab.device.on != wasOn { app.toggleDevice() }
        done(verdict)
    }
}

fileprivate func a2Fmt(_ x: CGFloat) -> String { String(format: "%.1f", Double(x)) }

/// A view's frame in window coordinates, or nil when it is not on screen.
fileprivate func a2Rect(_ v: NSView) -> NSRect? {
    guard v.window != nil, !v.isHiddenOrHasHiddenAncestor else { return nil }
    return v.convert(v.bounds, to: nil)
}

/// A view's vertical centre, as a distance from the top edge of its window.
fileprivate func a2Mid(_ v: NSView) -> CGFloat? {
    guard let w = v.window, let r = a2Rect(v) else { return nil }
    return w.frame.height - r.midY
}

/// A view's first text baseline, as a distance from the top edge of its window.
fileprivate func a2Base(_ v: NSView) -> CGFloat? {
    guard let w = v.window, a2Rect(v) != nil else { return nil }
    let off = v.firstBaselineOffsetFromTop
    let y = v.isFlipped ? v.bounds.minY + off : v.bounds.maxY - off
    return w.frame.height - v.convert(NSPoint(x: v.bounds.midX, y: y), to: nil).y
}

/// The visible glyphs of a row item in window coordinates: the drawn text of a text field, or an image-only button's icon.
fileprivate func a2Glyph(_ v: NSView) -> NSRect? {
    guard v.window != nil, !v.isHiddenOrHasHiddenAncestor else { return nil }
    var local = v.bounds
    if let t = v as? NSTextField, !t.stringValue.isEmpty {
        let w = min(t.attributedStringValue.size().width, v.bounds.width)
        let x = t.alignment == .center ? v.bounds.midX - w / 2 : v.bounds.minX
        local = NSRect(x: x, y: v.bounds.minY, width: w, height: v.bounds.height)
    } else if let b = v as? NSButton, let c = b.cell as? NSButtonCell, b.image != nil {
        local = c.imageRect(forBounds: b.bounds)
    }
    return v.convert(local, to: nil)
}

/// The device pill's visible content in window coordinates: its icon and title together.
fileprivate func a2PillGlyph(_ s: DeviceStage) -> NSRect? {
    guard let i = a2Rect(s.pillIcon), let t = a2Rect(s.pillTitle) else { return nil }
    return i.union(t)
}

/// Passes when every value sits within 1 pt of the others; the message names each one.
fileprivate func a2Line(_ what: String, _ items: [(String, CGFloat?)]) -> SelfTest.Outcome {
    let vals = items.compactMap { n, v in v.map { (n, $0) } }
    guard vals.count == items.count else {
        return .fail("\(what): \(items.count - vals.count) item(s) not on screen")
    }
    let lo = vals.map { $0.1 }.min() ?? 0, hi = vals.map { $0.1 }.max() ?? 0
    let text = vals.map { "\($0.0) \(a2Fmt($0.1))" }.joined(separator: ", ")
    return hi - lo <= 1 ? .pass("\(what) \(text) pt, spread \(a2Fmt(hi - lo))")
                        : .fail("\(what) off by \(a2Fmt(hi - lo)) pt: \(text)")
}

/// The row's items in the order they sit on screen: the pill, the width, the x, the height and the zoom readout.
fileprivate func a2RowGlyphs(_ s: DeviceStage) -> [(String, NSRect?)] {
    [("device pill", a2PillGlyph(s)), ("width", a2Glyph(s.wField)), ("x", a2Glyph(s.times)),
     ("height", a2Glyph(s.hField)), ("zoom", a2Glyph(s.zoom))]
}

extension SelfTest {
    static func seedAlign2_device(_ app: App) {
        register("align2-device-row-shares-centre") { app, done in
            a2WithDevice(app, done) { s in
                let items: [(String, CGFloat?)] = [("device pill", a2Mid(s.picker)), ("width", a2Mid(s.wField)), ("x", a2Mid(s.times)),
                                                   ("height", a2Mid(s.hField)), ("zoom", a2Mid(s.zoom)), ("bar", a2Mid(s.barBG))]
                return a2Line("device row on one centre line", items)
            }
        }

        register("align2-device-row-shares-baseline") { app, done in
            a2WithDevice(app, done) { s in
                let items: [(String, CGFloat?)] = [("pill title", a2Base(s.pillTitle)), ("width", a2Base(s.wField)),
                                                   ("x", a2Base(s.times)), ("height", a2Base(s.hField)), ("zoom", a2Base(s.zoom))]
                return a2Line("row text baselines", items)
            }
        }

        register("align2-device-pill-content-centred") { app, done in
            a2WithDevice(app, done) { s in
                guard let box = a2Rect(s.picker), let g = a2PillGlyph(s) else { return .fail("device pill not on screen") }
                let left = g.minX - box.minX, right = box.maxX - g.maxX
                let pad = a2Fmt(left) + " / " + a2Fmt(right)
                if abs(left - right) > 1 { return .fail("device pill content not centred: padding left / right \(pad) pt") }
                if max(left, right) > 12 { return .fail("device pill content floats in its box: padding left / right \(pad) pt, expected 12 or less") }
                return .pass("device pill content centred, padding left / right \(pad) pt")
            }
        }

        register("align2-device-pill-icon-title-centre") { app, done in
            a2WithDevice(app, done) { s in
                a2Line("device pill icon, title and box", [("icon", a2Mid(s.pillIcon)), ("title", a2Mid(s.pillTitle)), ("box", a2Mid(s.picker))])
            }
        }

        register("align2-device-row-equal-gaps") { app, done in
            a2WithDevice(app, done) { s in
                let glyphs = a2RowGlyphs(s).map { ($0.0, $0.1) }
                guard glyphs.allSatisfy({ $0.1 != nil }) else { return .fail("row glyphs not all on screen") }
                let rs: [(String, NSRect)] = glyphs.map { ($0.0, $0.1!) }
                let gaps = zip(rs, rs.dropFirst()).map { a, b in (a.0 + " to " + b.0, b.1.minX - a.1.maxX) }
                let lo = gaps.map { $0.1 }.min() ?? 0, hi = gaps.map { $0.1 }.max() ?? 0
                let text = gaps.map { "\($0.0) \(a2Fmt($0.1))" }.joined(separator: ", ")
                return hi - lo <= 1 ? .pass("row gaps equal: \(text) pt") : .fail("row gaps differ by \(a2Fmt(hi - lo)) pt: \(text)")
            }
        }

        register("align2-device-buttons-share-centre") { app, done in
            a2WithDevice(app, done) { s in
                let items: [(String, CGFloat?)] = [("rotate", a2Mid(s.rotate)), ("user agent", a2Mid(s.ua)),
                                                   ("simulator", a2Mid(s.sim)), ("close", a2Mid(s.close)), ("bar", a2Mid(s.barBG))]
                return a2Line("device buttons on one centre line", items)
            }
        }

        register("align2-device-bar-edge-insets") { app, done in
            a2WithDevice(app, done) { s in
                guard let first = a2PillGlyph(s), let close = a2Glyph(s.close), let bar = a2Rect(s.barBG) else {
                    return .fail("bar, pill or close button not on screen")
                }
                let left = first.minX - bar.minX, right = bar.maxX - close.maxX
                let text = "left \(a2Fmt(left)) pt, right \(a2Fmt(right)) pt"
                return abs(left - right) <= 1 ? .pass("bar edge insets equal, \(text)") : .fail("bar edge insets differ, \(text)")
            }
        }

        register("align2-device-text-not-clipped") { app, done in
            a2WithDevice(app, done) { s in
                var bad: [String] = []
                for t in [s.pillTitle, s.wField, s.hField, s.times, s.zoom] where !t.stringValue.isEmpty {
                    let need = t.attributedStringValue.size()
                    if need.width > t.bounds.width + 0.5 || need.height > t.bounds.height + 0.5 {
                        bad.append("\"\(t.stringValue)\" needs \(a2Fmt(need.width))x\(a2Fmt(need.height)) in \(a2Fmt(t.bounds.width))x\(a2Fmt(t.bounds.height))")
                    }
                }
                return bad.isEmpty ? .pass("row text fits its frames") : .fail("row text clipped: " + bad.joined(separator: "; "))
            }
        }
    }
}
