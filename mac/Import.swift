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

    static let maxBytes = 20_000_000, maxLinks = 500, maxDepth = 32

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

    /// Outside bytes in, web links out. Anything unreadable gives no links.
    func parse(_ data: Data) -> [ImportedFolder] {
        guard data.count <= BrowserImport.maxBytes else { return [] }
        var order: [String] = [], links: [String: [(title: String, url: String)]] = [:], seen = Set<String>()
        func add(_ folder: String, _ title: Any?, _ url: Any?) {
            guard seen.count < BrowserImport.maxLinks, let s = url as? String, let u = URL(string: s),
                  ["http", "https"].contains(u.scheme ?? ""), seen.insert(folder + "\n" + s).inserted else { return }
            if links[folder] == nil { order.append(folder); links[folder] = [] }
            let t = title as? String ?? ""
            links[folder]?.append((t.isEmpty ? (u.host ?? s) : t, s))
        }
        switch self {
        case .chrome, .dia:
            func walk(_ node: [String: Any], _ folder: String, _ depth: Int) {
                guard depth < BrowserImport.maxDepth else { return }
                if node["type"] as? String == "url" { return add(folder, node["name"], node["url"]) }
                let name = node["name"] as? String ?? folder
                for c in node["children"] as? [[String: Any]] ?? [] { walk(c, name, depth + 1) }
            }
            let roots = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["roots"] as? [String: Any] ?? [:]
            for k in ["bookmark_bar", "other", "synced"] { if let n = roots[k] as? [String: Any] { walk(n, "", 0) } }
        case .safari:
            func walk(_ node: [String: Any], _ folder: String, _ depth: Int) {
                guard depth < BrowserImport.maxDepth else { return }
                if node["WebBookmarkType"] as? String == "WebBookmarkTypeLeaf" {
                    return add(folder, (node["URIDictionary"] as? [String: Any])?["title"], node["URLString"])
                }
                var name = node["Title"] as? String ?? folder
                if name == "com.apple.ReadingList" { return }
                if name == "BookmarksBar" || name == "BookmarksMenu" { name = "" }
                for c in node["Children"] as? [[String: Any]] ?? [] { walk(c, name, depth + 1) }
            }
            if let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] { walk(root, "", 0) }
        case .arc:
            let top = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["sidebar"] as? [String: Any]
            for c in top?["containers"] as? [[String: Any]] ?? [] {
                let items = (c["items"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }   // ids and objects alternate
                var titles: [String: String] = [:]
                for i in items { if let id = i["id"] as? String, let t = i["title"] as? String { titles[id] = t } }
                for i in items {
                    guard let tab = (i["data"] as? [String: Any])?["tab"] as? [String: Any] else { continue }
                    add((i["parentID"] as? String).flatMap { titles[$0] } ?? "", (i["title"] as? String) ?? tab["savedTitle"] as? String, tab["savedURL"])
                }
            }
        }
        return order.map { ImportedFolder(name: $0, links: links[$0] ?? []) }
    }

    /// nil when no file could be read (missing, or macOS refused: Safari's folder needs permission).
    func load(_ urls: [URL]) -> [ImportedFolder]? {
        let datas = urls.compactMap { u -> Data? in
            guard let size = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= BrowserImport.maxBytes else { return nil }
            return try? Data(contentsOf: u)
        }
        return datas.isEmpty ? nil : datas.flatMap { parse($0) }
    }
}

extension App {
    @objc func importFromBrowser() {
        guard !isPrivate else { return }
        let a = NSAlert(); a.messageText = L("import.title"); a.informativeText = L("import.info")
        let pick = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
        pick.addItems(withTitles: BrowserImport.allCases.map { $0.name })
        let signIns = NSButton(checkboxWithTitle: L("import.sign_ins"), target: nil, action: nil); signIns.state = .off
        let passwords = NSButton(checkboxWithTitle: L("import.passwords"), target: nil, action: nil); passwords.state = .off
        let extensions = NSButton(checkboxWithTitle: L("import.extensions"), target: nil, action: nil); extensions.state = .off
        let box = NSStackView(views: [pick, signIns, passwords, extensions]); box.orientation = .vertical; box.alignment = .leading; box.spacing = 8
        box.frame = NSRect(x: 0, y: 0, width: 320, height: 110)
        a.accessoryView = box
        a.addButton(withTitle: L("import.continue")); a.addButton(withTitle: L("dlg.cancel"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let source = BrowserImport.allCases[max(0, pick.indexOfSelectedItem)]

        if passwords.state == .on && CookieImport.source(source) != nil {
            Passwords.load(source) { found in
                let saved = !found.isEmpty && Passwords.add(found)
                ToastCenter.show(ToastSpec(body: saved ? L("import.passwords_done", ["n": "\(found.count)", "name": source.name]) : L("import.passwords_none", ["name": source.name]), id: "passwords"))
            }
        }
        if extensions.state == .on { importExtensions(from: source) }
        let wantsSignIns = signIns.state == .on && CookieImport.source(source) != nil
        var found = source.load(source.files())
        if source == .dia { return askDia(bookmarks: found ?? [], signIns: wantsSignIns) }
        if found == nil {   // choosing the file by hand is also what grants access to it
            let p = NSOpenPanel(); p.message = L("import.choose_" + (source == .arc ? "arc" : source == .safari ? "safari" : "folder"), ["name": source.name]); p.showsHiddenFiles = true
            p.directoryURL = source.folder()
            p.canChooseDirectories = source == .chrome
            guard p.runModal() == .OK, let u = p.url else { return }
            found = source.load(source.picked(u))
        }
        finishImport(found, from: source, signIns: wantsSignIns)
    }

    private func finishImport(_ found: [ImportedFolder]?, from source: BrowserImport, signIns: Bool) {
        guard signIns else { return addLinks(found, from: source) }
        CookieImport.load(source) { [weak self] cookies in
            guard let self = self else { return }
            guard !cookies.isEmpty else {
                let e = NSAlert(); e.messageText = L("import.no_sign_ins", ["name": source.name]); e.informativeText = L("import.no_sign_ins_info"); e.runModal()
                return self.addLinks(found, from: source)
            }
            // sign-ins always get their own profile, so no existing login is overwritten
            let p = Profile(id: UUID(), name: source.name, emoji: App.profileEmoji[0], colour: "brown")
            ProfileStore.shared.add(p); self.switchProfile(p)
            let store = self.config.websiteDataStore.httpCookieStore, group = DispatchGroup()
            for c in cookies { group.enter(); store.setCookie(c) { group.leave() } }
            group.notify(queue: .main) {
                self.addImported(found ?? [], from: source)
                ToastCenter.show(ToastSpec(body: L("import.sign_ins_done", ["n": "\(cookies.count)", "name": source.name]), id: "import"))
            }
        }
    }

    private func addLinks(_ found: [ImportedFolder]?, from source: BrowserImport) {
        guard let folders = found, !folders.isEmpty else {
            ToastCenter.show(ToastSpec(body: L("import.nothing", ["name": source.name]), id: "import")); return
        }

        let n = folders.reduce(0) { $0 + $1.links.count }
        let b = NSAlert(); b.messageText = L("import.where_title"); b.informativeText = L("import.where_body", ["n": "\(n)", "name": source.name])
        b.addButton(withTitle: L("import.new_profile")); b.addButton(withTitle: L("import.this_profile")); b.addButton(withTitle: L("dlg.cancel"))
        switch b.runModal() {
        case .alertFirstButtonReturn:
            let p = Profile(id: UUID(), name: source.name, emoji: App.profileEmoji[0], colour: "brown")
            ProfileStore.shared.add(p); switchProfile(p)
        case .alertSecondButtonReturn: break
        default: return
        }
        addImported(folders, from: source)
        ToastCenter.show(ToastSpec(body: L("import.done", ["n": "\(n)", "name": source.name]), id: "import"))
    }

    /// The window stays usable while Dia answers. macOS asks for permission the first time.
    private func askDia(bookmarks: [ImportedFolder], signIns: Bool) {
        ToastCenter.show(ToastSpec(body: L("import.dia_reading"), id: "import"))
        BrowserImport.run(BrowserImport.diaScript, timeout: 60) { [weak self] answer, why in
            guard let self = self else { return }
            if let a = answer, a != "not-running" {
                let tabs = BrowserImport.parseTabs(Data(a.utf8), pinned: L("import.dia_pinned"), open: L("import.dia_open"))
                return self.finishImport(tabs + bookmarks, from: .dia, signIns: signIns)
            }
            if !bookmarks.isEmpty { return self.finishImport(bookmarks, from: .dia, signIns: signIns) }
            if signIns { return self.finishImport([], from: .dia, signIns: true) }
            let e = NSAlert(); e.messageText = L("import.nothing", ["name": "Dia"])
            e.informativeText = answer != nil ? L("import.dia_not_running") : why == "timeout" ? L("import.dia_timeout") : L("import.dia_failed", ["error": why])
            e.runModal()
        }
    }

    @objc func forgetPasswords() {
        let a = NSAlert(); a.messageText = L("passwords.forget_title")
        a.addButton(withTitle: L("dlg.delete")); a.addButton(withTitle: L("dlg.cancel"))
        if a.runModal() == .alertFirstButtonReturn { Passwords.forget() }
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
