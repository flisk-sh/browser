import Cocoa
import WebKit
import SQLite3

// Saved passwords: imported from a Chromium browser when ticked, kept as one Keychain item, offered in a native menu.
// Rules: https only; exact host of the main frame; a real click on the field; the page learns nothing until an account is
// picked; never while agent control is on. Private windows can fill. Nothing is saved from pages.

/// host carries ":port" when it is not 443. changed: Chromium's date_password_modified.
struct Login: Codable, Equatable { var host: String; var user: String; var password: String; var changed: Int64? = nil }

enum Passwords {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "si.flisk.browser.passwords", kSecAttrAccount as String: "logins"]
    private static var cache: [Login]?
    private static var refused = false   // asked and denied: do not ask again on every click
    static let queue = DispatchQueue(label: "browser.passwords")

    static func all() -> [Login] {
        if let c = cache { return c }
        var q = query; q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { cache = []; return [] }
        guard status == errSecSuccess, let d = item as? Data, let l = try? JSONDecoder().decode([Login].self, from: d) else { refused = true; return [] }
        cache = l; return l
    }

    /// Adds to what is there; the same site and user takes the new password. false: the Keychain refused.
    static func add(_ new: [Login]) -> Bool {
        refused = false   // an import is the person asking again
        let existing = all()
        guard cache != nil else { return false }   // could not read the old ones: do not overwrite them
        let merged = merge(existing, new)
        guard let d = try? JSONEncoder().encode(merged) else { return false }
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: d] as CFDictionary)
        if status == errSecItemNotFound { var q = query; q[kSecValueData as String] = d; status = SecItemAdd(q as CFDictionary, nil) }
        if status == errSecSuccess { cache = merged }
        return status == errSecSuccess
    }
    static func forget() -> Bool {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { return false }
        cache = nil; refused = false
        return true
    }
    /// For a click on a page: never on the main thread, since macOS may ask the person after a rebuild.
    static func forClick(_ done: @escaping ([Login]) -> Void) {
        queue.async {
            let l = refused ? [] : all()
            DispatchQueue.main.async { done(l) }
        }
    }

    static func merge(_ old: [Login], _ new: [Login]) -> [Login] {
        var out = old
        for l in new {
            if let i = out.firstIndex(where: { $0.host == l.host && $0.user == l.user }) {
                if (l.changed ?? 0) >= (out[i].changed ?? 0) { out[i] = l }   // never replace a newer password with an older one
            } else { out.append(l) }
        }
        return out
    }
    static func matches(_ all: [Login], scheme: String, host: String) -> [Login] {
        scheme == "https" ? all.filter { $0.host == host.lowercased() } : []
    }

    /// A Chromium "Login Data" database. Reads a private copy, removed before returning.
    static func read(_ db: URL, key: [UInt8]) -> [Login] {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString)")
        guard (try? fm.createDirectory(at: tmp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else { return [] }
        defer { try? fm.removeItem(at: tmp) }
        for suffix in ["", "-wal", "-journal"] { try? fm.copyItem(atPath: db.path + suffix, toPath: tmp.appendingPathComponent("db" + suffix).path) }
        var handle: OpaquePointer?, row: OpaquePointer?
        defer { sqlite3_finalize(row); sqlite3_close(handle) }
        let sql = "SELECT origin_url, username_value, password_value, date_password_modified FROM logins WHERE blacklisted_by_user = 0"
        guard sqlite3_open(tmp.appendingPathComponent("db").path, &handle) == SQLITE_OK,
              sqlite3_prepare_v2(handle, sql, -1, &row, nil) == SQLITE_OK else { return [] }
        func text(_ i: Int32) -> String { sqlite3_column_text(row, i).map { String(cString: $0) } ?? "" }
        var out: [Login] = []
        while sqlite3_step(row) == SQLITE_ROW {
            guard let u = URL(string: text(0)), u.scheme == "https", let name = u.host?.lowercased(), let p = sqlite3_column_blob(row, 2) else { continue }
            let blob = Array(UnsafeBufferPointer(start: p.assumingMemoryBound(to: UInt8.self), count: Int(sqlite3_column_bytes(row, 2))))
            let host = u.port.map { $0 == 443 ? name : "\(name):\($0)" } ?? name
            guard let password = CookieImport.decrypt(blob, host: host, key: key), !password.isEmpty else { continue }
            out.append(Login(host: host, user: text(1), password: password, changed: sqlite3_column_int64(row, 3)))
        }
        return merge([], out)
    }

    /// Every profile of the source browser, local and account passwords.
    static func readAll(_ dir: URL, key: [UInt8]) -> [Login] {
        var out: [Login] = []
        for p in (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.sorted() ?? [] where p == "Default" || p.hasPrefix("Profile ") {
            for file in ["Login Data", "Login Data For Account"] {
                out = merge(out, read(dir.appendingPathComponent(p).appendingPathComponent(file), key: key))
            }
        }
        return out
    }
}

final class Autofill: NSObject, WKScriptMessageHandler {
    static let world = WKContentWorld.world(name: "flisk-autofill")   // page scripts cannot see or call into it
    private static let name = "fliskAutofill"

    static let detect = """
    addEventListener('click', e => {
      const f = e.composedPath()[0];   // inside open shadow roots too
      if (!e.isTrusted || !(f instanceof HTMLInputElement) || f.value) return;
      const scope = f.form || f.getRootNode();
      const seen = i => i.getClientRects().length > 0 && getComputedStyle(i).visibility !== 'hidden';
      const words = /user|email|login|identifier/i;
      const textual = i => ['text', 'email', 'tel'].includes(i.type) && seen(i);
      const pass = f.type === 'password' ? f : [...scope.querySelectorAll('input[type=password]')].find(seen);
      const named = f.type === 'email' || words.test(f.autocomplete + ' ' + f.name + ' ' + f.id);
      // without a form, a lone password box elsewhere on the page does not make a search box a login field
      if (f !== pass && !(textual(f) && (named || (pass && f.form)))) return;
      const user = f !== pass ? f : [...scope.querySelectorAll('input')].filter(i => textual(i) && (i.compareDocumentPosition(f) & 4)).pop();
      window.fliskFields = { user, pass };
      const r = f.getBoundingClientRect();
      webkit.messageHandlers.fliskAutofill.postMessage({ x: r.left, y: r.bottom });
    }, true);
    """

    static func script() -> WKUserScript { WKUserScript(source: detect, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world) }

    /// Arguments, never string-built: a password is data.
    static let fill = """
    if (location.protocol !== 'https:' || location.host !== host) return false;
    const set = (el, v) => {
      if (!el || !v) return;
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(el, v);
      el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true }));
    };
    const f = window.fliskFields || {};
    set(f.user, user); set(f.pass, password);
    return true;
    """

    static func install(in c: WKUserContentController) {
        c.addUserScript(script())
        c.add(Autofill(), contentWorld: world, name: name)
    }

    private weak var web: WKWebView?
    private var offered: [Login] = []

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard m.frameInfo.isMainFrame, let w = m.webView,
              let at = m.body as? [String: Any], let x = at["x"] as? Double, let y = at["y"] as? Double else { return }
        let origin = m.frameInfo.securityOrigin
        guard origin.protocol == "https" else { return }
        let host = origin.port == 0 || origin.port == 443 ? origin.host : "\(origin.host):\(origin.port)"
        Passwords.forClick { [weak self, weak w] all in
            guard let self = self, let w = w else { return }
            self.offer(Passwords.matches(all, scheme: "https", host: host), in: w, x: x, y: y)
        }
    }

    private func offer(_ logins: [Login], in w: WKWebView, x: Double, y: Double) {
        offered = logins
        guard !offered.isEmpty, w.window != nil else { return }
        web = w
        let menu = NSMenu()
        if AgentControl.shared.isOn {   // never fill while an agent may be watching the page; say why instead of staying silent
            menu.addItem(withTitle: L("autofill.agent_on"), action: nil, keyEquivalent: "").isEnabled = false
            menu.popUp(positioning: nil, at: NSPoint(x: x, y: w.isFlipped ? y : w.bounds.height - y), in: w)
            return
        }
        for (i, l) in offered.enumerated() {
            let item = menu.addItem(withTitle: l.user.isEmpty ? l.host : l.user, action: #selector(pick(_:)), keyEquivalent: "")
            item.target = self; item.tag = i
        }
        menu.popUp(positioning: nil, at: NSPoint(x: x, y: w.isFlipped ? y : w.bounds.height - y), in: w)
    }

    @objc private func pick(_ item: NSMenuItem) {
        guard !AgentControl.shared.isOn, offered.indices.contains(item.tag), let w = web else { return }
        let l = offered[item.tag]
        w.callAsyncJavaScript(Autofill.fill, arguments: ["host": l.host, "user": l.user, "password": l.password], in: nil, in: Autofill.world) { _ in }
    }
}
