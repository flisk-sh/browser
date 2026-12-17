import Cocoa

// Interface language. Catalogs are flat JSON files (mac/i18n/<code>.json) copied into Contents/Resources/i18n.
// en.json is always loaded as the safety net; a missing key in the chosen language falls back to English per key.
// Everything is local. No catalog, greeting or choice ever leaves this Mac.

func L(_ key: String, _ args: [String: Any] = [:]) -> String { Localizer.shared.string(key, args) }

struct LangInfo {
    var code: String, name: String, native: String
    var rtl: Bool, tier: String          // tier: reviewed | machine
    var caps: Bool                        // uppercase + letter-spacing only make sense in Latin/Cyrillic/Greek
}

struct Greeting {
    var code: String, name: String, native: String, greeting: String, rtl: Bool
    var latin: String?
}

final class Localizer {
    static let shared = Localizer()
    static let didChange = Notification.Name("ui.lang.changed")
    static let defaultsKey = "ui.lang"

    private(set) var code = "en"            // catalog actually in use
    private(set) var requested = "system"   // what the person picked ("system" or a tag)
    private(set) var isRTL = false
    private var en: [String: String] = [:]
    private var cur: [String: String] = [:]
    private(set) var catalogs: [LangInfo] = []
    private(set) var greetings: [Greeting] = []
    private var fallbacks: [String: String] = [:]
    private var missingLogged = Set<String>()

    var dir: URL? {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("i18n"), FileManager.default.fileExists(atPath: r.path) { return r }
        return nil
    }
    var info: LangInfo? { catalogs.first { $0.code == code } }
    var hasCatalog: (String) -> Bool { { c in self.catalogs.contains { $0.code.lowercased() == c.lowercased() } } }

    private func read(_ name: String) -> [String: Any]? {
        guard let d = dir, let data = try? Data(contentsOf: d.appendingPathComponent(name)),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return o
    }
    private func strings(_ o: [String: Any]) -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in o where k != "_meta" { if let s = v as? String { out[k] = s } }
        return out
    }

    /// At launch, before any UI is built.
    func load() {
        en = read("en.json").map(strings) ?? [:]
        if let d = dir, let files = try? FileManager.default.contentsOfDirectory(atPath: d.path) {
            for f in files.sorted() where f.hasSuffix(".json") && !f.hasPrefix("greetings") && f != "fallbacks.json" {
                guard let o = read(f), let m = o["_meta"] as? [String: Any], let c = m["code"] as? String else { continue }
                catalogs.append(LangInfo(code: c, name: m["name"] as? String ?? c, native: m["native"] as? String ?? c,
                                         rtl: m["rtl"] as? Bool ?? false, tier: m["tier"] as? String ?? "machine", caps: m["caps"] as? Bool ?? true))
            }
        }
        loadGreetings()
        loadCache()
        if let f = read("fallbacks.json") { fallbacks = f.compactMapValues { $0 as? String } }
        let env = ProcessInfo.processInfo.environment["BROWSER_LANG"]
        let stored = UserDefaults.standard.string(forKey: Localizer.defaultsKey)
        apply(requested: env ?? stored ?? "system", persist: false)
    }

    /// Every greetings*.json in the bundle (greetings.json first, then greetings-1 ... greetings-N), merged. One entry per language code, the first one wins.
    private func loadGreetings() {
        guard let d = dir, let files = try? FileManager.default.contentsOfDirectory(atPath: d.path) else { return }
        let names = files.filter { $0.hasPrefix("greetings") && $0.hasSuffix(".json") }.sorted { a, b in
            if a == "greetings.json" { return true }; if b == "greetings.json" { return false }; return a.localizedStandardCompare(b) == .orderedAscending }
        var seen = Set<String>(); greetings = []
        for f in names {
            guard let data = try? Data(contentsOf: d.appendingPathComponent(f)), let o = try? JSONSerialization.jsonObject(with: data) else { continue }
            let list = (o as? [[String: Any]]) ?? ((o as? [String: Any])?["entries"] as? [[String: Any]]) ?? []
            for e in list {
                guard let c = e["code"] as? String, let gr = e["greeting"] as? String, seen.insert(c.lowercased()).inserted else { continue }
                greetings.append(Greeting(code: c, name: e["name"] as? String ?? c, native: e["native"] as? String ?? c, greeting: gr, rtl: e["rtl"] as? Bool ?? false, latin: e["latin"] as? String))
            }
        }
    }

    // MARK: on-device translations (written by the person's own Mac, after they said yes)

    static var cacheDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("browser/i18n-cache")
    }
    private var cached = Set<String>()
    /// A cached catalog never overrides a shipped one: it is only registered for codes without a bundled file.
    func loadCache() {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: Localizer.cacheDir.path) else { return }
        for f in files.sorted() where f.hasSuffix(".json") {
            guard let data = try? Data(contentsOf: Localizer.cacheDir.appendingPathComponent(f)),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let m = o["_meta"] as? [String: Any], let c = m["code"] as? String,
                  !catalogs.contains(where: { $0.code.lowercased() == c.lowercased() }) else { continue }
            cached.insert(c)
            catalogs.append(LangInfo(code: c, name: m["name"] as? String ?? c, native: m["native"] as? String ?? c, rtl: m["rtl"] as? Bool ?? false, tier: "on-device", caps: m["caps"] as? Bool ?? true))
        }
    }
    private func readCatalog(_ code: String) -> [String: String]? {
        if cached.contains(code) {
            guard let data = try? Data(contentsOf: Localizer.cacheDir.appendingPathComponent(code + ".json")),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return strings(o)
        }
        return read(code + ".json").map(strings)
    }
    var englishStrings: [String: String] { en }
    /// Store a finished on-device translation and make it a catalog.
    func installCache(code c: String, name: String, native: String, rtl: Bool, strings s: [String: String]) -> Bool {
        var o: [String: Any] = s
        o["_meta"] = ["code": c, "name": name, "native": native, "rtl": rtl, "tier": "on-device", "source": "apple-translation-on-device",
                      "date": ISO8601DateFormatter().string(from: Date()), "os": ProcessInfo.processInfo.operatingSystemVersionString]
        do {
            try FileManager.default.createDirectory(at: Localizer.cacheDir, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]).write(to: Localizer.cacheDir.appendingPathComponent(c + ".json"))
        } catch { return false }
        catalogs.removeAll { $0.code.lowercased() == c.lowercased() }
        cached.insert(c); loadCache()
        return true
    }

    /// Nearest shipped catalog for a BCP-47 tag: exact, script-aware, curated fallback, bare language.
    func resolve(_ tag: String) -> String? {
        let t = tag.replacingOccurrences(of: "_", with: "-")
        let have = Dictionary(uniqueKeysWithValues: catalogs.map { ($0.code.lowercased(), $0.code) })
        var cands = [t]
        if let f = fallbacks[t] { cands.append(f) }
        let parts = t.split(separator: "-").map(String.init)
        if parts.count >= 2 {
            if parts[1].count == 4 { cands.append(parts[0] + "-" + parts[1]) }
            if parts[0] == "zh" { cands.append(parts.contains("TW") || parts.contains("HK") || parts.contains("MO") || parts.contains("Hant") ? "zh-Hant" : "zh-Hans") }
            cands.append(parts[0] + "-" + parts[1])
        }
        if let f = fallbacks[parts[0]] { cands.append(f) }
        cands.append(parts[0])
        for c in cands { if let h = have[c.lowercased()] { return h } }
        return nil
    }

    private func apply(requested r: String, persist: Bool) {
        requested = r
        var chosen: String?
        if r == "system" {
            for p in Locale.preferredLanguages { if let c = resolve(p) { chosen = c; break } }
        } else { chosen = resolve(r) }
        code = chosen ?? "en"
        cur = code == "en" ? [:] : (readCatalog(code) ?? [:])
        isRTL = info?.rtl ?? ["ar", "he", "fa", "ur", "yi", "ps", "sd", "ug", "ckb", "dv"].contains(String(r.prefix(while: { $0 != "-" })))
        if persist { UserDefaults.standard.set(r, forKey: Localizer.defaultsKey) }
    }

    /// Person picked a language (a tag from the picker, or "system"). Applies live and tells every owner to re-set its strings.
    func choose(_ r: String) {
        apply(requested: r, persist: ProcessInfo.processInfo.environment["BROWSER_LANG"] == nil)
        NotificationCenter.default.post(name: Localizer.didChange, object: nil)
    }

    func string(_ key: String, _ args: [String: Any] = [:]) -> String {
        var s = cur[key] ?? en[key]
        if s == nil {
            s = key
            if missingLogged.insert(key).inserted { NSLog("i18n: missing key %@", key) }
        }
        guard !args.isEmpty, s!.contains("{") else { return s! }
        return Localizer.fill(s!, args, isolate: isRTL)
    }

    /// One left-to-right scan for {name}. No format strings, so a stray %@ in a translation can never crash the app.
    static func fill(_ s: String, _ args: [String: Any], isolate: Bool) -> String {
        var out = "", name = "", inName = false
        for ch in s {
            if inName {
                if ch == "}" {
                    if let v = args[name] { let t = "\(v)"; out += isolate ? "\u{2068}\(t)\u{2069}" : t } else { out += "{\(name)}" }
                    inName = false; name = ""
                } else { name.append(ch) }
            } else if ch == "{" { inName = true } else { out.append(ch) }
        }
        if inName { out += "{" + name }
        return out
    }

    // MARK: helpers for views

    /// The English string for a key (nil if there is none), used to keep English search words and as a second line under a translation notice.
    func english(_ key: String) -> String? { en[key] }

    var writingDirection: NSWritingDirection { isRTL ? .rightToLeft : .leftToRight }
    var layoutDirection: NSUserInterfaceLayoutDirection { isRTL ? .rightToLeft : .leftToRight }
    /// Languages written in Latin, Cyrillic or Greek take uppercase captions and letter-spacing. Others show the string as-is.
    var allowsCaps: Bool { info?.caps ?? true }
    func caps(_ s: String) -> String { allowsCaps ? s.uppercased(with: Locale(identifier: code)) : s }

    /// Label shown for a language in the picker: native name, English name under it.
    func tierFor(_ c: String) -> String? { catalogs.first { $0.code.lowercased() == c.lowercased() }?.tier }
    func hasUI(_ greetingCode: String) -> Bool { resolve(greetingCode).map { $0.lowercased() == greetingCode.lowercased() || $0.lowercased() == String(greetingCode.prefix(while: { $0 != "-" })).lowercased() } ?? false }
}

extension NSView {
    /// Whole-window direction. Setting it on the root flips every leading/trailing constraint below it without a relaunch.
    func applyLayoutDirection() { userInterfaceLayoutDirection = Localizer.shared.layoutDirection }
}

/// Removes its notification observer when the view that owns it goes away, so rebuilt rows do not leave observers behind.
private final class TipObservers {
    var tokens: [NSObjectProtocol] = []
    deinit { tokens.forEach { NotificationCenter.default.removeObserver($0) } }
}
private var tipObserversKey: UInt8 = 0
private func tipObservers(_ v: AnyObject) -> TipObservers {
    if let b = objc_getAssociatedObject(v, &tipObserversKey) as? TipObservers { return b }
    let b = TipObservers(); objc_setAssociatedObject(v, &tipObserversKey, b, .OBJC_ASSOCIATION_RETAIN_NONATOMIC); return b
}

/// Sets tooltip and VoiceOver label from one localized string, now and after every language switch.
final class LocalizedTip {
    static func bind(_ v: NSView, _ key: String, args: [String: Any] = [:]) {
        bind(v, key: { key }, args: args)
    }

    static func bind(_ v: NSView, key: @escaping () -> String, args: [String: Any] = [:]) {
        func set(_ view: NSView) {
            let label = L(key(), args)
            view.toolTip = label
            view.setAccessibilityLabel(label)
        }
        set(v)
        tipObservers(v).tokens.append(NotificationCenter.default.addObserver(forName: Localizer.didChange, object: nil, queue: .main) { [weak v] _ in
            if let v { set(v) }
        })
    }
}

extension LocalizedTip {
    /// Keeps a text label in step with the language.
    static func text(_ l: NSTextField, _ key: String, args: [String: Any] = [:]) {
        l.stringValue = L(key, args)
        tipObservers(l).tokens.append(NotificationCenter.default.addObserver(forName: Localizer.didChange, object: nil, queue: .main) { [weak l] _ in l?.stringValue = L(key, args) })
    }
}
