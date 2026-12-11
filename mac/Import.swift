import Cocoa

// Import from Another Browser: bookmarks from Chrome, Dia and Safari, and the sidebar tabs from Arc, become sidebar folders.
// Dia keeps its tabs in an encrypted database, so they are asked from the running Dia with Apple events.
// Read only when asked. No history. Extensions only if ticked (Extensions.swift). Sign-ins and passwords only if ticked (ImportCookies.swift, Autofill.swift). Imported tabs load on first click.
// BrowserImport is pure apart from `files`; the App extension below asks the questions and adds the tabs.

struct ImportedFolder: Equatable {
    var name: String                                  // empty: links that sat in no named folder
    var links: [(title: String, url: String)]
    static func == (a: Self, b: Self) -> Bool { a.name == b.name && a.links.map { [$0.title, $0.url] } == b.links.map { [$0.title, $0.url] } }
}

enum BrowserImport: String, CaseIterable {
    case arc, safari, chrome, dia

    static let maxBytes = 20_000_000, maxLinks = 5000, maxDepth = 32

    var name: String { rawValue.capitalized }

    /// Where this browser keeps what we read. Chrome has one file per profile.
    func files(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let lib = home.appendingPathComponent("Library")
        switch self {
        case .arc: return [lib.appendingPathComponent("Application Support/Arc/StorableSidebar.json")]
        case .safari: return [lib.appendingPathComponent("Safari/Bookmarks.plist")]
        case .chrome: return picked(folder(home: home))
        case .dia:   // Dia is Chromium; look in "User Data" and directly in its own folder
            return picked(folder(home: home)) + picked(folder(home: home).deletingLastPathComponent())
        }
    }

    /// What an item holds: a file is itself; a Chromium folder gives its bookmark files, its own or one profile folder down.
    /// A signed-in account keeps its bookmarks in AccountBookmarks.
    func picked(_ u: URL) -> [URL] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir) else { return [] }
        guard isDir.boolValue else { return [u] }
        let subs = ((try? FileManager.default.contentsOfDirectory(atPath: u.path)) ?? []).sorted().map { u.appendingPathComponent($0) }
        return ([u] + subs).flatMap { d in ["Bookmarks", "AccountBookmarks"].map { d.appendingPathComponent($0) } }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Asks the running Dia for its tabs. One request per property per window (not per tab), which is what keeps it fast.
    static let diaScript = """
    (() => {
      const app = Application('Dia'); if (!app.running()) return 'not-running';
      const get = (...fs) => { for (const f of fs) { try { const v = f(); if (v) return v } catch (e) {} } return [] };
      const out = [];
      for (let i = 0, n = app.windows.length; i < n; i++) {
        const tabs = app.windows[i].tabs;
        const urls = get(() => tabs.url(), () => tabs.URL()), titles = get(() => tabs.title(), () => tabs.name()),
              pins = get(() => tabs.isPinned(), () => tabs.pinned());
        urls.forEach((u, k) => out.push({ t: titles[k], u: u, p: pins[k] === true }));
      }
      return JSON.stringify(out);
    })()
    """

    /// Runs a script in its own process, so a Dia that never answers cannot freeze the window. Calls back on the main thread
    /// with the output, or with nil and the reason.
    static func run(_ script: String, timeout: TimeInterval, _ done: @escaping (String?, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process(), out = Pipe(), err = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-l", "JavaScript", "-e", script]
            p.standardOutput = out; p.standardError = err
            do { try p.run() } catch { return DispatchQueue.main.async { done(nil, error.localizedDescription) } }
            let kill = DispatchWorkItem { p.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
            let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit(); kill.cancel()
            let ok = p.terminationStatus == 0 && p.terminationReason == .exit
            let why = p.terminationReason == .uncaughtSignal ? "timeout" : String(decoding: e, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async { done(ok ? String(decoding: o, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) : nil, why) }
        }
    }

    /// Pure: the script's answer to folders. Pinned first; web links only.
    static func parseTabs(_ data: Data, pinned: String, open: String) -> [ImportedFolder] {
        guard data.count <= maxBytes, let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        return [(pinned, true), (open, false)].compactMap { name, isPinned in
            var links: [(title: String, url: String)] = []
            for r in rows where (r["p"] as? Bool ?? false) == isPinned {
                guard seen.count < maxLinks, let s = r["u"] as? String, let u = URL(string: s),
                      ["http", "https"].contains(u.scheme ?? ""), seen.insert(s).inserted else { continue }
                let t = r["t"] as? String ?? ""
                links.append((t.isEmpty ? (u.host ?? s) : t, s))
            }
            return links.isEmpty ? nil : ImportedFolder(name: name, links: links)
        }
    }

    /// The folder the picker opens in, also when no bookmarks file was found there.
    func folder(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let support = home.appendingPathComponent("Library/Application Support")
        switch self {
        case .arc: return support.appendingPathComponent("Arc")
        case .safari: return home.appendingPathComponent("Library/Safari")
        case .chrome: return support.appendingPathComponent("Google/Chrome")
        case .dia: return support.appendingPathComponent("Dia/User Data")
        }
    }

    /// Outside bytes in, web links out. Anything unreadable gives no links. Folders are told apart by their whole path;
    /// the short name is used unless two folders share it.
    func parse(_ data: Data) -> [ImportedFolder] {
        guard data.count <= BrowserImport.maxBytes else { return [] }
        var order: [[String]] = [], links: [[String]: [(title: String, url: String)]] = [:], seen = Set<[String]>()
        func add(_ path: [String], _ title: Any?, _ url: Any?) {
            guard seen.count < BrowserImport.maxLinks, let s = url as? String, let u = URL(string: s),
                  ["http", "https"].contains(u.scheme ?? ""), seen.insert(path + [s]).inserted else { return }
            if links[path] == nil { order.append(path); links[path] = [] }
            let t = title as? String ?? ""
            links[path]?.append((t.isEmpty ? (u.host ?? s) : t, s))
        }
        switch self {
        case .chrome, .dia:
            func walk(_ node: [String: Any], _ path: [String], _ depth: Int) {
                guard depth < BrowserImport.maxDepth else { return }
                if node["type"] as? String == "url" { return add(path, node["name"], node["url"]) }
                let next = (node["name"] as? String).map { path + [$0] } ?? path
                for c in node["children"] as? [[String: Any]] ?? [] { walk(c, next, depth + 1) }
            }
            let roots = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["roots"] as? [String: Any] ?? [:]
            for k in ["bookmark_bar", "other", "synced"] { if let n = roots[k] as? [String: Any] { walk(n, [], 0) } }
        case .safari:
            func walk(_ node: [String: Any], _ path: [String], _ depth: Int) {
                guard depth < BrowserImport.maxDepth else { return }
                if node["WebBookmarkType"] as? String == "WebBookmarkTypeLeaf" {
                    return add(path, (node["URIDictionary"] as? [String: Any])?["title"], node["URLString"])
                }
                let name = node["Title"] as? String ?? ""
                if name == "com.apple.ReadingList" { return }
                let next = ["", "BookmarksBar", "BookmarksMenu"].contains(name) ? path : path + [name]
                for c in node["Children"] as? [[String: Any]] ?? [] { walk(c, next, depth + 1) }
            }
            if let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] { walk(root, [], 0) }
        case .arc:
            // Saved things only: favourites and each space's pinned tree, in sidebar order. Temporary tabs are left behind.
            let top = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["sidebar"] as? [String: Any]
            for c in top?["containers"] as? [[String: Any]] ?? [] {
                let objects = { (k: String) in (c[k] as? [Any] ?? []).compactMap { $0 as? [String: Any] } }   // ids and objects alternate
                var items: [String: [String: Any]] = [:], visited = Set<String>()
                for i in objects("items") { if let id = i["id"] as? String { items[id] = i } }
                func walk(_ id: String, _ path: [String], _ depth: Int) {
                    guard depth < BrowserImport.maxDepth, visited.insert(id).inserted, let i = items[id] else { return }
                    if let tab = (i["data"] as? [String: Any])?["tab"] as? [String: Any] {
                        return add(path, (i["title"] as? String) ?? tab["savedTitle"] as? String, tab["savedURL"])
                    }
                    let next = (i["title"] as? String).map { path + [$0] } ?? path
                    for child in i["childrenIds"] as? [String] ?? [] { walk(child, next, depth + 1) }
                }
                for id in c["topAppsContainerIDs"] as? [Any] ?? [] { if let id = id as? String { walk(id, ["Favorites"], 0) } }
                for space in objects("spaces") {
                    let ids = space["containerIDs"] as? [Any] ?? []
                    for (n, marker) in ids.enumerated() where marker as? String == "pinned" && n + 1 < ids.count {
                        if let id = ids[n + 1] as? String { walk(id, [space["title"] as? String ?? "Arc"], 0) }
                    }
                }
            }
        }
        let names = order.map { $0.last ?? "" }
        return order.enumerated().map { n, path in
            let shared = names.filter { $0 == names[n] }.count > 1
            return ImportedFolder(name: shared ? path.joined(separator: " / ") : names[n], links: links[path] ?? [])
        }
    }

    /// Several files (profiles, account bookmarks) share folders of the same name, each link once.
    static func merge(_ all: [ImportedFolder]) -> [ImportedFolder] {
        var out: [ImportedFolder] = []
        for f in all {
            guard let i = out.firstIndex(where: { $0.name == f.name }) else { out.append(f); continue }
            let have = Set(out[i].links.map { $0.url })
            out[i].links += f.links.filter { !have.contains($0.url) }
        }
        return out
    }

    /// nil when no file could be read (missing, or macOS refused: Safari's folder needs permission).
    func load(_ urls: [URL]) -> [ImportedFolder]? {
        let datas = urls.compactMap { u -> Data? in
            guard let size = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= BrowserImport.maxBytes else { return nil }
            return try? Data(contentsOf: u)
        }
        return datas.isEmpty ? nil : BrowserImport.merge(datas.flatMap { parse($0) })
    }
}

/// Updates the optional checkboxes and explains which imports the source supports.
private final class SourcePicker: NSObject {
    let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
    var boxes: [NSButton] = []
    let extensions = NSButton(checkboxWithTitle: L("import.extensions"), target: nil, action: nil)   // Chromium browsers only
    var source: BrowserImport { BrowserImport.allCases[max(0, popup.indexOfSelectedItem)] }
    @objc func changed() {
        let canImportSignIns = CookieImport.source(source) != nil
        for box in boxes {
            setOption(box, enabled: canImportSignIns, reason: L("import.sign_ins_passwords_unavailable"))
        }
        setOption(extensions, enabled: source == .chrome || source == .dia, reason: L("import.extensions_unavailable"))
    }

    private func setOption(_ box: NSButton, enabled: Bool, reason: String) {
        box.isEnabled = enabled
        if !enabled { box.state = .off }
        box.toolTip = enabled ? nil : reason
        box.setAccessibilityHelp(enabled ? nil : reason)
    }
}

/// What the person asked for, fixed when they asked.
private struct ImportRequest { var source: BrowserImport; var signIns: Bool; var passwords: Bool; var extensions: Bool; var profile: UUID }

extension App {
    private static var importing = false   // one at a time: Dia and the Keychain answer late

    @objc func importFromBrowser() {
        guard !isPrivate, !App.importing else { return }
        let a = NSAlert(); a.messageText = L("import.title"); a.informativeText = L("import.info")
        let picker = SourcePicker()
        picker.popup.addItems(withTitles: BrowserImport.allCases.map { $0.name })
        picker.popup.setAccessibilityLabel(L("import.source"))
        picker.popup.target = picker; picker.popup.action = #selector(SourcePicker.changed)
        picker.boxes = [NSButton(checkboxWithTitle: L("import.sign_ins"), target: nil, action: nil),
                        NSButton(checkboxWithTitle: L("import.passwords"), target: nil, action: nil)]
        for box in picker.boxes + [picker.extensions] { box.setAccessibilityLabel(box.title) }
        picker.changed()
        let box = NSStackView(views: [picker.popup] + picker.boxes + [picker.extensions]); box.orientation = .vertical; box.alignment = .leading; box.spacing = 8
        box.frame = NSRect(x: 0, y: 0, width: 320, height: 110)
        a.accessoryView = box
        a.addButton(withTitle: L("import.continue")); a.addButton(withTitle: L("dlg.cancel"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let r = ImportRequest(source: picker.source, signIns: picker.boxes[0].state == .on, passwords: picker.boxes[1].state == .on, extensions: picker.extensions.state == .on,
                              profile: ProfileStore.shared.currentID)
        var found = r.source.load(r.source.files())
        if r.source == .dia { return askDia(r, bookmarks: found ?? []) }
        if found == nil {   // choosing the file by hand is also what grants access to it
            let p = NSOpenPanel(); p.message = L("import.choose_" + (r.source == .arc ? "arc" : r.source == .safari ? "safari" : "folder"), ["name": r.source.name]); p.showsHiddenFiles = true
            p.directoryURL = r.source.folder()
            p.canChooseDirectories = r.source == .chrome
            guard p.runModal() == .OK, let u = p.url else { return }
            found = r.source.load(r.source.picked(u))
        }
        chooseDestination(r, found ?? [])
    }

    /// Asks first, reads secrets after: Cancel here means nothing at all is imported.
    private func chooseDestination(_ r: ImportRequest, _ found: [ImportedFolder]) {
        guard !found.isEmpty || r.signIns || r.passwords || r.extensions else {
            ToastCenter.show(ToastSpec(body: L("import.nothing", ["name": r.source.name]), id: "import")); return
        }
        var newProfile = r.signIns   // sign-ins always get their own profile, so no existing login is overwritten
        if !r.signIns && !found.isEmpty {
            let n = found.reduce(0) { $0 + $1.links.count }
            let b = NSAlert(); b.messageText = L("import.where_title"); b.informativeText = L("import.where_body", ["n": "\(n)", "name": r.source.name])
            b.addButton(withTitle: L("import.new_profile")); b.addButton(withTitle: L("import.this_profile")); b.addButton(withTitle: L("dlg.cancel"))
            b.buttons[0].keyEquivalent = ""   // this can appear late; a stray Return must not accept it
            switch b.runModal() {
            case .alertFirstButtonReturn: newProfile = true
            case .alertSecondButtonReturn: break
            default: return
            }
        }
        App.importing = true
        CookieImport.loadSecrets(r.source, cookies: r.signIns, passwords: r.passwords) { [weak self] cookies, logins in
            guard let self = self else { App.importing = false; return }
            self.apply(r, found, cookies: cookies, logins: logins, newProfile: newProfile && (!r.signIns || !cookies.isEmpty))
        }
    }

    private func apply(_ r: ImportRequest, _ found: [ImportedFolder], cookies: [HTTPCookie], logins: [Login], newProfile: Bool) {
        var notes: [String] = []
        if r.passwords {
            if logins.isEmpty { notes.append(L("import.passwords_none", ["name": r.source.name])) }
            else if Passwords.add(logins) { notes.append(L("import.passwords_done", ["n": "\(logins.count)", "name": r.source.name])) }
            else { notes.append(L("passwords.keychain_refused")) }
        }
        if newProfile {
            let p = Profile(id: UUID(), name: r.source.name, emoji: App.profileEmoji[0], colour: "brown")
            ProfileStore.shared.add(p); switchProfile(p)
        } else if let p = ProfileStore.shared.profiles.first(where: { $0.id == r.profile }) {
            switchProfile(p)   // no-op unless the person moved elsewhere while we waited
        }
        let store = config.websiteDataStore.httpCookieStore, group = DispatchGroup()
        for c in cookies { group.enter(); store.setCookie(c) { group.leave() } }
        group.notify(queue: .main) {
            App.importing = false
            if !found.isEmpty {
                self.addImported(found, from: r.source)
                let n = found.reduce(0) { $0 + $1.links.count }
                notes.append(L("import.done", ["n": "\(n)", "name": r.source.name]))
                if n >= BrowserImport.maxLinks { notes.append(L("import.limit", ["n": "\(BrowserImport.maxLinks)"])) }
            }
            if r.signIns {
                notes.append(cookies.isEmpty ? L("import.no_sign_ins", ["name": r.source.name]) : L("import.sign_ins_done", ["n": "\(cookies.count)", "name": r.source.name]))
            }
            let finish = {
                let a = NSAlert(); a.messageText = L("import.finished"); a.informativeText = notes.joined(separator: "\n")
                a.beginSheetModal(for: self.window) { _ in }
            }
            guard r.extensions else { return finish() }
            self.importExtensions(from: r.source) { note in notes.append(note); finish() }
        }
    }

    /// The window stays usable while Dia answers. macOS asks for permission the first time.
    private func askDia(_ r: ImportRequest, bookmarks: [ImportedFolder]) {
        App.importing = true
        ToastCenter.show(ToastSpec(body: L("import.dia_reading"), id: "import"))
        BrowserImport.run(BrowserImport.diaScript, timeout: 60) { [weak self] answer, why in
            App.importing = false
            guard let self = self else { return }
            var found = bookmarks
            if let a = answer, a != "not-running" {
                found = BrowserImport.parseTabs(Data(a.utf8), pinned: L("import.dia_pinned"), open: L("import.dia_open")) + bookmarks
            } else if bookmarks.isEmpty {
                let e = NSAlert(); e.messageText = L("import.nothing", ["name": "Dia"])
                e.informativeText = answer != nil ? L("import.dia_not_running") : why == "timeout" ? L("import.dia_timeout") : L("import.dia_failed", ["error": why])
                e.runModal()
                if !r.signIns && !r.passwords { return }
            }
            self.chooseDestination(r, found)
        }
    }

    @objc func forgetPasswords() {
        let a = NSAlert(); a.messageText = L("passwords.forget_title")
        a.addButton(withTitle: L("dlg.delete")); a.addButton(withTitle: L("dlg.cancel"))
        guard a.runModal() == .alertFirstButtonReturn, !Passwords.forget() else { return }
        ToastCenter.show(ToastSpec(body: L("passwords.keychain_refused"), id: "passwords"))
    }

    /// Adds only: nothing already open is changed or removed. Tabs stay unloaded until shown.
    func addImported(_ imported: [ImportedFolder], from source: BrowserImport) {
        for group in imported {
            let f = Folder(name: group.name.isEmpty ? source.name : group.name, space: curSpace.id)
            folders.append(f)
            for link in group.links {
                guard let u = URL(string: link.url) else { continue }
                let t = makeTab(space: curSpace.id)
                t.title = link.title; t.shown = link.url; t.pending = u; t.folder = f.id
                loadCachedFavicon(t)
                tabs.append(t)
            }
        }
        reloadSidebar(); save()
    }
}
