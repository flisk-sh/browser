import Cocoa

// Address bar autocomplete (docs/adr/0002-address-bar-autocomplete.md).
// Local only: suggestions come from the visit log (stats.jsonl) and a short built-in list of well-known sites.
// Nothing typed leaves the machine before Return. The ranking below is pure; App wires it to the bar at the end of the file.
enum Autocomplete {
    struct Visit: Equatable { var url: String; var count: Int; var last: Int }
    struct Suggestion: Equatable {
        enum Kind { case url, history, site, search }
        var kind: Kind, text: String, url: URL
    }

    /// Offered when history has nothing better, so a fresh profile still completes "yo" to youtube.com. Data only, never fetched.
    static let topSites = ["youtube.com", "google.com", "github.com", "wikipedia.org", "reddit.com", "x.com", "amazon.com",
                           "facebook.com", "instagram.com", "linkedin.com", "netflix.com", "news.ycombinator.com", "stackoverflow.com",
                           "chatgpt.com", "claude.ai", "apple.com", "twitch.tv", "mail.google.com", "maps.google.com", "docs.google.com",
                           "notion.so", "figma.com", "npmjs.com", "bsky.app", "discord.com", "spotify.com", "yahoo.com", "bing.com"]
    /// Set by the self-test so a run does not depend on the person's history.
    static var testVisits: [Visit]?

    /// "https://www.youtube.com/watch?v=1" -> "youtube.com/watch?v=1": the form a person types and reads.
    static func bare(_ url: String) -> String {
        var s = Substring(url)
        if s.hasPrefix("https://") { s = s.dropFirst(8) } else if s.hasPrefix("http://") { s = s.dropFirst(7) }
        if s.hasPrefix("www.") { s = s.dropFirst(4) }
        if s.hasSuffix("/"), s.firstIndex(of: "/") == s.index(before: s.endIndex) { s = s.dropLast() }
        return String(s)
    }
    static func host(_ bare: String) -> String { String(bare.prefix { $0 != "/" && $0 != "?" && $0 != "#" }) }

    /// Visits from stats.jsonl lines: successful http(s) loads, one entry per address (fragment dropped), newest first.
    /// Search result pages are left out; the query is offered as a search row instead.
    static func visits(fromLog text: String) -> [Visit] {
        let searchHost = URL(string: searchTemplate)?.host
        var by: [String: Visit] = [:]
        for line in text.split(separator: "\n") {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  var u = o["url"] as? String, o["error"] == nil, (o["status"] as? Int ?? 200) < 400,
                  let c = URLComponents(string: u), ["http", "https"].contains(c.scheme ?? ""), let h = c.host, !h.isEmpty, h != searchHost
            else { continue }
            if let i = u.firstIndex(of: "#") { u = String(u[..<i]) }
            var v = by[u] ?? Visit(url: u, count: 0, last: 0)
            v.count += 1; v.last = max(v.last, o["ts"] as? Int ?? 0); by[u] = v
        }
        return by.values.sorted { $0.last > $1.last }
    }

    /// What the bar completes `typed` to, or nil. Completes to a host ("yo" -> "youtube.com"); to a full address only once the
    /// typed text has a slash. Most visited wins; the built-in list is the fallback. The typed characters keep their case.
    static func inline(_ typed: String, visits: [Visit]) -> String? {
        let q = typed.lowercased()
        guard !q.isEmpty, !q.contains(" "), !q.contains("://") else { return nil }
        let wantPath = q.contains("/")
        var score: [String: Int] = [:]
        for v in visits {
            let b = bare(v.url), c = (wantPath ? b : host(b)).lowercased()
            if c.count > q.count, c.hasPrefix(q) { score[c, default: 0] += v.count }
        }
        let best = score.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
            ?? (wantPath ? nil : topSites.first { $0.count > q.count && $0.hasPrefix(q) })
        guard let b = best else { return nil }
        return typed + b.dropFirst(q.count)
    }

    /// History and built-in sites that match every typed word, best first.
    /// Score per word: start of the address 100, start of a part (after . / - ? = & _) 50, anywhere 20. Visits add up to 60.
    static func matches(_ q: String, visits: [Visit]) -> [Suggestion] {
        let words = q.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        func score(_ b: String) -> Int? {
            let s = b.lowercased(); var total = 0
            for w in words {
                if s.hasPrefix(w) { total += 100 }
                else if let r = s.range(of: w) { total += "./-?=&_".contains(s[s.index(before: r.lowerBound)]) ? 50 : 20 }
                else { return nil }
            }
            return total
        }
        var scored: [(s: Suggestion, score: Int, last: Int)] = []
        for v in visits {
            let b = bare(v.url)
            if let sc = score(b), let u = URL(string: v.url) { scored.append((Suggestion(kind: .history, text: b, url: u), sc + min(v.count, 20) * 3, v.last)) }
        }
        for t in topSites { if let sc = score(t), let u = URL(string: "https://" + t) { scored.append((Suggestion(kind: .site, text: t, url: u), sc - 10, 0)) } }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.last > $1.last }
        return scored.map { $0.s }
    }

    /// The dropdown rows. Row 0 is what Return does with the field as it reads (completion included); then matches;
    /// then a search for the typed text when row 0 is not already that search. Empty when nothing is typed.
    static func suggest(typed: String, field: String, visits: [Visit], limit: Int = 6) -> [Suggestion] {
        let q = typed.trimmingCharacters(in: .whitespaces), f = field.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !f.isEmpty else { return [] }
        let go = resolve(f), goIsSearch = go.absoluteString.hasPrefix(searchTemplate)
        var out = [goIsSearch ? Suggestion(kind: .search, text: f, url: go) : Suggestion(kind: .url, text: bare(go.absoluteString), url: go)]
        var seen: Set<String> = [out[0].text.lowercased()]
        for m in matches(q, visits: visits) where out.count < limit && seen.insert(m.text.lowercased()).inserted { out.append(m) }
        if !goIsSearch, let s = searchURL(q) { out.append(Suggestion(kind: .search, text: q, url: s)) }
        return out
    }
}

// MARK: dropdown

/// The list under the address bar. Never takes focus: the bar keeps typing, arrows and Return (see App.control(_:textView:doCommandBy:)).
final class AddressSuggestions: Surface, NSTableViewDataSource, NSTableViewDelegate {
    static let rowH: CGFloat = 34
    let table = PaletteTable()
    private let scroll = NSScrollView()
    private(set) var items: [Autocomplete.Suggestion] = []
    private(set) var sel = 0
    var onPick: ((Autocomplete.Suggestion) -> Void)?
    private var height: NSLayoutConstraint!
    var isOpen: Bool { superview != nil }
    var selected: Autocomplete.Suggestion? { items.indices.contains(sel) ? items[sel] : nil }

    override init() {
        super.init()
        fill = Theme.fieldBG; stroke = Theme.cardBorder; radius = 10; drop = (0.3, 16, -6)
        table.addTableColumn(NSTableColumn(identifier: .init("s"))); table.headerView = nil
        table.dataSource = self; table.delegate = self
        table.backgroundColor = .clear; table.selectionHighlightStyle = .none; table.intercellSpacing = .zero; table.style = .plain
        scroll.documentView = table; scroll.drawsBackground = false; scroll.hasVerticalScroller = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        height = heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([height,
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 4), scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor), scroll.trailingAnchor.constraint(equalTo: trailingAnchor)])
        setAccessibilityRole(.list); setAccessibilityLabel(L("url.suggest_ax"))
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ list: [Autocomplete.Suggestion], under anchor: NSView, in root: NSView) {
        guard !list.isEmpty else { return hide() }
        if superview == nil {
            root.addSubview(self)   // last subview: above the page card, the sidebar and the toolbar
            NSLayoutConstraint.activate([leadingAnchor.constraint(equalTo: anchor.leadingAnchor), trailingAnchor.constraint(equalTo: anchor.trailingAnchor),
                                         topAnchor.constraint(equalTo: anchor.bottomAnchor, constant: 4)])
        }
        items = list; sel = 0
        height.constant = CGFloat(list.count) * AddressSuggestions.rowH + 8
        table.reloadData()
    }
    func hide() { removeFromSuperview(); items = []; sel = 0 }
    func move(_ d: Int) {
        guard !items.isEmpty else { return }
        let old = sel; sel = (sel + d + items.count) % items.count
        table.reloadData(forRowIndexes: IndexSet([old, sel]), columnIndexes: IndexSet(integer: 0))
    }

    private func item(_ s: Autocomplete.Suggestion) -> PaletteItem {
        switch s.kind {
        case .search: return PaletteItem(id: "search", kind: .command, title: L("url.suggest_search", ["q": s.text]), symbol: "magnifyingglass")
        case .history: return PaletteItem(id: s.text, kind: .command, title: s.text, symbol: "clock.arrow.circlepath")
        case .url, .site: return PaletteItem(id: s.text, kind: .command, title: s.text, symbol: "globe")
        }
    }
    func numberOfRows(in t: NSTableView) -> Int { items.count }
    func tableView(_ t: NSTableView, heightOfRow r: Int) -> CGFloat { AddressSuggestions.rowH }
    func tableView(_ t: NSTableView, shouldSelectRow r: Int) -> Bool { false }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        let r = (t.makeView(withIdentifier: PaletteRow.reuseID, owner: self) as? PaletteRow) ?? PaletteRow()
        r.identifier = PaletteRow.reuseID
        r.configure(item(items[row]), selected: row == sel)
        r.setAccessibilityLabel(r.item?.title)
        r.onHover = { [weak self] in guard let s = self, s.sel != row, s.items.indices.contains(row) else { return }; s.move(row - s.sel) }
        r.onClick = { [weak self] in guard let s = self, s.items.indices.contains(row) else { return }; s.onPick?(s.items[row]) }
        return r
    }
}

// MARK: App wiring

extension App {
    /// The bar got focus: remember its text as typed and reload the visit log off the main thread.
    func barFocused() {
        bar.stringValue = tab.shown; bar.toolTip = tab.shown
        barTyped = bar.stringValue; barShown = bar.stringValue
        if let v = Autocomplete.testVisits { barVisits = v; return }
        let url = statsURL
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let v = Autocomplete.visits(fromLog: (try? String(contentsOf: url, encoding: .utf8)) ?? "")
            DispatchQueue.main.async { self?.barVisits = v }
        }
    }

    /// Called on every edit in the bar. Completes inline unless the edit was a deletion (the text got no longer than what was
    /// typed and is the start of what was shown), so Delete removes the completion instead of fighting it. Only with the caret at the end.
    func barTextChanged() {
        guard let ed = bar.currentEditor() as? NSTextView else { return }
        let now = ed.string, n = (now as NSString).length
        let deleted = now.count <= barTyped.count && barShown.lowercased().hasPrefix(now.lowercased())
        barTyped = now
        if !deleted, ed.selectedRange() == NSRange(location: n, length: 0), let full = Autocomplete.inline(now, visits: barVisits) {
            ed.string = full   // setting the string programmatically posts no change notification, so this does not recurse
            ed.setSelectedRange(NSRange(location: n, length: (full as NSString).length - n))
        }
        barShown = ed.string
        refreshSuggestions()
    }

    func refreshSuggestions() {
        guard let root = window?.contentView else { return }
        let field = bar.currentEditor()?.string ?? bar.stringValue
        suggestions.onPick = { [weak self] s in self?.pickSuggestion(s) }
        suggestions.show(Autocomplete.suggest(typed: barTyped, field: field, visits: barVisits), under: toolbar.box, in: root)
    }

    func pickSuggestion(_ s: Autocomplete.Suggestion) {
        suggestions.hide()
        bar.stringValue = s.kind == .search ? s.text : s.url.absoluteString
        load(s.url); window.makeFirstResponder(tab.web)
    }

    /// Arrows move through the list, Return opens the chosen row (row 0 is the bar's own Return), Esc drops the completion.
    func barCommand(_ ed: NSTextView, _ sel: Selector) -> Bool {
        guard suggestions.isOpen else { return false }
        switch sel {
        case #selector(NSResponder.moveDown(_:)): suggestions.move(1); return true
        case #selector(NSResponder.moveUp(_:)): suggestions.move(-1); return true
        case #selector(NSResponder.insertNewline(_:)):
            if suggestions.sel > 0, let s = suggestions.selected { pickSuggestion(s); return true }
            suggestions.hide(); return false   // the bar's action (go) runs with the completed text
        case #selector(NSResponder.cancelOperation(_:)):
            ed.string = barTyped; barShown = barTyped; suggestions.hide(); return true
        default: return false
        }
    }
}
