import Cocoa
import WebKit

// Press checks for the page toolbar: its buttons (PageToolbar in Chrome.swift), the usage popover's Refresh (Status.swift),
// the find bar (Find.swift) and the downloads popover (Downloads.swift). Each check presses the control the way a user does
// (accessibilityPerformPress on the button, a focus click on the address field, the find action from the menu), waits with
// expect, asserts a visible effect, and puts the state back before it calls done.
//
// Skipped ids (SelfTest.swift already has an equivalent check):
//   usage-chip            -> usage-chip-opens-breakdown (the chip's onClick is toggleUsage, the same call that check makes)
//   toolbar-private-badge -> private-badge-is-a-label-not-a-button (the badge is a label, not a control)
//
// Downloads: Clear finished, Cancel and Show in Finder exist only on a download row. The three download checks make their
// row from a loopback attachment (SelfTestServer.swift), so the row comes from the real WKWebView download path.

extension SelfTest {

    // MARK: helpers

    /// The view when it is on screen, else nil.
    private static func tbOnScreen(_ v: NSView?) -> NSView? {
        guard let v = v, v.window != nil, !v.isHiddenOrHasHiddenAncestor else { return nil }
        return v
    }

    /// `root` and every view under it, depth first.
    private static func tbSubtree(_ root: NSView?) -> [NSView] {
        func walk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(walk) }
        return root.map(walk) ?? []
    }

    /// The button under `root` whose accessibility label is `label`.
    private static func tbButton(_ root: NSView?, label: String) -> HoverButton? {
        tbSubtree(root).compactMap { $0 as? HoverButton }.first { $0.accessibilityLabel() == label }
    }

    /// Presses a control the way VoiceOver and the keyboard do.
    private static func tbPress(_ v: NSView) { _ = v.accessibilityPerformPress() }

    private static func tbDownloadButton(_ label: String) -> HoverButton? {
        tbButton(DownloadsPopover.shared.contentViewController?.view, label: label)
    }

    private static func tbFindField(_ bar: FindBar) -> NSTextField? {
        tbSubtree(bar).compactMap { $0 as? NSTextField }.first { $0.placeholderString == L("find.placeholder") }
    }

    private static func tbChatFocused(_ app: App) -> Bool {
        guard let w = app.chat.web, let r = app.window.firstResponder as? NSView else { return false }
        return r.isDescendant(of: w)
    }

    /// Opens the downloads popover from its toolbar button, then runs `body` once it is shown.
    private static func tbWithDownloads(_ app: App, _ done: @escaping Done, _ body: @escaping () -> Void) {
        guard let b = tbOnScreen(app.toolbar.downloads) else { return done(.fail("Downloads button not on screen")) }
        tbPress(b)
        expect(within: 2, { DownloadsPopover.shared.isShown }, pass: "downloads popover shown", fail: "Downloads popover did not open") { o in
            guard case .pass = o else { return done(o) }
            body()
        }
    }

    /// Adds back-forward history to the current tab with a fragment push, then waits until Back is enabled.
    private static func tbPushHistory(_ app: App, _ tag: String, _ done: @escaping (Outcome) -> Void) {
        let web = app.tab.web
        web.evaluateJavaScript("history.pushState(null, '', location.href.split('#')[0] + '#\(tag)')") { _, err in
            if let err = err { return done(.fail("could not add a history entry: \(err.localizedDescription)")) }
            expect(within: 3, { web.canGoBack }, pass: "history has a step back", fail: "no step back after a history entry was added", done)
        }
    }

    /// Find in page: puts a marker span on the page, presses Next or Previous, and asserts the marker is selected.
    private static func tbFindStep(_ app: App, label: String, marker: String, _ done: @escaping Done) {
        app.showFind()
        let bar = app.tab.find, web = app.tab.web
        guard bar.isShown, let field = tbFindField(bar), let b = tbButton(bar, label: label) else {
            if bar.isShown { bar.hide() }
            return done(.fail("find bar or '\(label)' button not on screen"))
        }
        let add = "(function(){var s=document.createElement('span');s.id='\(marker)';s.textContent='\(marker)';"
            + "document.body.appendChild(s);window.getSelection().removeAllRanges();return true})()"
        web.evaluateJavaScript(add) { _, err in
            if let err = err {
                bar.hide()
                return done(.fail("page did not take the test text: \(err.localizedDescription)"))
            }
            field.stringValue = marker
            tbPress(b)
            var selected = "", asking = false
            expect(within: 4, {
                if !asking {
                    asking = true
                    web.evaluateJavaScript("window.getSelection().toString()") { r, _ in
                        selected = (r as? String) ?? ""
                        asking = false
                    }
                }
                return selected == marker
            }, pass: "'\(label)' selected the match on the page", fail: "'\(label)' did not select the match on the page") { o in
                bar.hide()
                web.evaluateJavaScript("document.getElementById('\(marker)')?.remove()", completionHandler: nil)
                done(o)
            }
        }
    }

    // MARK: checks

    static func seedPress_toolbar(_ app: App) {

        register("toolbar-sidebar-toggle") { app, done in
            let btn = app.sideShown ? app.toolbar.sideToggle : app.toolbar.toggle
            guard let b = tbOnScreen(btn) else { return done(.fail("sidebar toggle not on screen")) }
            let before = app.sideShown
            tbPress(b)
            expect(within: 2, { app.sideShown != before },
                   pass: "sidebar \(before ? "hidden" : "shown")",
                   fail: "sidebar did not change") { o in
                if app.sideShown != before { tbPress(b) }   // put the sidebar back as it was
                done(o)
            }
        }

        register("toolbar-back") { app, done in
            guard let b = tbOnScreen(app.toolbar.back) else { return done(.fail("Back button not on screen")) }
            tbPushHistory(app, "selftest-back") { o in
                guard case .pass = o else { return done(o) }
                tbPress(b)
                expect(within: 3, { app.tab.web.url?.fragment != "selftest-back" },
                       pass: "Back moved the page off #selftest-back",
                       fail: "Back did not move the page (still on #selftest-back)", done)
            }
        }

        register("toolbar-forward") { app, done in
            guard let f = tbOnScreen(app.toolbar.forward), let b = tbOnScreen(app.toolbar.back) else {
                return done(.fail("Forward or Back button not on screen"))
            }
            tbPushHistory(app, "selftest-fwd") { o in
                guard case .pass = o else { return done(o) }
                tbPress(b)   // step back first so Forward has a page to return to
                expect(within: 3, { app.toolbar.forward.isEnabled && app.tab.web.url?.fragment != "selftest-fwd" },
                       pass: "Forward enabled after going back", fail: "Forward stayed disabled after going back") { o2 in
                    guard case .pass = o2 else { return done(o2) }
                    tbPress(f)
                    expect(within: 3, { app.tab.web.url?.fragment == "selftest-fwd" },
                           pass: "Forward returned to #selftest-fwd",
                           fail: "Forward did not return to #selftest-fwd", done)
                }
            }
        }

        register("toolbar-reuses-reload-and-stop-images-across-loads") { _, done in
            guard let server = SelfTestFileServer() else { return done(.fail("Could not start toolbar fixture")) }
            let toolbar = PageToolbar(url: URLField(frame: .zero))
            let first = WKWebView(frame: .zero)
            let second = WKWebView(frame: .zero)
            let finish: Done = { outcome in
                first.stopLoading()
                server.stop()
                done(outcome)
            }
            guard let reloadImage = toolbar.reload.image else { return finish(.fail("Initial reload image is missing")) }
            func hasLabel(_ key: String) -> Bool {
                toolbar.reload.toolTip == L(key) && toolbar.reload.accessibilityLabel() == L(key)
            }
            toolbar.bind(to: first)
            first.load(URLRequest(url: server.url("/toolbar-loading")))
            expect(within: 3, { first.isLoading && hasLabel("tip.stop") },
                   pass: "First navigation shows Stop", fail: "Loading did not show Stop") { outcome in
                guard case .pass = outcome else { return finish(outcome) }
                guard let stopImage = toolbar.reload.image, stopImage !== reloadImage else {
                    return finish(.fail("Loading did not swap the image"))
                }
                toolbar.reload.toolTip = nil
                toolbar.reload.setAccessibilityLabel(nil)
                NotificationCenter.default.post(name: Localizer.didChange, object: nil)
                guard hasLabel("tip.stop") else { return finish(.fail("Localization did not restore the Stop label")) }
                toolbar.bind(to: second)
                guard toolbar.reload.image === reloadImage, hasLabel("tip.reload") else {
                    return finish(.fail("Idle tab did not restore the Reload image and label"))
                }
                toolbar.bind(to: first)
                guard toolbar.reload.image === stopImage, hasLabel("tip.stop") else {
                    return finish(.fail("Loading tab did not reuse the Stop image"))
                }
                first.stopLoading()
                expect(within: 3, { !first.isLoading && toolbar.reload.image === reloadImage && hasLabel("tip.reload") },
                       pass: "Stopping reused the Reload image", fail: "Stopping did not restore Reload") { stopped in
                    guard case .pass = stopped else { return finish(stopped) }
                    first.load(URLRequest(url: server.url("/toolbar-loading")))
                    expect(within: 3, { first.isLoading && toolbar.reload.image === stopImage && hasLabel("tip.stop") },
                           pass: "Next navigation reused the Stop image", fail: "Next navigation did not reuse Stop", finish)
                }
            }
        }

        register("toolbar-restores-history-buttons-across-tabs") { _, done in
            guard let server = SelfTestFileServer() else { return done(.fail("Could not start toolbar fixture")) }
            let toolbar = PageToolbar(url: URLField(frame: .zero))
            let history = WKWebView(frame: .zero)
            let empty = WKWebView(frame: .zero)
            let finish: Done = { outcome in
                history.stopLoading()
                server.stop()
                done(outcome)
            }
            toolbar.bind(to: history)
            history.load(URLRequest(url: server.url("/toolbar-page")))
            expect(within: 3, { history.title == "Toolbar fixture" && !history.isLoading },
                   pass: "Fixture loaded", fail: "History fixture did not load") { outcome in
                guard case .pass = outcome else { return finish(outcome) }
                history.evaluateJavaScript("history.pushState(null, '', '#second')") { _, error in
                    guard error == nil else { return finish(.fail("Could not add fixture history")) }
                    expect(within: 3, { toolbar.back.isEnabled && !toolbar.forward.isEnabled },
                           pass: "Back enabled", fail: "History did not enable Back") { back in
                        guard case .pass = back else { return finish(back) }
                        toolbar.bind(to: empty)
                        guard !toolbar.back.isEnabled, !toolbar.forward.isEnabled else {
                            return finish(.fail("Empty tab inherited history buttons"))
                        }
                        toolbar.bind(to: history)
                        guard toolbar.back.isEnabled, !toolbar.forward.isEnabled else {
                            return finish(.fail("Switching back did not restore Back"))
                        }
                        history.goBack()
                        expect(within: 3, { !toolbar.back.isEnabled && toolbar.forward.isEnabled },
                               pass: "Forward enabled", fail: "Going back did not enable Forward") { forward in
                            guard case .pass = forward else { return finish(forward) }
                            toolbar.bind(to: empty)
                            guard !toolbar.back.isEnabled, !toolbar.forward.isEnabled else {
                                return finish(.fail("Empty tab inherited Forward"))
                            }
                            toolbar.bind(to: history)
                            guard !toolbar.back.isEnabled, toolbar.forward.isEnabled else {
                                return finish(.fail("Switching back did not restore Forward"))
                            }
                            finish(.pass("Back and Forward followed the selected tab"))
                        }
                    }
                }
            }
        }

        register("toolbar-reload-stop") { app, done in
            guard let r = tbOnScreen(app.toolbar.reload) else { return done(.fail("Reload/Stop button not on screen")) }
            let tab = app.tab
            if tab.web.isLoading {
                tbPress(r)
                expect(within: 3, { !tab.web.isLoading }, pass: "Stop ended the load", fail: "page kept loading after Stop", done)
            } else {
                let before = tab.loadID
                tbPress(r)
                expect(within: 3, { tab.loadID > before || tab.web.isLoading },
                       pass: "Reload started a load (\(before) -> \(tab.loadID))",
                       fail: "Reload started no load", done)
            }
        }

        register("toolbar-chat-pill") { app, done in
            guard let c = tbOnScreen(app.toolbar.chat) else { return done(.fail("Chat pill not on screen")) }
            let before = app.visibleChat
            tbPress(c)
            // with the chat pane open, the same press moves focus into it instead of closing it
            expect(within: 2, { app.visibleChat != before || tbChatFocused(app) },
                   pass: "chat pane \(before ? "was open and took focus" : "opened")",
                   fail: "chat pill did nothing") { o in
                if app.visibleChat != before { app.setPane(.chat, on: before) }   // put the pane back as it was
                done(o)
            }
        }

        register("toolbar-device") { app, done in
            guard let d = tbOnScreen(app.toolbar.device) else { return done(.fail("Device preview button not on screen")) }
            let t = app.tab
            let before = t.device.on
            tbPress(d)
            expect(within: 2, { t.device.on != before },
                   pass: "device preview \(before ? "turned off" : "turned on")",
                   fail: "device preview did not change") { o in
                if app.tab === t, t.device.on != before { app.toggleDevice() }   // put the preview back as it was
                done(o)
            }
        }

        register("toolbar-url-field") { app, done in
            let f = app.bar
            guard f.window != nil, !f.isHiddenOrHasHiddenAncestor, let w = app.window else {
                return done(.fail("address field not on screen"))
            }
            w.makeFirstResponder(f)   // what a click on the field does: it becomes first responder and starts editing
            expect(within: 2, { f.currentEditor() != nil },
                   pass: "address field is editing",
                   fail: "address field did not start editing") { o in
                w.makeFirstResponder(app.tab.web)   // leave the field as it was
                done(o)
            }
        }

        register("toolbar-tools") { app, done in
            guard let b = tbOnScreen(app.toolbar.tools) else { return done(.fail("Tools button not on screen")) }
            tbPress(b)
            expect(within: 2, { app.toolsPop.isShown }, pass: "Tools popover shown", fail: "Tools popover did not open") { o in
                app.toolsPop.performClose(nil)
                done(o)
            }
        }

        register("toolbar-downloads") { app, done in
            let btn = app.sideShown ? app.toolbar.sideDownloads : app.toolbar.downloads
            guard let b = tbOnScreen(btn) else { return done(.fail("Downloads button not on screen")) }
            tbPress(b)
            expect(within: 2, { DownloadsPopover.shared.isShown }, pass: "downloads popover shown", fail: "Downloads popover did not open") { o in
                DownloadsPopover.shared.performClose(nil)
                done(o)
            }
        }

        // usage chip: its press is the toggle that register("usage-chip-opens-breakdown") covers (skipped here)

        register("usage-popover-refresh") { app, done in
            guard let chip = app.statusBar.chips["usage"], tbOnScreen(chip) != nil else {
                return done(.fail("usage chip not on screen"))
            }
            app.toggleUsage()
            expect(within: 2, { app.usagePop.isShown }, pass: "usage popover shown", fail: "usage popover did not open") { o in
                let pop = app.usagePop
                guard case .pass = o else { return done(o) }
                guard let r = tbButton(pop.contentViewController?.view, label: L("tip.refresh")) else {
                    pop.performClose(nil)
                    return done(.fail("Refresh button not on the usage popover"))
                }
                app.usage = nil   // Refresh must read the counts again
                tbPress(r)
                expect(within: 3, { app.usage != nil },
                       pass: "Refresh re-read today's counts",
                       fail: "Refresh left the counts unread") { o2 in
                    pop.performClose(nil)
                    done(o2)
                }
            }
        }

        register("find-field") { app, done in
            app.showFind()
            let bar = app.tab.find
            guard bar.isShown, let field = tbFindField(bar) else {
                if bar.isShown { bar.hide() }
                return done(.fail("find field not on screen after Cmd+F"))
            }
            app.window.makeFirstResponder(field)
            expect(within: 2, { field.currentEditor() != nil },
                   pass: "find field took focus",
                   fail: "find field did not take focus") { o in
                bar.hide()
                done(o)
            }
        }

        register("find-close") { app, done in
            app.showFind()
            let bar = app.tab.find
            guard bar.isShown, let c = tbButton(bar, label: L("find.close")) else {
                if bar.isShown { bar.hide() }
                return done(.fail("Close find button not on screen"))
            }
            tbPress(c)
            expect(within: 2, { !bar.isShown }, pass: "find bar closed", fail: "find bar still open after Close") { o in
                if bar.isShown { bar.hide() }
                done(o)
            }
        }

        register("find-next") { app, done in
            tbFindStep(app, label: L("find.next"), marker: "selftest-find-next", done)
        }

        register("find-prev") { app, done in
            tbFindStep(app, label: L("find.prev"), marker: "selftest-find-prev", done)
        }

        // downloads popover: these need a download row (see the header)

        // Each check downloads a real attachment from the loopback fixture server (SelfTestServer.swift), so the rows are
        // the ones WKWebView's download path makes. The row and its file are removed when the check ends.

        register("downloads-show-finder") { app, done in
            withFixtureDownload(app, slow: false, state: .done, done) { row, finish in
                tbWithDownloads(app, finish) {
                    let pop = DownloadsPopover.shared
                    guard let s = tbDownloadButton(L("tip.download_show")) else {
                        pop.performClose(nil)
                        return finish(.fail("finished download row has no Show in Finder button"))
                    }
                    // The test seam records the reveal call; the real reveal still runs.
                    let real = FinderReveal.show
                    var revealed: [URL] = []
                    FinderReveal.show = { urls in revealed += urls; real(urls) }
                    let restore = { FinderReveal.show = real; NSApp.activate(ignoringOtherApps: true); pop.performClose(nil) }
                    tbPress(s)
                    let file = row.destination
                    // Asserted through the seam, not through Finder coming forward: with the screen locked, loginwindow
                    // stays in front and Finder never can, so the front-app check would fail for a reason that is not the app's.
                    expect(within: 2, { file != nil && revealed.contains(file!) },
                           pass: "Show in Finder asked the system to reveal the downloaded file",
                           fail: "Show in Finder did not reveal the downloaded file") { o in
                        restore()
                        finish(o)
                    }
                }
            }
        }

        register("downloads-clear") { app, done in
            withFixtureDownload(app, slow: false, state: .done, done) { row, finish in
                tbWithDownloads(app, finish) {
                    let pop = DownloadsPopover.shared
                    guard let c = tbDownloadButton(L("tip.download_clear")) else {
                        pop.performClose(nil)
                        return finish(.fail("finished download row has no Clear finished button"))
                    }
                    guard c.isEnabled else {
                        pop.performClose(nil)
                        return finish(.fail("Clear finished is disabled with a finished download in the list"))
                    }
                    tbPress(c)
                    expect(within: 2, { !DownloadManager.shared.items.contains { $0 === row } },
                           pass: "finished download was removed from the list",
                           fail: "download row still listed after Clear finished") { o in
                        pop.performClose(nil)
                        finish(o)
                    }
                }
            }
        }

        register("downloads-cancel") { app, done in
            withFixtureDownload(app, slow: true, state: .running, done) { row, finish in
                tbWithDownloads(app, finish) {
                    let pop = DownloadsPopover.shared
                    guard let c = tbDownloadButton(L("tip.download_cancel")) else {
                        pop.performClose(nil)
                        return finish(.fail("running download row has no Cancel button"))
                    }
                    // Cancel a transfer that is under way: wait until WebKit has the response and picked the file (body flowing).
                    expect(within: 8, { row.destination != nil },
                           pass: "download is transferring",
                           fail: "download never started transferring (fraction \(row.fraction), destination \(String(describing: row.destination)))") { started in
                        guard case .pass = started else { pop.performClose(nil); return finish(started) }
                        tbPress(c)
                        expect(within: 4, { row.state == .canceled },
                               pass: "running download moved to canceled",
                               fail: "download still \(row.state) after Cancel (fraction \(row.fraction))") { o in
                            pop.performClose(nil)
                            finish(o)
                        }
                    }
                }
            }
        }
    }
}
