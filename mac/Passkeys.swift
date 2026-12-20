import Cocoa
import WebKit
import CryptoKit
import LocalAuthentication
import Security

// Passkeys (WebAuthn) in WKWebView.
//
// WKWebView itself can only do WebAuthn for every site when the app is signed with the restricted entitlement
// com.apple.developer.web-browser.public-key-credential (Apple grants it on request; build.sh signs it in when PROFILE is set).
// Without it navigator.credentials.create/get fail for sites outside the app's own associated domains, while
// PublicKeyCredential still exists, so sites offer passkeys and then fail or show "partial passkey support".
//
// This file is the local passkey provider the secrets design (ADR-0007, ADR-0015) assumes: the browser answers WebAuthn
// itself instead of waiting for Apple. A user script at document start replaces navigator.credentials.create/get for
// public-key requests and sends the options here over the "passkey" message handler. The app asks the person (Touch ID or
// the login password), makes the P-256 key in the Keychain, builds the attestation and assertion, and hands back the
// bytes the page expects. Keys never leave the Keychain; a credential's public metadata is one JSON file per profile.
//
// Security rules, enforced here and not in the page:
//   - rpId must equal the top-level host or be a domain suffix of it, so a page can never ask for github.com's credentials.
//   - clientDataJSON.origin is the real top-level origin from the web view, never what the page claims.
//   - Every create and get needs a fresh user verification (deviceOwnerAuthentication), unless the request says
//     userVerification "discouraged".
//   - Private windows keep credentials in memory only.
// With the Apple entitlement the script is not injected at all, and WebKit's own platform authenticator is used.

final class Passkeys: NSObject, WKScriptMessageHandler {
    static let name = "passkey"
    static let noKeyToast = "passkey-none"
    static let entitlement = "com.apple.developer.web-browser.public-key-credential"
    fileprivate static let keychainScope = "si.flisk.browser.passkey"
    /// AAGUID of the Flisk browser authenticator. Stable, so relying parties see one consistent authenticator.
    static let aaguid = Data([0xF1, 0x15, 0x7B, 0x00, 0x00, 0x00, 0x40, 0x00, 0x80, 0x00, 0x46, 0x4C, 0x49, 0x53, 0x4B, 0x01])
    /// The self-test runs without a person at the keyboard; it may skip the Touch ID prompt, but only for loopback origins.
    static var testBypass: Bool { ProcessInfo.processInfo.environment["BROWSER_PASSKEY_TEST"] == "1" }

    private weak var app: App?
    private var store: PasskeyStore?

    /// True when this build carries the browser passkey entitlement (and so the OS lets every site use passkeys itself).
    static var entitled: Bool {
        guard let task = SecTaskCreateFromSelf(nil),
              let v = SecTaskCopyValueForEntitlement(task, entitlement as CFString, nil) else { return false }
        return (v as? Bool) == true
    }

    // MARK: install

    /// Wires the provider for one window. `file` is nil in a private window, whose credentials never touch disk.
    func install(in u: WKUserContentController, app: App, profile: Profile, privateMode: Bool) {
        self.app = app
        // Test runs keep everything in memory too: their keys are not in the Keychain, so stale metadata must not survive.
        let inMemory = privateMode || Passkeys.testBypass
        self.store = PasskeyStore(file: inMemory ? nil : ProfileStore.shared.passkeyFile(profile), scope: profile.id.uuidString)
        u.add(self, name: Passkeys.name)
        u.addUserScript(Passkeys.script())
    }

    /// The page-side half: replaces the two credential calls and answers the capability probes sites use to decide
    /// whether to offer passkeys at all. Empty when the entitlement is present, because WebKit does the real thing then.
    static func script() -> WKUserScript {
        WKUserScript(source: entitled ? "" : js, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }

    private static let js = #"""
    (function () {
      if (window.__fliskPasskey) return;
      var H = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.passkey;
      if (!H || !navigator.credentials) return;

      function b64(buf) {
        var b = "", u = new Uint8Array(buf);
        for (var i = 0; i < u.length; i++) b += String.fromCharCode(u[i]);
        return btoa(b);
      }
      function b64u(buf) { return b64(buf).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, ""); }
      function ab(s) {
        if (!s) return null;
        var bin = atob(s), u = new Uint8Array(bin.length);
        for (var i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i);
        return u.buffer;
      }
      function asB64(x) {
        if (x == null) return null;
        if (typeof x === "string") return x;
        return b64u(x);
      }
      function domError(d) { return new DOMException(d.message || d.name, d.name || "NotAllowedError"); }

      var pending = {}, seq = 0;
      window.__fliskPasskey = {
        reply: function (id, json) {
          var p = pending[id];
          if (!p) return;
          delete pending[id];
          var d;
          try { d = JSON.parse(json); } catch (e) { d = { ok: false, name: "UnknownError", message: "bad reply" }; }
          if (d.ok) p.resolve(d); else p.reject(domError(d));
        },
        call: function (req) {
          var id = "p" + (++seq) + "-" + Math.random().toString(36).slice(2);
          return new Promise(function (resolve, reject) {
            pending[id] = { resolve: resolve, reject: reject };
            req.id = id;
            try { H.postMessage(req); } catch (e) { delete pending[id]; reject(domError({ name: "NotAllowedError", message: String(e) })); }
          });
        }
      };

      var creds = navigator.credentials, baseCreate = creds.create, baseGet = creds.get;

      creds.create = function (options) {
        var pk = options && options.publicKey;
        if (!pk) return baseCreate.apply(creds, arguments);
        var params = (pk.pubKeyCredParams || []).filter(function (p) { return p.type === "public-key" && p.alg === -7; });
        if (!params.length) {
          return Promise.reject(new DOMException("This browser's passkeys use ES256 only.", "NotSupportedError"));
        }
        var sel = pk.authenticatorSelection || {};
        var req = {
          op: "create", rpId: (pk.rp && pk.rp.id) || location.hostname, challenge: asB64(pk.challenge),
          user: { id: asB64(pk.user.id), name: pk.user.name || "", displayName: pk.user.displayName || pk.user.name || "" },
          exclude: (pk.excludeCredentials || []).map(function (c) { return asB64(c.id); }),
          uv: sel.userVerification || "preferred",
          resident: sel.residentKey || (sel.requireResidentKey ? "required" : "preferred"),
          attestation: pk.attestation || "none"
        };
        var p = window.__fliskPasskey.call(req);
        if (pk.signal) {
          if (pk.signal.aborted) return Promise.reject(new DOMException("Aborted", "AbortError"));
          pk.signal.addEventListener("abort", function () { /* the native side finishes anyway; the page sees AbortError */ });
        }
        return p.then(function (r) {
          var raw = ab(r.credentialId), cd = ab(r.clientDataJSON), ao = ab(r.attestationObject), ad = ab(r.authenticatorData);
          var response = {
            clientDataJSON: cd, attestationObject: ao,
            getTransports: function () { return ["internal"]; },
            getPublicKey: function () { return ab(r.publicKey); },
            getPublicKeyAlgorithm: function () { return -7; },
            getAuthenticatorData: function () { return ad; }
          };
          return {
            id: b64u(raw), rawId: raw, type: "public-key", authenticatorAttachment: "platform", response: response,
            getClientExtensionResults: function () { return { credProps: { rk: true } }; },
            toJSON: function () {
              return { id: this.id, rawId: b64u(raw), type: "public-key", authenticatorAttachment: "platform",
                clientExtensionResults: this.getClientExtensionResults(),
                response: { clientDataJSON: b64u(cd), attestationObject: b64u(ao), transports: ["internal"] } };
            }
          };
        });
      };

      creds.get = function (options) {
        var pk = options && options.publicKey;
        if (!pk || options.mediation === "conditional") {
          // Conditional (autofill) mediation stays pending, as in a browser with no autofill passkey UI.
          return options && options.mediation === "conditional" ? new Promise(function () {}) : baseGet.apply(creds, arguments);
        }
        var req = {
          op: "get", rpId: pk.rpId || location.hostname, challenge: asB64(pk.challenge),
          allow: (pk.allowCredentials || []).map(function (c) { return asB64(c.id); }),
          uv: pk.userVerification || "preferred"
        };
        return window.__fliskPasskey.call(req).then(function (r) {
          var raw = ab(r.credentialId), cd = ab(r.clientDataJSON), ad = ab(r.authenticatorData), sig = ab(r.signature);
          var response = {
            clientDataJSON: cd, authenticatorData: ad, signature: sig,
            userHandle: r.userHandle ? ab(r.userHandle) : null
          };
          return {
            id: b64u(raw), rawId: raw, type: "public-key", authenticatorAttachment: "platform", response: response,
            getClientExtensionResults: function () { return {}; },
            toJSON: function () {
              return { id: this.id, rawId: b64u(raw), type: "public-key", authenticatorAttachment: "platform",
                clientExtensionResults: {},
                response: { clientDataJSON: b64u(cd), authenticatorData: b64u(ad), signature: b64u(sig),
                  userHandle: r.userHandle || null } };
            }
          };
        });
      };

      // Capability probes. GitHub and other sites read these before offering a passkey button, and a plain assignment
      // is not enough if the engine made the static non-writable, so define it too.
      function patch(target, name, fn) {
        try { target[name] = fn; } catch (e) {}
        if (target[name] !== fn) { try { Object.defineProperty(target, name, { value: fn, configurable: true, writable: true }); } catch (e) {} }
      }
      var PC = window.PublicKeyCredential;
      if (PC) {
        patch(PC, "isUserVerifyingPlatformAuthenticatorAvailable", function () { return Promise.resolve(true); });
        patch(PC, "isConditionalMediationAvailable", function () { return Promise.resolve(false); });
        patch(PC, "getClientCapabilities", function () {
          return Promise.resolve({ passkeyPlatformAuthenticator: true, userVerifyingPlatformAuthenticator: true,
            conditionalCreate: false, conditionalGet: false, hybridTransport: false,
            relatedOrigins: false, signalAllAcceptedCredentials: false, signalCurrentUserDetails: false,
            signalUnknownCredential: false });
        });
      }
      // `PublicKeyCredential` must look like a full implementation to a page that does `typeof`.
      try {
        if (window.PublicKeyCredential && !("isUserVerifyingPlatformAuthenticatorAvailable" in window.PublicKeyCredential)) {
          Object.defineProperty(window.PublicKeyCredential, "isUserVerifyingPlatformAuthenticatorAvailable",
                                { value: function () { return Promise.resolve(true); }, configurable: true });
        }
      } catch (e) {}
    })();
    """#

    // MARK: message handler

    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let b = m.body as? [String: Any], let id = b["id"] as? String, let op = b["op"] as? String,
              let web = m.webView, let page = web.url else { return }
        guard let origin = Passkeys.origin(page), let scheme = page.scheme?.lowercased(),
              scheme == "https" || Passkeys.isLoopback(page.host) else {
            return reply(web, id, error: "SecurityError", "Passkeys need an https page.")
        }
        let rpId = (b["rpId"] as? String ?? "").lowercased()
        let host = (page.host ?? "").lowercased()
        guard !rpId.isEmpty, host == rpId || host.hasSuffix("." + rpId) else {
            return reply(web, id, error: "SecurityError", "The page cannot use passkeys for \(rpId.isEmpty ? "that domain" : rpId).")
        }
        guard let store = store else { return reply(web, id, error: "NotAllowedError", "No passkey store for this window.") }
        let challenge = b["challenge"] as? String ?? ""
        guard !challenge.isEmpty else { return reply(web, id, error: "NotSupportedError", "The request has no challenge.") }
        let venv = Passkeys.isLoopback(page.host) && Passkeys.testBypass

        switch op {
        case "create":
            guard let user = b["user"] as? [String: Any], let userID = user["id"] as? String,
                  let userName = user["name"] as? String else {
                return reply(web, id, error: "NotSupportedError", "The request has no user.")
            }
            create(web: web, id: id, store: store, rpId: rpId, origin: origin, challenge: challenge,
                   userID: userID, userName: userName, displayName: user["displayName"] as? String ?? userName,
                   exclude: b["exclude"] as? [String] ?? [], bypass: venv, host: host)
        case "get":
            get(web: web, id: id, store: store, rpId: rpId, origin: origin, challenge: challenge,
                allow: b["allow"] as? [String] ?? [], bypass: venv, host: host)
        default:
            reply(web, id, error: "NotSupportedError", "Unknown passkey operation.")
        }
    }

    // MARK: create

    private func create(web: WKWebView, id: String, store: PasskeyStore, rpId: String, origin: String, challenge: String,
                        userID: String, userName: String, displayName: String, exclude: [String],
                        bypass: Bool, host: String) {
        if !exclude.isEmpty, store.creds.contains(where: { $0.rpId == rpId && exclude.contains($0.id) }) {
            return reply(web, id, error: "InvalidStateError", "This passkey is already registered for \(rpId).")
        }
        userCheck(bypass: bypass, host: host) { [weak self] context in
            guard let self else { return }
            guard let context else { return self.reply(web, id, error: "NotAllowedError", "Passkey creation was cancelled.") }
            var random = Data(count: 32)
            let filled = random.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
            guard filled == errSecSuccess else {
                return self.reply(web, id, error: "UnknownError", "Could not make a credential id.")
            }
            let credID = Passkeys.b64url(random)
            guard let (key, isPersistent) = store.makeKey(credID, ephemeral: bypass) else {
                return self.reply(web, id, error: "UnknownError", "Could not make a key.")
            }
            _ = context   // the key is created under its own access control; the prompt above is the user verification
            guard let publicKey = Passkeys.publicKey(of: key), let cose = Passkeys.coseKey(publicKey),
                  let clientData = Passkeys.clientData(type: "webauthn.create", challenge: challenge, origin: origin) else {
                return self.reply(web, id, error: "UnknownError", "Could not assemble the attestation.")
            }
            let cred = PasskeyCredential(id: credID, rpId: rpId, userHandle: userID, userName: userName,
                                         displayName: displayName, created: Date().timeIntervalSince1970, signCount: 0)
            let authData = Passkeys.authData(rpId: rpId, flags: 0x05, signCount: 0, attested: random, cose: cose)
            let attestation = Passkeys.cborMap([("fmt", Passkeys.cborText("none")),
                                                ("attStmt", Passkeys.cborMap([])),
                                                ("authData", Passkeys.cborBytes(authData))])
            store.creds.append(cred)
            store.rememberKey(credID, key, persistent: isPersistent)
            store.save()
            self.reply(web, id, payload: ["ok": true, "credentialId": Passkeys.b64(random),
                                          "clientDataJSON": Passkeys.b64(clientData),
                                          "attestationObject": Passkeys.b64(attestation),
                                          "authenticatorData": Passkeys.b64(authData),
                                          "publicKey": Passkeys.b64(cose), "transports": ["internal"]])
        }
    }

    // MARK: get

    private func get(web: WKWebView, id: String, store: PasskeyStore, rpId: String, origin: String, challenge: String,
                     allow: [String], bypass: Bool, host: String) {
        let candidates = store.creds.filter { $0.rpId == rpId && (allow.isEmpty || allow.contains($0.id)) }
        guard !candidates.isEmpty else {
            // A site asking for a hardware security key (npm, GitHub) lands here: with nothing said the button looks dead.
            // Shown on every attempt: the toast has one id, so a second attempt replaces it instead of stacking.
            let page = web.url
            ToastCenter.show(ToastSpec(body: L("passkey.nokey_body", ["host": host]), actionTitle: L("passkey.fail_action"),
                                       action: { if let p = page { Passkeys.openInSystemBrowser(p) } }, id: Passkeys.noKeyToast))
            return reply(web, id, error: "NotAllowedError", "No passkey for \(rpId) is saved in this browser.")
        }
        choose(candidates, host: host, web: web.window) { [weak self] chosen in
            guard let self else { return }
            guard let cred = chosen else { return self.reply(web, id, error: "NotAllowedError", "No passkey was chosen.") }
            self.userCheck(bypass: bypass, host: host) { context in
                guard let context else { return self.reply(web, id, error: "NotAllowedError", "Passkey sign-in was cancelled.") }
                guard let key = store.key(cred.id, context: context) else {
                    return self.reply(web, id, error: "NotAllowedError", "The passkey key is not available.")
                }
                guard let clientData = Passkeys.clientData(type: "webauthn.get", challenge: challenge, origin: origin) else {
                    return self.reply(web, id, error: "UnknownError", "Could not assemble the assertion.")
                }
                let count = (store.creds.first { $0.id == cred.id }?.signCount ?? cred.signCount) + 1
                let authData = Passkeys.authData(rpId: rpId, flags: 0x05, signCount: count, attested: nil, cose: nil)
                let digest = Data(SHA256.hash(data: clientData))
                var toSign = authData; toSign.append(digest)
                var err: Unmanaged<CFError>?
                guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256,
                                                           toSign as CFData, &err) as Data? else {
                    return self.reply(web, id, error: "UnknownError", "Could not sign the assertion.")
                }
                if let i = store.creds.firstIndex(where: { $0.id == cred.id }) {
                    store.creds[i].signCount = count
                    store.save()
                }
                self.reply(web, id, payload: ["ok": true, "credentialId": Passkeys.b64(Passkeys.b64urlDecode(cred.id) ?? Data()),
                                              "clientDataJSON": Passkeys.b64(clientData),
                                              "authenticatorData": Passkeys.b64(authData),
                                              "signature": Passkeys.b64(signature),
                                              "userHandle": Passkeys.b64(Passkeys.b64urlDecode(cred.userHandle) ?? Data())])
            }
        }
    }

    // MARK: user verification

    /// Every create and get asks the person, also when the page asks for "discouraged" verification: the Keychain item
    /// cannot ask by itself in this build (see makeKey), and the reply tells the site the person was verified.
    private func userCheck(bypass: Bool, host: String, _ done: @escaping (LAContext?) -> Void) {
        if bypass { return done(LAContext()) }
        let context = LAContext()
        context.localizedReason = L("passkey.verify_reason", ["host": host])
        context.localizedCancelTitle = L("passkey.choose_cancel")
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return done(nil)
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: L("passkey.verify_reason", ["host": host])) { ok, _ in
            DispatchQueue.main.async { done(ok ? context : nil) }
        }
    }

    /// The account picker for a discoverable sign-in. One credential is used without asking; several show a sheet.
    private func choose(_ list: [PasskeyCredential], host: String, web: NSWindow?, _ done: @escaping (PasskeyCredential?) -> Void) {
        if list.count == 1 || (Passkeys.testBypass && Passkeys.isLoopback(host)) { return done(list.first) }
        let alert = NSAlert()
        alert.messageText = L("passkey.choose_title", ["host": host])
        alert.informativeText = L("passkey.choose_body", ["host": host])
        let pop = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26), pullsDown: false)
        for c in list { pop.addItem(withTitle: c.userName.isEmpty ? c.displayName : c.userName) }
        alert.accessoryView = pop
        alert.addButton(withTitle: L("passkey.choose_use"))
        alert.addButton(withTitle: L("passkey.choose_cancel"))
        let pick = { (r: NSApplication.ModalResponse) in
            done(r == .alertFirstButtonReturn ? list[max(0, min(list.count - 1, pop.indexOfSelectedItem))] : nil)
        }
        if let w = web { alert.beginSheetModal(for: w) { pick($0) } } else { pick(alert.runModal()) }
    }

    // MARK: reply

    private func reply(_ web: WKWebView, _ id: String, error name: String, _ message: String) {
        reply(web, id, payload: ["ok": false, "name": name, "message": message])
    }

    private func reply(_ web: WKWebView, _ id: String, payload: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: payload), let json = String(data: d, encoding: .utf8),
              let q1 = Passkeys.quote(id), let q2 = Passkeys.quote(json) else { return }
        web.evaluateJavaScript("window.__fliskPasskey && window.__fliskPasskey.reply(\(q1), \(q2))") { _, _ in }
    }

    /// Drops a removed profile's keys. The metadata file is deleted with the profile folder; the Keychain items are not.
    static func forgetKeys(scope: String, in file: URL?) {
        guard let file, let d = try? Data(contentsOf: file),
              let list = try? JSONDecoder().decode([PasskeyCredential].self, from: d) else { return }
        for c in list {
            let q: [String: Any] = [kSecClass as String: kSecClassKey,
                                    kSecAttrApplicationTag as String: Data("\(keychainScope).\(scope).\(c.id)".utf8)]
            SecItemDelete(q as CFDictionary)
        }
    }

    /// Opens the page in another browser. If this app is the default browser, Safari is used so the link cannot loop back here.
    static func openInSystemBrowser(_ u: URL) {
        let ws = NSWorkspace.shared
        var app = ws.urlForApplication(toOpen: u)
        if let a = app, Bundle(url: a)?.bundleIdentifier == Bundle.main.bundleIdentifier { app = ws.urlForApplication(withBundleIdentifier: "com.apple.Safari") }
        if let a = app { ws.open([u], withApplicationAt: a, configuration: NSWorkspace.OpenConfiguration()) } else { ws.open(u) }
    }

    // MARK: helpers

    private static func quote(_ s: String) -> String? {
        guard let d = try? JSONSerialization.data(withJSONObject: [s]), let o = String(data: d, encoding: .utf8), o.count >= 2 else { return nil }
        return String(o.dropFirst().dropLast())
    }

    static func b64(_ d: Data) -> String { d.base64EncodedString() }

    static func b64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func pad(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return t
    }

    static func b64urlDecode(_ s: String) -> Data? { Data(base64Encoded: pad(s)) }

    static func isLoopback(_ host: String?) -> Bool {
        guard let h = host?.lowercased() else { return false }
        return h == "localhost" || h == "127.0.0.1" || h == "::1" || h.hasSuffix(".localhost")
    }

    /// The real top-level origin: scheme, host and a non-default port.
    static func origin(_ u: URL) -> String? {
        guard let scheme = u.scheme?.lowercased(), let host = u.host?.lowercased() else { return nil }
        var s = "\(scheme)://\(host)"
        if let port = u.port, !((scheme == "https" && port == 443) || (scheme == "http" && port == 80)) { s += ":\(port)" }
        return s
    }

    static func clientData(type: String, challenge: String, origin: String) -> Data? {
        let o: [String: Any] = ["type": type, "challenge": challenge, "origin": origin, "crossOrigin": false]
        return try? JSONSerialization.data(withJSONObject: o)
    }

    /// authData: rpId hash, flags, counter, and — on create — the attested credential data.
    static func authData(rpId: String, flags: UInt8, signCount: UInt32, attested: Data?, cose: Data?) -> Data {
        var out = Data(SHA256.hash(data: Data(rpId.utf8)))
        var f = flags
        if attested != nil { f |= 0x40 }   // AT: attested credential data follows
        out.append(f)
        var c = signCount.bigEndian
        withUnsafeBytes(of: &c) { out.append(contentsOf: $0) }
        if let attested, let cose {
            out.append(aaguid)
            var len = UInt16(attested.count).bigEndian
            withUnsafeBytes(of: &len) { out.append(contentsOf: $0) }
            out.append(attested)
            out.append(cose)
        }
        return out
    }

    static func publicKey(of key: SecKey) -> SecKey? { SecKeyCopyPublicKey(key) }

    /// COSE_Key for ES256 over P-256, from the key's X9.63 representation.
    static func coseKey(_ publicKey: SecKey) -> Data? {
        var err: Unmanaged<CFError>?
        guard let ext = SecKeyCopyExternalRepresentation(publicKey, &err) as Data?, ext.count == 65, ext.first == 0x04 else { return nil }
        let x = ext.subdata(in: 1..<33), y = ext.subdata(in: 33..<65)
        return cborMap([(1, cborInt(2)), (3, cborInt(-7)), (-1, cborInt(1)), (-2, cborBytes(x)), (-3, cborBytes(y))])
    }

    // MARK: CBOR (the small subset attestation needs: maps, ints, byte and text strings)

    static func cborMap(_ pairs: [(Any, Data)]) -> Data {
        var out = cborHead(0xA0, pairs.count)
        for (k, v) in pairs {
            if let i = k as? Int { out.append(cborInt(i)) } else if let s = k as? String { out.append(cborText(s)) }
            out.append(v)
        }
        return out
    }

    static func cborInt(_ v: Int) -> Data {
        v >= 0 ? cborHead(0x00, v) : cborHead(0x20, -1 - v)
    }

    static func cborBytes(_ d: Data) -> Data { cborHead(0x40, d.count) + d }

    static func cborText(_ s: String) -> Data { let d = Data(s.utf8); return cborHead(0x60, d.count) + d }

    private static func cborHead(_ major: UInt8, _ n: Int) -> Data {
        if n < 24 { return Data([major | UInt8(n)]) }
        if n < 0x100 { return Data([major | 24, UInt8(n)]) }
        if n < 0x10000 { return Data([major | 25, UInt8(n >> 8), UInt8(n & 0xFF)]) }
        return Data([major | 26, UInt8((n >> 24) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)])
    }
}

// MARK: - storage

struct PasskeyCredential: Codable {
    var id: String            // base64url
    var rpId: String
    var userHandle: String    // base64url, as the site gave it
    var userName: String
    var displayName: String
    var created: TimeInterval
    var signCount: UInt32
}

/// One profile's credentials. Persistent windows keep the public metadata in a JSON file and every private key in the
/// Keychain under an access control that asks for the person; private windows keep both in memory for the window's life.
final class PasskeyStore {
    var creds: [PasskeyCredential] = []
    private let file: URL?
    private let scope: String
    private var memory: [String: SecKey] = [:]

    init(file: URL?, scope: String) {
        self.file = file
        self.scope = scope
        if let file, let d = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([PasskeyCredential].self, from: d) {
            creds = list
        }
    }

    func save() {
        guard let file, let d = try? JSONEncoder().encode(creds) else { return }
        try? d.write(to: file, options: .atomic)
    }

    private func tag(_ id: String) -> Data { Data("\(Passkeys.keychainScope).\(scope).\(id)".utf8) }

    /// What the Keychain is asked for: a permanent P-256 key, on this device only, usable while the Mac is unlocked. There
    /// is no SecAccessControl (.userPresence) on it: an ad-hoc signed build has no team identifier, so such an item is
    /// refused with errSecMissingEntitlement. The app asks for Touch ID itself before every create and get instead
    /// (userCheck), and the key still never leaves the Keychain.
    private static func keychainKey(tag: Data) -> [String: Any] {
        [kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
         kSecAttrKeySizeInBits as String: 256,
         kSecPrivateKeyAttrs as String: [kSecAttrIsPermanent as String: true,
                                         kSecAttrApplicationTag as String: tag,
                                         kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]]
    }

    /// A new P-256 key for a credential. Returns whether it lives in the Keychain (false: memory only).
    /// `ephemeral` keeps the key out of the Keychain: a private window, or the self-test, which has nobody to answer a prompt.
    func makeKey(_ id: String, ephemeral: Bool = false) -> (SecKey, Bool)? {
        if file == nil || ephemeral {
            let attrs: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
                                        kSecAttrKeySizeInBits as String: 256]
            var err: Unmanaged<CFError>?
            guard let key = SecKeyCreateRandomKey(attrs as CFDictionary, &err) else { return nil }
            return (key, false)
        }
        var err: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(PasskeyStore.keychainKey(tag: tag(id)) as CFDictionary, &err) else {
            if let e = err?.takeRetainedValue() { NSLog("passkey: key creation failed: %@", String(describing: e)) }
            return nil
        }
        return (key, true)
    }

    func rememberKey(_ id: String, _ key: SecKey, persistent: Bool) { if !persistent { memory[id] = key } }

    func key(_ id: String, context: LAContext?) -> SecKey? {
        if let k = memory[id] { return k }
        var q: [String: Any] = [kSecClass as String: kSecClassKey,
                                kSecAttrApplicationTag as String: tag(id),
                                kSecReturnRef as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        if let context { q[kSecUseAuthenticationContext as String] = context }
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess else { return nil }
        return (item as! SecKey)
    }
}
