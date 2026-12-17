import Cocoa
import WebKit

// Cmd-click grouping. A link opened with Cmd (or a window.open / target=_blank request) lands in a new tab
// next to its source, and the pair goes into a folder. The folder is named and iconned locally from the source
// page: no network, no AI. FolderNaming is pure (no I/O, no clock); the App extension below wires it to tabs.

enum FolderNaming {
    static let maxLength = 18
    static let defaultEmoji = "📁"

    /// Topic words to emoji. The first topic with a word in common with the page wins, so order is priority.
    static let topics: [(words: Set<String>, emoji: String)] = [
        (["auth", "login", "signin", "signup", "passkey", "passkeys", "webauthn", "oauth", "password", "passwords", "security", "key", "keys", "2fa", "sso"], "🔐"),
        (["code", "github", "gitlab", "bitbucket", "developer", "dev", "programming", "git", "npm", "repo", "api", "sdk", "stackoverflow"], "🧑‍💻"),
        (["news", "headlines", "press", "times", "bbc", "cnn", "reuters", "journal"], "📰"),
        (["video", "videos", "youtube", "vimeo", "netflix", "twitch", "film", "movies"], "🎬"),
        (["shop", "shopping", "store", "amazon", "ebay", "etsy", "cart", "buy", "market"], "🛒"),
        (["docs", "documentation", "wiki", "wikipedia", "mdn", "manual", "tutorial", "learn", "reference", "book", "books"], "📚"),
        (["mail", "email", "gmail", "inbox", "outlook", "webmail"], "✉️"),
        (["map", "maps", "directions", "osm", "places", "gps"], "🗺️"),
        (["ai", "chatgpt", "openai", "claude", "gemini", "llm", "gpt", "bot"], "🤖"),
        (["search", "google", "bing", "duckduckgo"], "🔎"),
        (["music", "spotify", "song", "songs", "podcast", "playlist", "soundcloud"], "🎵"),
        (["travel", "flight", "flights", "hotel", "hotels", "booking", "airbnb", "trip", "trips", "vacation"], "✈️"),
        (["money", "bank", "banking", "pay", "payment", "payments", "finance", "invoice", "invoices", "tax", "stripe", "budget", "crypto"], "💳"),
    ]

    static func tokens(_ s: String) -> Set<String> {
        Set(s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
    }

    /// The host decides first (github.com is a code site even when the title names a topic); the title only breaks ties.
    static func emoji(title: String, host: String) -> String {
        let h = tokens(host), t = tokens(title)
        for topic in topics where !topic.words.isDisjoint(with: h) { return topic.emoji }
        for topic in topics where !topic.words.isDisjoint(with: t) { return topic.emoji }
        return defaultEmoji
    }

    /// "WebAuthn.io" -> "WebAuthn": drops a bare TLD and a leading www.
    static func bareName(_ token: String) -> String {
        var t = token
        if t.lowercased().hasPrefix("www.") { t = String(t.dropFirst(4)) }
        if let dot = t.lastIndex(of: "."), dot != t.startIndex {
            let tld = t[t.index(after: dot)...]
            if (2...6).contains(tld.count), tld.allSatisfy({ $0.isLetter }) { t = String(t[..<dot]) }
        }
        return t
    }

    static func hostLabel(_ host: String) -> String {
        var h = host.lowercased()
        if h.hasPrefix("www.") { h = String(h.dropFirst(4)) }
        let l = h.components(separatedBy: ".").first ?? ""
        return l.allSatisfy(\.isNumber) ? "" : l   // an IP address is no name
    }

    static func titleCase(_ s: String) -> String {
        s.split(separator: " ").map { w -> String in let x = String(w); return x.prefix(1).uppercased() + x.dropFirst() }.joined(separator: " ")
    }

    /// Whole words up to maxLength. A single word longer than that is cut to fit.
    static func clip(_ s: String) -> String {
        var out = ""
        for w in s.split(separator: " ") {
            let cand = out.isEmpty ? String(w) : out + " " + w
            if cand.count > maxLength { break }
            out = cand
        }
        return out.isEmpty ? String(s.prefix(maxLength)) : out
    }

    /// The title up to the first separator, bare of TLD and www. Falls back to the host label when the title is empty.
    static func name(title: String, host: String, fallback: String) -> String {
        let head = title.components(separatedBy: CharacterSet(charactersIn: "|:-–—"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
        var words = head.split(separator: " ").map(String.init)
        if !words.isEmpty { words[words.count - 1] = bareName(words[words.count - 1]) }
        var base = words.joined(separator: " ")
        if base.isEmpty { base = hostLabel(host) }
        let out = clip(titleCase(base))
        return out.isEmpty ? fallback : out
    }

    /// A tab that has not finished loading shows its URL as the title; a URL is no name, so it is dropped here.
    static func describe(title: String, url: String, fallback: String) -> (name: String, emoji: String) {
        let host = URL(string: url)?.host ?? ""
        let t = title.contains("://") ? "" : title
        return (name(title: t, host: host, fallback: fallback), emoji(title: t, host: host))
    }
}

private func isOpenableWeb(_ u: URL) -> Bool { ["http", "https"].contains(u.scheme ?? "") }

extension App {
    /// Cmd-click on a link opens it grouped; Shift+Cmd-click also brings it to the front. A plain click is unchanged.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard a.navigationType == .linkActivated, a.modifierFlags.contains(.command),
              let u = a.request.url, isOpenableWeb(u), let src = owner(w) else { decisionHandler(.allow); return }
        decisionHandler(.cancel)
        openGrouped(u, from: src, foreground: a.modifierFlags.contains(.shift))
    }

    /// New tab right after the source. Not pinned: joins the source's folder, or makes one holding the source and the new tab.
    func openGrouped(_ u: URL, from src: Tab, foreground: Bool) {
        guard let si = idx(src.id) else { return }
        let was = tab
        // the source's live page title names the folder; the tab's stored title can still be its URL
        let srcTitle = src.webIfLoaded?.title.flatMap { $0.isEmpty ? nil : $0 } ?? src.title
        let t = makeTab(space: src.space)
        t.shown = u.absoluteString; t.title = u.host ?? u.absoluteString; t.t0 = Date()
        tabs.insert(t, at: si + 1)
        var group: String?
        if !src.pinned {
            if let fid = src.folder, let f = folders.first(where: { $0.id == fid }) {
                t.folder = f.id; group = f.name
            } else {
                let d = FolderNaming.describe(title: srcTitle, url: src.shown, fallback: L("folder.new"))
                let f = Folder(name: d.name, expanded: true, space: src.space, icon: d.emoji)
                folders.append(f)
                src.folder = f.id; t.folder = f.id; group = f.name
            }
        }
        t.web.load(URLRequest(url: u))
        if foreground, let n = idx(t.id) { show(n) } else {
            cur = idx(was.id) ?? cur
            reloadSidebar(); save()
        }
        if let g = group { ToastCenter.show(ToastSpec(body: L("toast.grouped", ["name": g]), id: "group")) }
    }
}

extension App: WKUIDelegate {
    /// window.open and target=_blank requests open in a background grouped tab.
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url, isOpenableWeb(u), let src = owner(w) { openGrouped(u, from: src, foreground: false) }
        return nil
    }

    /// Control's microphone text in Info.plist (build.sh) would also let WebKit offer the microphone to web pages. Pages had no
    /// microphone or camera before Control, and that stays so.
    func webView(_ w: WKWebView, requestMediaCapturePermissionFor o: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler done: @escaping (WKPermissionDecision) -> Void) { done(.deny) }
}
