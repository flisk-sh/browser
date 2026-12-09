import Cocoa
import Darwin

// Passkey self-test. Serves one page on 127.0.0.1 (a secure context) that acts as the relying party: it registers a
// passkey through navigator.credentials.create, checks the attestationObject (rpId hash, flags, challenge, origin, COSE
// key), signs in with a discoverable get (no allowCredentials), and verifies the ECDSA signature over
// authenticatorData || SHA-256(clientDataJSON) with the registered public key. The check only needs the app's own
// provider: it runs with BROWSER_PASSKEY_TEST=1 (selftest.sh sets it), which skips Touch ID for loopback origins.

/// Loopback HTTP server for one HTML page. Binds 127.0.0.1 on an ephemeral port, answers every GET with the page, and closes.
final class SelfTestPasskeyServer {
    private let lock = NSLock()
    private var clients: [Int32] = []
    private var stopped = false
    private(set) var port: UInt16 = 0
    private let html: String

    init?(_ html: String) {
        self.html = html
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(fd, 8) == 0 else { close(fd); return nil }
        var got = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &got) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        port = UInt16(bigEndian: got.sin_port)
        DispatchQueue.global(qos: .utility).async { self.acceptLoop(fd) }
    }

    var url: URL { URL(string: "http://127.0.0.1:\(port)/")! }

    func stop() {
        lock.lock()
        guard !stopped else { return lock.unlock() }
        stopped = true
        let open = clients
        lock.unlock()
        // wake a blocked accept() with one connection; acceptLoop sees `stopped` and closes the listener
        let wake = socket(AF_INET, SOCK_STREAM, 0)
        if wake >= 0 {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
            _ = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(wake, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            close(wake)
        }
        open.forEach { shutdown($0, SHUT_RDWR) }
    }

    private func acceptLoop(_ fd: Int32) {
        while true {
            lock.lock(); let live = !stopped
            lock.unlock()
            if live {
                let c = accept(fd, nil, nil)
                if c < 0 { continue }
                lock.lock(); let dead = stopped; if !dead { clients.append(c) }
                lock.unlock()
                if dead { close(c); continue }
                DispatchQueue.global(qos: .utility).async { self.serve(c) }
            } else {
                close(fd)
                lock.lock(); let open = clients; clients = []; lock.unlock()
                open.forEach { shutdown($0, SHUT_RDWR); close($0) }
                return
            }
        }
    }

    private func serve(_ c: Int32) {
        var buf = [UInt8](repeating: 0, count: 8192)
        _ = read(c, &buf, buf.count)   // the request line and headers; the page needs nothing from them
        let body = Data(html.utf8)
        let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var out = Data(head.utf8); out.append(body)
        out.withUnsafeBytes { p in
            var sent = 0
            while sent < out.count {
                let n = write(c, p.baseAddress!.advanced(by: sent), out.count - sent)
                if n <= 0 { break }
                sent += n
            }
        }
        lock.lock(); clients.removeAll { $0 == c }; lock.unlock()
        close(c)
    }
}

extension SelfTest {
    static func seedPasskey(_ app: App) {
        register("passkeys-register-and-sign-in") { app, done in
            guard !Passkeys.entitled else { return done(.skip("signed with the Apple entitlement: WebKit's own authenticator is used")) }
            guard Passkeys.testBypass else { return done(.skip("needs BROWSER_PASSKEY_TEST=1 (selftest.sh sets it)")) }
            guard let server = SelfTestPasskeyServer(SelfTest.passkeyPage) else {
                return done(.fail("could not start the loopback relying-party server"))
            }
            app.addTab(url: server.url)
            let t = app.tab
            func finish(_ o: Outcome) {
                server.stop()
                done(o)
            }
            waitLoaded(t, tries: 100) {
                func poll(_ left: Int) {
                    guard left > 0 else { return finish(.fail("no result from the passkey test page within 8s")) }
                    t.web.evaluateJavaScript("window.__pkTest ? JSON.stringify(window.__pkTest) : ''") { v, _ in
                        let s = v as? String ?? ""
                        guard !s.isEmpty else {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { poll(left - 1) }
                            return
                        }
                        guard let d = s.data(using: .utf8), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
                            return finish(.fail("the test page's result was not JSON"))
                        }
                        if o["ok"] as? Bool == true {
                            finish(.pass(o["detail"] as? String ?? "attestation and assertion verified"))
                        } else {
                            finish(.fail(o["error"] as? String ?? "the test page reported a failure"))
                        }
                    }
                }
                poll(40)
            }
        }
    }

    static func seedPasskeyNoKey(_ app: App) {
        register("passkeys-security-key-request-says-why") { app, done in
            guard !Passkeys.entitled else { return done(.skip("signed with the Apple entitlement: WebKit's own authenticator is used")) }
            guard let server = SelfTestPasskeyServer(SelfTest.noKeyPage) else {
                return done(.fail("could not start the loopback relying-party server"))
            }
            ToastCenter.dismiss(id: Passkeys.noKeyToast)
            app.addTab(url: server.url)
            let t = app.tab
            func finish(_ o: Outcome) {
                server.stop()
                ToastCenter.dismiss(id: Passkeys.noKeyToast)
                done(o)
            }
            waitLoaded(t, tries: 100) {
                func poll(_ left: Int) {
                    guard left > 0 else { return finish(.fail("no result from the test page within 8s")) }
                    t.web.evaluateJavaScript("window.__pkTest ? JSON.stringify(window.__pkTest) : ''") { v, _ in
                        let s = v as? String ?? ""
                        guard !s.isEmpty else {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { poll(left - 1) }
                            return
                        }
                        guard s.contains("NotAllowedError") else { return finish(.fail("the page got \(s), not a NotAllowedError")) }
                        guard ToastCenter.isShowing(id: Passkeys.noKeyToast) else {
                            return finish(.fail("the request for a security key was refused without a word to the person"))
                        }
                        finish(.pass("a security key request is refused and says why"))
                    }
                }
                poll(40)
            }
        }
    }

    /// A page that asks for a credential this browser does not hold, as a site does for a hardware security key. It leaves
    /// rpId out, as npm does: WebAuthn then uses the page's own host.
    static let noKeyPage = #"""
    <!doctype html><html><head><meta charset="utf-8"><title>Security key test</title></head><body><script>
    navigator.credentials.get({ publicKey: { challenge: crypto.getRandomValues(new Uint8Array(32)), allowCredentials: [{ type: 'public-key', id: crypto.getRandomValues(new Uint8Array(64)), transports: ['usb'] }],
      userVerification: 'discouraged', timeout: 5000 } })
      .then(function () { window.__pkTest = 'resolved'; }, function (e) { window.__pkTest = e.name; });
    </script></body></html>
    """#

    private static func waitLoaded(_ t: Tab, tries: Int, _ done: @escaping () -> Void) {
        if !t.web.isLoading && (t.web.url?.host == "127.0.0.1") { return done() }
        guard tries > 0 else { return done() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { waitLoaded(t, tries: tries - 1, done) }
    }

    /// The relying-party page. Plain JS, ES2017; runs in the browser's own web view.
    static let passkeyPage = #"""
    <!doctype html><html><head><meta charset="utf-8"><title>Passkey test</title></head><body>
    <h1>Passkey test</h1><pre id="log"></pre>
    <script>
    (function () {
      var log = document.getElementById('log');
      function say(s) { log.textContent += s + "\n"; }
      function done(o) { window.__pkTest = o; say(o.ok ? "OK " + o.detail : "FAIL " + o.error); }
      function u8(x) { return new Uint8Array(x); }
      function b64u(a) { var s = ''; for (var i = 0; i < a.length; i++) s += String.fromCharCode(a[i]); return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''); }
      function cat(a, b) { var o = new Uint8Array(a.length + b.length); o.set(a); o.set(b, a.length); return o; }
      async function sha(d) { return u8(await crypto.subtle.digest('SHA-256', d)); }

      // The smallest CBOR reader this page needs: ints, byte strings, text strings, arrays, maps.
      function cbor(a) {
        var i = 0;
        function head() {
          var b = a[i++], m = b >> 5, n = b & 31;
          if (n === 24) n = a[i++];
          else if (n === 25) { n = (a[i] << 8) | a[i + 1]; i += 2; }
          else if (n === 26) { n = ((a[i] << 24) >>> 0) + (a[i + 1] << 16) + (a[i + 2] << 8) + a[i + 3]; i += 4; }
          else if (n === 27) throw new Error('CBOR: 64-bit length unsupported');
          return [m, n];
        }
        function val() {
          var h = head(), m = h[0], n = h[1], o, k, j;
          if (m === 0) return n;
          if (m === 1) return -1 - n;
          if (m === 2) { o = a.slice(i, i + n); i += n; return o; }
          if (m === 3) { o = new TextDecoder().decode(a.slice(i, i + n)); i += n; return o; }
          if (m === 4) { o = []; for (j = 0; j < n; j++) o.push(val()); return o; }
          if (m === 5) { o = {}; for (j = 0; j < n; j++) { k = val(); o[k] = val(); } return o; }
          throw new Error('CBOR: major type ' + m);
        }
        return val();
      }

      // WebCrypto verifies ECDSA with raw r||s; the authenticator signs DER.
      function derToRaw(d) {
        var i = 0;
        if (d[i++] !== 0x30) throw new Error('signature is not DER');
        var len = d[i++]; if (len & 0x80) i += len & 0x7f;
        if (d[i++] !== 0x02) throw new Error('DER: no r');
        var rl = d[i++], r = d.slice(i, i += rl);
        if (d[i++] !== 0x02) throw new Error('DER: no s');
        var sl = d[i++], s = d.slice(i, i += sl);
        function trim(z) {
          while (z.length > 32 && z[0] === 0) z = z.slice(1);
          while (z.length < 32) z = cat(new Uint8Array([0]), z);
          return z;
        }
        return cat(trim(r), trim(s));
      }

      async function run() {
        try {
          var rp = location.hostname;
          var userID = crypto.getRandomValues(new Uint8Array(16));
          var c1 = crypto.getRandomValues(new Uint8Array(32));
          var created = await navigator.credentials.create({ publicKey: {
            challenge: c1, rp: { id: rp, name: 'Flisk passkey test' },
            user: { id: userID, name: 'test@example.com', displayName: 'Passkey test' },
            pubKeyCredParams: [{ type: 'public-key', alg: -7 }],
            authenticatorSelection: { userVerification: 'required', residentKey: 'required' },
            attestation: 'none', timeout: 30000 } });
          if (!created || !created.response) throw new Error('create returned no credential');
          var cd = u8(created.response.clientDataJSON);
          var ao = cbor(u8(created.response.attestationObject));
          var cdj = JSON.parse(new TextDecoder().decode(cd));
          if (cdj.type !== 'webauthn.create') throw new Error('clientData type ' + cdj.type);
          if (cdj.challenge !== b64u(c1)) throw new Error('challenge mismatch');
          if (cdj.origin !== location.origin) throw new Error('origin mismatch: ' + cdj.origin);
          var ad = ao.authData;
          if (!(ad[32] & 0x01) || !(ad[32] & 0x04) || !(ad[32] & 0x40)) throw new Error('flags ' + ad[32]);
          var idLen = (ad[53] << 8) | ad[54], credId = ad.slice(55, 55 + idLen);
          var cose = cbor(ad.slice(55 + idLen));
          if (b64u(u8(created.rawId)) !== b64u(credId)) throw new Error('rawId does not match the attested id');
          var rpHash = await sha(new TextEncoder().encode(rp));
          for (var i = 0; i < 32; i++) if (ad[i] !== rpHash[i]) throw new Error('rpIdHash mismatch');
          if (cose[1] !== 2 || cose[3] !== -7 || cose[-1] !== 1) throw new Error('unexpected COSE key');
          var pub = await crypto.subtle.importKey('jwk', { kty: 'EC', crv: 'P-256', x: b64u(cose[-2]), y: b64u(cose[-3]), ext: true },
            { name: 'ECDSA', namedCurve: 'P-256' }, false, ['verify']);

          // discoverable sign-in: no allowCredentials, the app picks the stored credential
          var c2 = crypto.getRandomValues(new Uint8Array(32));
          var got = await navigator.credentials.get({ publicKey: {
            challenge: c2, rpId: rp, userVerification: 'required', timeout: 30000 } });
          var cd2 = u8(got.response.clientDataJSON), ad2 = u8(got.response.authenticatorData), sig = u8(got.response.signature);
          var cdj2 = JSON.parse(new TextDecoder().decode(cd2));
          if (cdj2.type !== 'webauthn.get') throw new Error('assertion type ' + cdj2.type);
          if (cdj2.challenge !== b64u(c2)) throw new Error('assertion challenge mismatch');
          if (!(ad2[32] & 0x01) || !(ad2[32] & 0x04)) throw new Error('assertion flags ' + ad2[32]);
          if (b64u(u8(got.rawId)) !== b64u(credId)) throw new Error('assertion used a different credential');
          var signed = cat(ad2, await sha(cd2));
          var good = await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, pub, derToRaw(sig), signed);
          if (!good) throw new Error('the assertion signature did not verify');
          var uh = got.response.userHandle ? u8(got.response.userHandle) : null;
          if (!uh || b64u(uh) !== b64u(userID)) throw new Error('userHandle does not match the registered user');

          done({ ok: true, detail: 'attestation and discoverable assertion verified for ' + rp });
        } catch (e) {
          done({ ok: false, error: String((e && e.message) || e) });
        }
      }
      run();
    })();
    </script></body></html>
    """#
}
