import Cocoa
import WebKit

// Side chat pane (cmd+;). A WKWebView on https://chat.flisk.si, created and loaded only when first shown.
// This is the only pane that talks to the network, and only after the user opens it.
// It keeps the default persistent data store so a chat.flisk.si login survives restarts, but it never shares
// the tabs' configuration (no tracker script, no stats). Links to other hosts open as normal browser tabs.

final class ChatPane: NSView, WKNavigationDelegate, WKUIDelegate {
    static let home = URL(string: "https://chat.flisk.si/?mode=search")!
    static let host = "chat.flisk.si"
    weak var app: App?
    let card = Surface()
    var web: WKWebView?
    var loaded = false
    var sizeC: NSLayoutConstraint!
    var width: CGFloat = 340
    var shown = false
    private let body = NSView()

    init(app: App) {
        self.app = app
        super.init(frame: .zero)
        sizeC = widthAnchor.constraint(equalToConstant: 0); sizeC.isActive = true
        translatesAutoresizingMaskIntoConstraints = false
        card.fill = .textBackgroundColor; card.stroke = .separatorColor; card.strokeWidth = 0.5; card.radius = 14; card.clips = true
        addSubview(card)
        let header = Surface(); header.fill = Theme.cardBGAlt
        let title = label(L("pane.chat_title"), size: 12, weight: .semibold, color: Theme.text2); LocalizedTip.text(title, "pane.chat_title")
        let reload = HoverButton(symbol: "arrow.clockwise", key: "tip.chat_reload", size: 11, box: 22)
        let open = HoverButton(symbol: "arrow.up.right.square", key: "tip.chat_open", size: 11, box: 22)
        let close = HoverButton(symbol: "xmark", key: "tip.chat_close", size: 11, box: 22)
        reload.onClick = { [weak self] in self?.web?.reload() }
        open.onClick = { [weak self] in
            guard let s = self, let a = s.app else { return }
            a.addTab(url: s.web?.url ?? ChatPane.home)
        }
        close.onClick = { [weak self] in self?.app?.setPane(.chat, on: false) }
        let line = Surface(); line.fill = Theme.hairline
        body.translatesAutoresizingMaskIntoConstraints = false
        [header, body].forEach(card.addSubview)
        [title, reload, open, close, line].forEach(header.addSubview)
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: leadingAnchor), card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.topAnchor.constraint(equalTo: topAnchor), card.bottomAnchor.constraint(equalTo: bottomAnchor),
            header.leadingAnchor.constraint(equalTo: card.leadingAnchor), header.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            header.topAnchor.constraint(equalTo: card.topAnchor), header.heightAnchor.constraint(equalToConstant: 28),
            body.leadingAnchor.constraint(equalTo: card.leadingAnchor), body.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            body.topAnchor.constraint(equalTo: header.bottomAnchor), body.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            title.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 12), title.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            close.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -6), close.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            open.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -2), open.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            reload.trailingAnchor.constraint(equalTo: open.leadingAnchor, constant: -2), reload.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            line.leadingAnchor.constraint(equalTo: header.leadingAnchor), line.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            line.bottomAnchor.constraint(equalTo: header.bottomAnchor), line.heightAnchor.constraint(equalToConstant: 1),
        ])
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Builds the web view and loads the chat page the first time the pane is shown.
    func ensureLoaded() {
        if loaded { return }
        loaded = true
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.navigationDelegate = self; w.uiDelegate = self
        w.translatesAutoresizingMaskIntoConstraints = false
        web = w
        body.addSubview(w)
        NSLayoutConstraint.activate([w.leadingAnchor.constraint(equalTo: body.leadingAnchor), w.trailingAnchor.constraint(equalTo: body.trailingAnchor),
                                     w.topAnchor.constraint(equalTo: body.topAnchor), w.bottomAnchor.constraint(equalTo: body.bottomAnchor)])
        w.load(URLRequest(url: ChatPane.home))
    }
    func focus() { if let w = web { window?.makeFirstResponder(w) } }

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let u = a.request.url else { decisionHandler(.cancel); return }
        if u.scheme == "about" || u.host == ChatPane.host || u.host?.hasSuffix("." + ChatPane.host) == true { decisionHandler(.allow); return }
        if a.navigationType == .linkActivated || a.targetFrame == nil, ["http", "https"].contains(u.scheme ?? "") { app?.addTab(url: u) }
        decisionHandler(.cancel)
    }
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url, ["http", "https"].contains(u.scheme ?? "") { app?.addTab(url: u) }
        return nil
    }
    func webView(_ w: WKWebView, requestMediaCapturePermissionFor o: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler done: @escaping (WKPermissionDecision) -> Void) { done(.deny) }   // see Folders.swift
}

// MARK: Bun preview (launch only)

/// Lightweight view of the Bun reader output, layered above the real page during launch.
/// No JavaScript, non-persistent data store, never receives clicks, and its loads are not recorded in the stats.
final class PreviewWeb: WKWebView, WKNavigationDelegate {
    let target: URL
    var onFallback: (() -> Void)?
    var onLoaded: (() -> Void)?
    private var started = false
    init(target: URL) {
        self.target = target
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = false
        super.init(frame: .zero, configuration: cfg)
        navigationDelegate = self
        setValue(false, forKey: "drawsBackground")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    func kick() {
        if started { return }
        started = true
        var c = URLComponents(string: "http://127.0.0.1:7777/")!
        c.queryItems = [URLQueryItem(name: "url", value: target.absoluteString)]
        load(URLRequest(url: c.url!))
    }
    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let h = r.response as? HTTPURLResponse, h.value(forHTTPHeaderField: "x-engine-fallback") != nil {
            decisionHandler(.cancel); DispatchQueue.main.async { self.onFallback?() }; return
        }
        decisionHandler(.allow)
    }
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(a.request.url?.host == "127.0.0.1" ? .allow : .cancel)
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { onLoaded?() }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { if (e as NSError).code != NSURLErrorCancelled && (e as NSError).code != 102 { onFallback?() } }
}
