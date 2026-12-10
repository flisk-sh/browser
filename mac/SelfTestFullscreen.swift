import Cocoa
import WebKit

// Self-test for the HTML Fullscreen API in tabs (docs/adr/0001-element-fullscreen.md). A video player such as YouTube's
// only offers its fullscreen button when document.fullscreenEnabled is true, which WKWebView keeps false unless the
// configuration turns it on. The check loads a local fixture into a new tab and reads that flag from the page, and from an
// iframe with allowfullscreen (how embedded players arrive). It does not enter fullscreen: that needs a user gesture and
// would take over the screen during the run.
// Wiring: seedChecks() in SelfTest.swift calls `seedFullscreen(app)`.
extension SelfTest {
    private static let fullscreenFixture = """
    <!doctype html><html><head><meta charset=utf-8><title>Fullscreen fixture</title></head><body>
    <video id="v" width="320" height="180"></video>
    <iframe id="f" allowfullscreen srcdoc="<p>player</p>"></iframe>
    </body></html>
    """

    static func seedFullscreen(_ app: App) {
        register("fullscreen-api-enabled-in-tab") { app, done in
            app.addTab(url: nil)
            let t = app.tab
            t.web.loadHTMLString(fullscreenFixture, baseURL: URL(string: "https://fixture.test/"))
            expect(within: 5, { !t.web.isLoading && t.web.title == "Fullscreen fixture" }, pass: "loaded", fail: "fixture page did not load") { o in
                guard case .pass = o else { return done(o) }
                let js = "[document.fullscreenEnabled === true, document.getElementById('f').contentDocument.fullscreenEnabled === true].join(',')"
                t.web.evaluateJavaScript(js) { r, e in
                    let got = (r as? String) ?? "error: \(e?.localizedDescription ?? "no result")"
                    done(got == "true,true" ? .pass("page and iframe report fullscreenEnabled")
                                            : .fail("fullscreenEnabled page,iframe = \(got)"))
                }
            }
        }
    }
}
