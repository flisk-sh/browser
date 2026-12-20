import Cocoa
import WebKit
import CommonCrypto
import SQLite3

// Sign-ins from a Chromium browser (Dia, Chrome, Arc): its cookies, decrypted with the key it keeps in the Keychain.
// Only when the person ticks the box; macOS asks before the key is given out. Cookies go into a new profile and nowhere
// else: no file, no log, no network. Saved passwords are separate (Autofill.swift).

enum CookieImport {
    /// (cookie database folder under Application Support, Keychain service)
    static func source(_ b: BrowserImport) -> (dir: String, service: String)? {
        switch b {
        case .dia: return ("Dia/User Data", "Dia Safe Storage")
        case .chrome: return ("Google/Chrome", "Chrome Safe Storage")
        case .arc: return ("Arc/User Data", "Arc Safe Storage")
        case .safari: return nil
        }
    }

    /// The most recently used profile's database. One profile only: two accounts' cookies would overwrite each other.
    static func database(_ dir: URL) -> URL? {
        let subs = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let found = subs.filter { $0 == "Default" || $0.hasPrefix("Profile ") }
            .flatMap { s in ["Network/Cookies", "Cookies"].map { dir.appendingPathComponent(s).appendingPathComponent($0) } }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        func used(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        return found.max { used($0) < used($1) }
    }

    static func key(password: Data) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: kCCKeySizeAES128)
        let salt = Array("saltysalt".utf8)
        _ = password.withUnsafeBytes { p in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), p.bindMemory(to: Int8.self).baseAddress, password.count, salt, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003, &out, out.count)
        }
        return out
    }

    /// The source browser's key from the Keychain; macOS asks the person. Call off the main thread.
    static func key(service: String) -> [UInt8]? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecReturnData as String: true]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let password = item as? Data else { return nil }
        return key(password: password)
    }

    /// Chromium's format: AES-128-CBC, a fixed IV and PKCS#7 padding. It is theirs, so it cannot be changed here.
    /// The padding is added and checked here: a value whose padding is not exactly right is refused.
    static func crypt(_ op: Int, _ data: [UInt8], key: [UInt8]) -> [UInt8]? {
        let block = kCCBlockSizeAES128
        let iv = [UInt8](repeating: 0x20, count: block)
        var input = data
        if op == kCCEncrypt {
            let pad = block - data.count % block
            input += [UInt8](repeating: UInt8(pad), count: pad)
        }
        var out = [UInt8](repeating: 0, count: input.count), n = 0
        let status = CCCrypt(CCOperation(op), CCAlgorithm(kCCAlgorithmAES), CCOptions(0), key, key.count, iv,
                             input, input.count, &out, out.count, &n)
        guard status == kCCSuccess else { return nil }
        out.removeLast(out.count - n)
        if op == kCCDecrypt {
            guard let pad = out.last, pad > 0, Int(pad) <= min(block, out.count), out.suffix(Int(pad)).allSatisfy({ $0 == pad }) else { return nil }
            out.removeLast(Int(pad))
        }
        return out
    }

    /// "v10" + AES-128-CBC. Newer databases put SHA-256 of the host before the value. A wrong key or damaged bytes give nil.
    static func decrypt(_ blob: [UInt8], host: String, key: [UInt8]) -> String? {
        guard blob.count > 3, Array(blob[0..<3]) == Array("v10".utf8),
              var plain = crypt(kCCDecrypt, Array(blob[3...]), key: key) else { return nil }
        let h = Array(host.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = CC_SHA256(h, CC_LONG(h.count), &digest)
        if plain.starts(with: digest) { plain.removeFirst(digest.count) }
        return String(bytes: plain, encoding: .utf8)
    }

    /// Reads a private copy (the source browser may hold the database open), which is removed before returning.
    static func read(_ db: URL, key: [UInt8], now: Date = Date()) -> [HTTPCookie] {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString)")
        guard (try? fm.createDirectory(at: tmp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else { return [] }
        defer { try? fm.removeItem(at: tmp) }
        for suffix in ["", "-wal", "-journal"] {
            try? fm.copyItem(atPath: db.path + suffix, toPath: tmp.appendingPathComponent("Cookies" + suffix).path)
        }
        var handle: OpaquePointer?, row: OpaquePointer?
        defer { sqlite3_finalize(row); sqlite3_close(handle) }
        let sql = "SELECT host_key, name, value, encrypted_value, path, expires_utc, is_secure, is_httponly, samesite FROM cookies"
        // partitioned cookies belong to one embedding site only; WebKit would send them everywhere, so they are left out
        guard sqlite3_open(tmp.appendingPathComponent("Cookies").path, &handle) == SQLITE_OK,
              sqlite3_prepare_v2(handle, sql + " WHERE top_frame_site_key = ''", -1, &row, nil) == SQLITE_OK
                || sqlite3_prepare_v2(handle, sql, -1, &row, nil) == SQLITE_OK else { return [] }
        func text(_ i: Int32) -> String { sqlite3_column_text(row, i).map { String(cString: $0) } ?? "" }
        var out: [HTTPCookie] = []
        while sqlite3_step(row) == SQLITE_ROW {
            let host = text(0)
            var value = text(2)
            if value.isEmpty, let p = sqlite3_column_blob(row, 3) {
                let blob = Array(UnsafeBufferPointer(start: p.assumingMemoryBound(to: UInt8.self), count: Int(sqlite3_column_bytes(row, 3))))
                guard let v = decrypt(blob, host: host, key: key) else { continue }
                value = v
            }
            var props: [HTTPCookiePropertyKey: Any] = [.domain: host, .name: text(1), .value: value, .path: text(4)]
            let expires = sqlite3_column_int64(row, 5)   // microseconds since 1601; 0 for a session cookie
            if expires > 0 {
                let date = Date(timeIntervalSince1970: Double(expires) / 1_000_000 - 11_644_473_600)
                if date <= now { continue }
                props[.expires] = date
            } else {
                props[.expires] = now.addingTimeInterval(30 * 86400)   // WebKit drops session cookies at quit; keep the sign-in a month
            }
            if sqlite3_column_int(row, 6) != 0 { props[.secure] = "TRUE" }
            if sqlite3_column_int(row, 7) != 0 { props[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
            switch sqlite3_column_int(row, 8) {
            case 1: props[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax
            case 2: props[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict
            default: break
            }
            if let c = HTTPCookie(properties: props) { out.append(c) }
        }
        return out
    }

    /// One Keychain question for both. Off the main thread, because it waits for the person; calls back on the main thread.
    static func loadSecrets(_ b: BrowserImport, cookies wantCookies: Bool, passwords: Bool, _ done: @escaping ([HTTPCookie], [Login]) -> Void) {
        guard wantCookies || passwords, let s = source(b) else { return done([], []) }
        DispatchQueue.global(qos: .userInitiated).async {
            var cookies: [HTTPCookie] = [], logins: [Login] = []
            let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support").appendingPathComponent(s.dir)
            if let k = key(service: s.service) {
                if wantCookies, let db = database(dir) { cookies = read(db, key: k) }
                if passwords { logins = Passwords.readAll(dir, key: k) }
            }
            DispatchQueue.main.async { done(cookies, logins) }
        }
    }
}
