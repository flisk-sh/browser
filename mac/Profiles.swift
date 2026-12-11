import Cocoa
import WebKit
import CryptoKit

// Profiles: each profile has its own WKWebsiteDataStore (cookies, storage, logins), name, icon, colour and its own session file.
// The Default profile keeps the original data store and ~/Library/Application Support/browser/session.json, so nothing moves on upgrade.
// Others live in ~/Library/Application Support/browser/profiles/<uuid>/ (session.json, avatar.png) and WebKit's own store for that id.
// "Sign in with Flisk" reads who you are from account.flisk.si (a GitHub login) and makes a profile from it.
// No secret is stored anywhere: the sign-in token lives 60 seconds in memory, and only the public login and avatar are kept.

struct Profile: Codable, Equatable {
    var id: UUID
    var name: String
    var emoji: String
    var colour: String          // a SpaceColor name
    var flisk: String? = nil    // GitHub login from account.flisk.si when made with Sign in with Flisk
    static let defaultID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
    var isDefault: Bool { id == Profile.defaultID }
}

final class ProfileStore {
    static let shared = ProfileStore()
    private(set) var profiles: [Profile]
    private(set) var currentID: UUID
    private struct File: Codable { var current: UUID; var profiles: [Profile] }

    private var base: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("browser")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private var file: URL { base.appendingPathComponent("profiles.json") }
    /// Where a profile keeps the public metadata of its passkeys. The Default profile keeps the original folder, like session.json.
    func passkeyFile(_ p: Profile) -> URL {
        p.isDefault ? base.appendingPathComponent("passkeys.json") : dir(p).appendingPathComponent("passkeys.json")
    }
    func dir(_ p: Profile) -> URL {
        let d = base.appendingPathComponent("profiles").appendingPathComponent(p.id.uuidString)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    init() {
        let def = Profile(id: Profile.defaultID, name: "", emoji: "\u{1F9ED}", colour: "brown")
        profiles = [def]; currentID = def.id
        if let d = try? Data(contentsOf: file), let f = try? JSONDecoder().decode(File.self, from: d), f.profiles.contains(where: { $0.isDefault }) {
            profiles = f.profiles; currentID = f.profiles.contains { $0.id == f.current } ? f.current : def.id
        }
    }
    var current: Profile { profiles.first { $0.id == currentID } ?? profiles[0] }
    func displayName(_ p: Profile) -> String { p.isDefault && p.name.isEmpty ? L("profile.default") : p.name }
    private func persist() {
        if let d = try? JSONEncoder().encode(File(current: currentID, profiles: profiles)) { try? d.write(to: file, options: .atomic) }
    }
    func setCurrent(_ p: Profile) { currentID = p.id; persist() }
    func add(_ p: Profile) { profiles.append(p); persist() }
    func remove(_ p: Profile) {
        guard !p.isDefault else { return }
        profiles.removeAll { $0.id == p.id }
        if currentID == p.id { currentID = Profile.defaultID }
        persist()
        Passkeys.forgetKeys(scope: p.id.uuidString, in: passkeyFile(p))   // the folder goes; the Keychain items must too
        try? FileManager.default.removeItem(at: dir(p))
        WKWebsiteDataStore.remove(forIdentifier: p.id) { _ in }
    }
    func sessionURL(_ p: Profile) -> URL { p.isDefault ? base.appendingPathComponent("session.json") : dir(p).appendingPathComponent("session.json") }
    func avatar(_ p: Profile) -> NSImage? { p.flisk == nil ? nil : NSImage(contentsOf: dir(p).appendingPathComponent("avatar.png")) }
    func saveAvatar(_ data: Data, for p: Profile) { try? data.write(to: dir(p).appendingPathComponent("avatar.png"), options: .atomic) }
    func dataStore(_ p: Profile) -> WKWebsiteDataStore { p.isDefault ? .default() : WKWebsiteDataStore(forIdentifier: p.id) }
}

// MARK: Sign in with Flisk

struct FliskIdentity { var login: String; var id: Int }

/// login.flisk.si/start sends the browser back to <return>?flisk_token=<payload>.<signature> (Ed25519, 60 s, aud = return origin).
/// Only https return URLs are accepted by that service, so the sign-in runs in a private window of its own and this class catches the
/// redirect to account.flisk.si/auth before it loads, then checks the signature against https://login.flisk.si/key.
final class FliskSignIn: NSObject, WKNavigationDelegate {
    static let login = "https://login.flisk.si", audience = "https://account.flisk.si"
    private var window: NSWindow?
    private var web: WKWebView?
    private var done: ((FliskIdentity?) -> Void)?
    private static var live: FliskSignIn?   // keeps the window alive while it is open

    static func run(_ done: @escaping (FliskIdentity?) -> Void) {
        let s = FliskSignIn(); live = s; s.done = done; s.open()
    }
    private func open() {
        let cfg = WKWebViewConfiguration(); cfg.websiteDataStore = .nonPersistent()
        let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 460, height: 640), configuration: cfg)
        w.navigationDelegate = self; web = w
        let win = NSWindow(contentRect: w.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.title = L("flisk.window_title"); win.contentView = w; win.isReleasedWhenClosed = false
        NotificationCenter.default.addObserver(self, selector: #selector(closed), name: NSWindow.willCloseNotification, object: win)
        window = win; win.center(); win.makeKeyAndOrderFront(nil)
        let ret = FliskSignIn.audience + "/auth"
        var c = URLComponents(string: FliskSignIn.login + "/start")!
        c.queryItems = [URLQueryItem(name: "return", value: ret)]
        w.load(URLRequest(url: c.url!))
    }
    @objc private func closed() { finish(nil) }
    private func finish(_ who: FliskIdentity?) {
        guard let d = done else { return }
        done = nil
        NotificationCenter.default.removeObserver(self)
        web?.stopLoading(); web?.navigationDelegate = nil
        window?.orderOut(nil); window = nil; web = nil; FliskSignIn.live = nil
        d(who)
    }

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let u = a.request.url else { decisionHandler(.cancel); return }
        if u.scheme == "https", u.host == "account.flisk.si", u.path == "/auth" {
            decisionHandler(.cancel)
            let tok = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "flisk_token" }?.value
            FliskSignIn.verify(tok) { [weak self] who in DispatchQueue.main.async { self?.finish(who) } }
            return
        }
        decisionHandler(["https", "about"].contains(u.scheme ?? "") ? .allow : .cancel)   // sign-in pages are https only
    }

    private static func unb64u(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t)
    }
    /// Same rules as the account service verifies a token with: genuine, made for account.flisk.si, not expired.
    static func verify(_ token: String?, now: Date = Date(), _ done: @escaping (FliskIdentity?) -> Void) {
        guard let token = token, let key = URL(string: login + "/key") else { return done(nil) }
        URLSession.shared.dataTask(with: key) { d, _, _ in
            let pub = d.flatMap { String(data: $0, encoding: .utf8) }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            done(check(token, publicKey: pub ?? "", now: now))
        }.resume()
    }
    static func check(_ token: String, publicKey: String, now: Date) -> FliskIdentity? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, let sig = unb64u(parts[1]), let raw = unb64u(publicKey),
              let k = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              k.isValidSignature(sig, for: Data(parts[0].utf8)),
              let pd = unb64u(parts[0]), let p = try? JSONSerialization.jsonObject(with: pd) as? [String: Any],
              p["aud"] as? String == audience, let exp = p["exp"] as? Double, exp * 1000 > now.timeIntervalSince1970 * 1000,
              let login = p["login"] as? String, !login.isEmpty, let id = p["id"] as? Int else { return nil }
        return FliskIdentity(login: login, id: id)
    }
}

// MARK: App integration

extension App {
    var profile: Profile { ProfileStore.shared.current }

    func makeConfig(_ p: Profile) -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = privateStore ?? ProfileStore.shared.dataStore(p)   // one configuration per window: a private window's store is its own
        // HTML Fullscreen API (video players such as YouTube). WKWebView keeps it off by default. See docs/adr/0001-element-fullscreen.md.
        if #available(macOS 12.3, *) { c.preferences.isElementFullscreenEnabled = true }
        c.userContentController.add(counter, name: TrackerCounter.name)
        c.userContentController.addUserScript(TrackerCounter.script(domains: App.trackerDomains))
        c.userContentController.addUserScript(MobileShim.script())
        passkeys.install(in: c.userContentController, app: self, profile: p, privateMode: isPrivate)
        Autofill.install(in: c.userContentController)
        installExtensions(in: c)
        installAnnotate(in: c)
        if !isPrivate && AgentControl.shared.isOn { AgentControl.install(in: c.userContentController) }   // never in a private window
        return c
    }

    func refreshProfileButton() {
        let p = profile
        profileBtn.image = nil; profileBtn.title = p.emoji
        if let img = ProfileStore.shared.avatar(p) {
            let s = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
                NSBezierPath(ovalIn: r).addClip(); img.draw(in: r); return true }
            profileBtn.image = s; profileBtn.title = ""
        }
        profileBtn.toolTip = ProfileStore.shared.displayName(p)
    }

    /// Saves the open profile, closes its tabs and opens the other one's saved session (or a fresh tab) on its own data store.
    func switchProfile(_ p: Profile) {
        guard !isPrivate else { return }   // a private window stays on its own store
        let store = ProfileStore.shared
        guard p.id != store.currentID, store.profiles.contains(where: { $0.id == p.id }) else { return }
        saveNow()
        saveWork?.cancel()
        store.setCurrent(p)
        dropPreview()
        tabs.forEach { $0.discard() }
        container.subviews.forEach { $0.removeFromSuperview() }
        tabs = []; folders = []; cur = 0
        config = makeConfig(p); applyBlocking()
        let first = Space(name: L("space.default"), colorName: p.colour); spaces = [first]; curSpace = first
        tint.set(first.color.color, animated: true)
        if !restore() { addTab(url: home) }
        refreshProfileButton()
        ToastCenter.show(ToastSpec(body: L("toast.profile_switched", ["name": store.displayName(p)]), id: "profile"))
    }

    @objc func showProfileMenu() {
        let anchor = profileAnchor()
        profileMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height), in: anchor)
    }
    /// The profile button lives in the sidebar, which can be hidden (Tools > Profile then has nothing to point at).
    /// In that case the menu drops from the toolbar's Tools button instead.
    func profileAnchor() -> NSView {
        let visible = sideShown && profileBtn.window != nil && !profileBtn.isHiddenOrHasHiddenAncestor
        return visible ? profileBtn : toolbar.tools
    }

    /// The profile menu. A private window has no profiles to switch to, so its menu says so instead of offering items that do nothing.
    func profileMenu() -> NSMenu {
        let store = ProfileStore.shared
        let m = NSMenu()
        if isPrivate {
            let note = m.addItem(withTitle: L("profile.private_locked"), action: nil, keyEquivalent: "")
            note.isEnabled = false
            return m
        }
        for p in store.profiles {
            let i = m.addItem(withTitle: "\(p.emoji)  \(store.displayName(p))", action: #selector(pickProfile(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = p.id.uuidString; i.state = p.id == store.currentID ? .on : .off
            if let l = p.flisk { i.toolTip = L("profile.flisk_sub", ["login": l]) }
        }
        m.addItem(.separator())
        m.addItem(withTitle: L("profile.new"), action: #selector(newProfile), keyEquivalent: "").target = self
        m.addItem(withTitle: L("profile.sign_in_flisk"), action: #selector(signInWithFlisk), keyEquivalent: "").target = self
        m.addItem(withTitle: L("menu.import"), action: #selector(importFromBrowser), keyEquivalent: "").target = self
        m.addItem(withTitle: L("passwords.forget"), action: #selector(forgetPasswords), keyEquivalent: "").target = self
        let del = m.addItem(withTitle: L("profile.delete"), action: #selector(deleteProfile), keyEquivalent: ""); del.target = self
        del.isEnabled = !profile.isDefault
        return m
    }
    @objc func pickProfile(_ s: NSMenuItem) {
        if let id = (s.representedObject as? String).flatMap({ UUID(uuidString: $0) }), let p = ProfileStore.shared.profiles.first(where: { $0.id == id }) { switchProfile(p) }
    }

    static let profileEmoji = ["\u{1F9ED}", "\u{1F3E0}", "\u{1F4BC}", "\u{1F6D2}", "\u{1F3AE}", "\u{1F9EA}", "\u{1F680}", "\u{1F331}", "\u{1F3A8}", "\u{1F512}"]

    /// New-profile sheet: name, icon, colour. The third button signs in with Flisk instead of typing a name.
    @objc func newProfile() {
        let a = NSAlert(); a.messageText = L("dlg.new_profile"); a.informativeText = L("dlg.new_profile_info")
        let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); name.placeholderString = L("profile.name")
        let icon = NSPopUpButton(frame: .zero, pullsDown: false); icon.addItems(withTitles: App.profileEmoji)
        let col = NSPopUpButton(frame: .zero, pullsDown: false)
        for c in SpaceColor.palette { col.addItem(withTitle: L("color." + c.name)); col.lastItem?.representedObject = c.name }
        func row(_ t: String, _ v: NSView) -> NSStackView {
            let l = label(t, size: 12, color: Theme.text3); l.widthAnchor.constraint(equalToConstant: 56).isActive = true
            v.setAccessibilityLabel(t)
            let r = NSStackView(views: [l, v]); r.orientation = .horizontal; r.spacing = 8; return r }
        let st = NSStackView(views: [row(L("profile.name"), name), row(L("profile.icon"), icon), row(L("profile.colour"), col)])
        st.orientation = .vertical; st.alignment = .leading; st.spacing = 8
        st.frame = NSRect(x: 0, y: 0, width: 300, height: 100)
        a.accessoryView = st; a.window.initialFirstResponder = name
        a.addButton(withTitle: L("dlg.create")); a.addButton(withTitle: L("dlg.cancel")); a.addButton(withTitle: L("profile.sign_in_flisk"))
        switch a.runModal() {
        case .alertFirstButtonReturn:
            let n = name.stringValue.trimmingCharacters(in: .whitespaces)
            guard !n.isEmpty else { return }
            let p = Profile(id: UUID(), name: n, emoji: icon.titleOfSelectedItem ?? App.profileEmoji[0], colour: (col.selectedItem?.representedObject as? String) ?? "brown")
            ProfileStore.shared.add(p); switchProfile(p)
        case .alertThirdButtonReturn: signInWithFlisk()
        default: break
        }
    }

    /// Makes (or finds) the profile for the signed-in Flisk account, then switches to it.
    @objc func signInWithFlisk() {
        FliskSignIn.run { [weak self] who in
            guard let self = self else { return }
            guard let who = who else { ToastCenter.show(ToastSpec(body: L("flisk.failed"), id: "flisk")); return }
            let store = ProfileStore.shared
            if let p = store.profiles.first(where: { $0.flisk == who.login }) {
                ToastCenter.show(ToastSpec(body: L("toast.profile_exists", ["login": who.login]), id: "flisk")); self.switchProfile(p); return
            }
            let colour = SpaceColor.palette[abs(who.id) % SpaceColor.palette.count].name
            let p = Profile(id: UUID(), name: who.login, emoji: "\u{1F7E2}", colour: colour, flisk: who.login)
            store.add(p)
            if let u = URL(string: "https://github.com/\(who.login).png?size=64") {
                URLSession.shared.dataTask(with: u) { d, r, _ in
                    guard let d = d, (r as? HTTPURLResponse)?.statusCode == 200, NSImage(data: d) != nil else { return }
                    DispatchQueue.main.async { store.saveAvatar(d, for: p); if store.currentID == p.id { self.refreshProfileButton() } }
                }.resume()
            }
            self.switchProfile(p)
        }
    }

    @objc func deleteProfile() {
        let store = ProfileStore.shared, p = profile
        guard !p.isDefault else { return }
        let a = NSAlert(); a.messageText = L("dlg.delete_profile_title", ["name": store.displayName(p)]); a.informativeText = L("dlg.delete_profile_body")
        a.addButton(withTitle: L("dlg.delete")); a.addButton(withTitle: L("dlg.cancel"))
        guard a.runModal() == .alertFirstButtonReturn, let def = store.profiles.first(where: { $0.isDefault }) else { return }
        switchProfile(def)
        store.remove(p)
    }
}
