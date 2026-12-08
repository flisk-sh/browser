import Cocoa

// Import from Another Browser: bookmarks from Chrome, Dia and Safari, and the sidebar tabs from Arc, become sidebar folders.
// Local files only, read when asked. No passwords, cookies, history or extensions. Imported tabs load on first click.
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
        case .chrome, .dia:   // Dia is Chromium: the same profile folders and Bookmarks file
            let root = lib.appendingPathComponent(self == .dia ? "Application Support/Dia/User Data" : "Application Support/Google/Chrome")
            let dirs = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
            return dirs.filter { $0 == "Default" || $0.hasPrefix("Profile ") }.sorted()
                .map { root.appendingPathComponent($0).appendingPathComponent("Bookmarks") }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
        }
    }

    /// Outside bytes in, web links out. Anything unreadable gives no links.
    func parse(_ data: Data) -> [ImportedFolder] {
        guard data.count <= BrowserImport.maxBytes else { return [] }
        var order: [String] = [], links: [String: [(title: String, url: String)]] = [:], seen = Set<String>()
        func add(_ folder: String, _ title: Any?, _ url: Any?) {
            guard seen.count < BrowserImport.maxLinks, let s = url as? String, let u = URL(string: s),
                  ["http", "https"].contains(u.scheme?.lowercased() ?? ""), seen.insert(folder + "\n" + s).inserted else { return }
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
        a.accessoryView = pick
        a.addButton(withTitle: L("import.continue")); a.addButton(withTitle: L("dlg.cancel"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let source = BrowserImport.allCases[max(0, pick.indexOfSelectedItem)]

        var found = source.load(source.files())
        if found == nil {   // choosing the file by hand is also what grants access to it
            let p = NSOpenPanel(); p.message = L("import.choose_file", ["name": source.name]); p.showsHiddenFiles = true
            p.directoryURL = source.files().first?.deletingLastPathComponent()
            guard p.runModal() == .OK, let u = p.url else { return }
            found = source.load([u])
        }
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
