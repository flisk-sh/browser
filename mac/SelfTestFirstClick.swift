import Cocoa

// A click on a window that is not key must reach the control, not only bring the window forward. AppKit asks the view
// under the pointer `acceptsFirstMouse(for:)`; a custom NSView answers false by default, which is how a row, a tile or a
// chip can look dead the first time you click it after working in another app. This walks the window and the open popovers
// and fails for every clickable view that answers false.
extension SelfTest {
    static func isClickable(_ v: NSView) -> Bool {
        v is Surface && (v as! Surface).passthrough == false && (v is Pressable || v is HoverButton)
            || v is SplitHalf || v is PinTile || v is RowCell || v is PinGridView || v is HoverButton || v is NSTableView || v is NavField
    }

    static func seedFirstClick(_ app: App) {
        register("first-click-reaches-every-clickable-view") { app, done in
            var bad: [String] = []
            var seen = 0
            for v in allViews(app) where isClickable(v) {
                seen += 1
                if !v.acceptsFirstMouse(for: nil) { bad.append(String(describing: type(of: v)) + " \"" + (v.accessibilityLabel() ?? "") + "\"") }
            }
            done(seen > 5 && bad.isEmpty ? .pass("\(seen) clickable views take the first click")
                                          : .fail(seen <= 5 ? "only \(seen) clickable views found" : "views that eat the first click: \(Set(bad).sorted().joined(separator: ", "))"))
        }

        register("first-click-activates-popover-controls") { app, done in
            app.plus.reload()
            app.plus.show(relativeTo: app.plusBtn.bounds, of: app.plusBtn, preferredEdge: .maxY)
            expect(within: 2, { app.plus.isShown }, pass: "quick panel open", fail: "quick panel did not open") { o in
                guard case .pass = o, let root = app.plus.contentViewController?.view else { return done(o) }
                func walk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(walk) }
                let clickable = walk(root).filter { isClickable($0) || $0 is Pressable }
                let bad = clickable.filter { !$0.acceptsFirstMouse(for: nil) }.map { String(describing: type(of: $0)) }
                app.plus.performClose(nil)
                done(!clickable.isEmpty && bad.isEmpty ? .pass("\(clickable.count) controls in the quick panel take the first click")
                                                         : .fail(clickable.isEmpty ? "no clickable controls found in the panel" : "eat the first click: \(Set(bad).sorted().joined(separator: ", "))"))
            }
        }
    }
}
