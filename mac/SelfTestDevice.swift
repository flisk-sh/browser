import WebKit

// The device preview gives a page what the phone's browser gives it, and a wrong menu path never ends the app (docs/adr/0004).
extension SelfTest {
    static func seedDevice(_ app: App) {
        register("device-page-without-browser-bars") { _, done in
            let want: [(String, CGSize, CGSize)] = [("iphone15", CGSize(width: 393, height: 659), CGSize(width: 734, height: 343)),
                                                    ("iphone-max", CGSize(width: 430, height: 739), CGSize(width: 814, height: 380))]
            for (id, up, side) in want {
                guard let p = DeviceCatalog.named(id) else { return done(.fail("no preset \(id)")) }
                if p.page(landscape: false) != up { return done(.fail("\(id) page is \(p.page(landscape: false)), expected \(up)")) }
                if p.page(landscape: true) != side { return done(.fail("\(id) in landscape is \(p.page(landscape: true)), expected \(side)")) }
            }
            done(.pass("an iPhone page is as high as Safari leaves it"))
        }

        register("device-page-measures-itself") { app, done in
            let t = app.tab, before = t.device.preset?.id
            app.setDevice("iphone15")
            var size = ""
            func ask() { t.web.evaluateJavaScript("innerWidth + 'x' + innerHeight") { v, _ in size = v as? String ?? "" } }
            expect(within: 6, { ask(); return size == "393x659" }, pass: "the page sees 393x659", fail: "the page does not see 393x659") { o in
                if let id = before { app.setDevice(id) } else { app.exitDevice(t) }
                done(o)
            }
        }

        register("agent-menu-path-of-a-menu") { app, done in
            guard let title = NSApp.mainMenu?.items.first(where: { $0.hasSubmenu && !$0.title.isEmpty })?.title else { return done(.fail("no main menu")) }
            AgentControl.menuItem(["path": title], app) { r in
                done(r["ok"] as? Bool == true ? .fail("a menu was performed as if it were an item") : .pass("\"\(title)\" is refused, the app goes on"))
            }
        }
    }
}
