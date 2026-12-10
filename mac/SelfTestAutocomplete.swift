import Cocoa

// Self-test for address bar autocomplete (Autocomplete.swift, docs/adr/0002-address-bar-autocomplete.md).
// The ranking checks call the pure functions. The bar check types into the real field editor with a fixed history
// (Autocomplete.testVisits), so the run does not depend on the person's own visits, and never presses Return (no network).
// Wiring: seedChecks() in SelfTest.swift calls `seedAutocomplete(app)`.
extension SelfTest {
    private static let acVisits = [
        Autocomplete.Visit(url: "https://www.youtube.com/watch?v=abc", count: 5, last: 20),
        Autocomplete.Visit(url: "https://www.youtube.com/", count: 2, last: 10),
        Autocomplete.Visit(url: "https://yoga.test/classes", count: 1, last: 30),
        Autocomplete.Visit(url: "https://github.com/flisk-sh/browser", count: 3, last: 5),
    ]

    static func seedAutocomplete(_ app: App) {
        register("autocomplete-reads-visit-log") { _, done in
            let log = """
            {"ts":1,"url":"https://www.youtube.com/watch?v=abc#t=5","status":200}
            {"ts":2,"url":"https://www.youtube.com/watch?v=abc","status":200}
            {"ts":3,"url":"https://search.flisk.si/?q=yo","status":200}
            {"ts":4,"url":"https://broken.test/","status":500}
            {"ts":5,"url":"https://down.test/","status":200,"error":"offline"}
            {"ts":6,"url":"file:///etc/hosts","status":200}
            not json
            """
            let v = Autocomplete.visits(fromLog: log)
            let want = [Autocomplete.Visit(url: "https://www.youtube.com/watch?v=abc", count: 2, last: 2)]
            done(v == want ? .pass("one visit, fragment dropped, search/error/file rows skipped") : .fail("got \(v)"))
        }
        register("autocomplete-inline-completes-host") { _, done in
            let cases: [(String, [Autocomplete.Visit], String?)] = [
                ("yo", acVisits, "youtube.com"),            // most visited host beats the newer yoga.test
                ("Yo", acVisits, "Youtube.com"),            // the typed characters keep their case
                ("yog", acVisits, "yoga.test"),
                ("github.com/fl", acVisits, "github.com/flisk-sh/browser"),
                ("yo", [], "youtube.com"),                  // empty history: the built-in list
                ("youtube.com", acVisits, nil),             // nothing left to complete
                ("yo tube", acVisits, nil),                 // a space means a search
                ("zzqx", acVisits, nil),
            ]
            for (q, v, want) in cases {
                let got = Autocomplete.inline(q, visits: v)
                if got != want { return done(.fail("inline(\(q)) = \(got ?? "nil"), want \(want ?? "nil")")) }
            }
            done(.pass("\(cases.count) cases"))
        }
        register("autocomplete-suggest-rows") { _, done in
            let s = Autocomplete.suggest(typed: "yo", field: "youtube.com", visits: acVisits)
            let texts = s.map(\.text), kinds = s.map(\.kind)
            guard s.first?.kind == .url, s.first?.url.absoluteString == "https://youtube.com" else { return done(.fail("row 0 \(String(describing: s.first))")) }
            guard texts.contains("youtube.com/watch?v=abc"), texts.contains("yoga.test/classes") else { return done(.fail("history missing: \(texts)")) }
            guard kinds.last == .search, texts.last == "yo", Set(texts.map { $0.lowercased() }).count == texts.count else { return done(.fail("search row or duplicates: \(texts)")) }
            let q = Autocomplete.suggest(typed: "how to cook", field: "how to cook", visits: acVisits)
            guard q.first?.kind == .search, q.filter({ $0.kind == .search }).count == 1 else { return done(.fail("plain query rows: \(q.map(\.text))")) }
            done(.pass(texts.joined(separator: " | ")))
        }
        register("autocomplete-bar-completes-and-lists") { app, done in
            Autocomplete.testVisits = acVisits
            func finish(_ o: Outcome) { app.suggestions.hide(); app.window.makeFirstResponder(app.tab.web); Autocomplete.testVisits = nil; done(o) }
            app.window.makeFirstResponder(app.bar)
            guard let ed = app.bar.currentEditor() as? NSTextView else { return finish(.fail("bar has no field editor")) }
            ed.selectAll(nil); ed.insertText("y", replacementRange: ed.selectedRange()); ed.insertText("o", replacementRange: ed.selectedRange())
            guard ed.string == "youtube.com", ed.selectedRange() == NSRange(location: 2, length: 9) else {
                return finish(.fail("field \(ed.string) sel \(ed.selectedRange())")) }
            guard app.suggestions.isOpen, app.suggestions.superview === app.window.contentView, app.suggestions.items.first?.text == "youtube.com" else {
                return finish(.fail("list open=\(app.suggestions.isOpen) rows=\(app.suggestions.items.map(\.text))")) }
            _ = app.control(app.bar, textView: ed, doCommandBy: #selector(NSResponder.moveDown(_:)))
            guard app.suggestions.sel == 1 else { return finish(.fail("Down did not move the selection")) }
            ed.deleteBackward(nil)   // removes the selected completion; must not complete again
            guard ed.string == "yo" else { return finish(.fail("after Delete field is \(ed.string)")) }
            ed.insertText("u", replacementRange: ed.selectedRange())
            guard ed.string == "youtube.com" else { return finish(.fail("typing on did not complete again: \(ed.string)")) }
            _ = app.control(app.bar, textView: ed, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
            guard ed.string == "you", !app.suggestions.isOpen else { return finish(.fail("Esc left \(ed.string), open=\(app.suggestions.isOpen)")) }
            finish(.pass("yo -> youtube.com, list under the bar, Down, Delete, Esc"))
        }
    }
}
