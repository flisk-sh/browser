import Cocoa

extension SelfTest {
    static func seedImport() {
        register("import-reads-each-browser-file") { _, done in
            let chrome = #"{"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[{"type":"url","name":"A","url":"https://a.test/"},{"type":"url","name":"bad","url":"javascript:alert(1)"}]}}}"#
            let arc = #"{"sidebar":{"containers":[{"items":["f",{"id":"f","title":"Work"},"t",{"id":"t","parentID":"f","data":{"tab":{"savedTitle":"B","savedURL":"https://b.test/"}}}]}]}}"#
            let safari: [String: Any] = ["Children": [["Title": "BookmarksBar", "Children": [["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": "https://c.test/", "URIDictionary": ["title": "C"]]]]]]
            let plist = (try? PropertyListSerialization.data(fromPropertyList: safari, format: .binary, options: 0)) ?? Data()
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("import-fixture-\(UUID().uuidString)")
            try? Data(chrome.utf8).write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            let ok = BrowserImport.chrome.load([file]) == [ImportedFolder(name: "Bar", links: [("A", "https://a.test/")])]
                && BrowserImport.arc.parse(Data(arc.utf8)) == [ImportedFolder(name: "Work", links: [("B", "https://b.test/")])]
                && BrowserImport.safari.parse(plist) == [ImportedFolder(name: "", links: [("C", "https://c.test/")])]
            let home = FileManager.default.temporaryDirectory.appendingPathComponent("import-home-\(UUID().uuidString)")
            let dia = home.appendingPathComponent("Library/Application Support/Dia/User Data/Default")
            try? FileManager.default.createDirectory(at: dia, withIntermediateDirectories: true)
            try? Data(chrome.utf8).write(to: dia.appendingPathComponent("Bookmarks"))
            defer { try? FileManager.default.removeItem(at: home) }
            let diaOK = BrowserImport.dia.load(BrowserImport.dia.files(home: home))?.first?.links.count == 1
            done(ok && diaOK ? .pass("Dia, Chrome, Arc and Safari fixtures read, script link dropped") : .fail("a fixture was read wrongly"))
        }

        // fuzz target for the three decoders: damaged and random bytes must not crash
        register("import-fuzz-decoders") { _, done in
            let seed = Array(#"{"roots":{"other":{"children":[{"type":"url","url":"https://a.test/"}]}},"sidebar":{"containers":[{"items":[{}]}]}}"#.utf8)
            for i in 0..<3000 {
                var b = seed
                if i % 2 == 0 { for _ in 0..<4 { b[Int.random(in: 0..<b.count)] = UInt8.random(in: 0...255) } }
                else { b = (0..<Int.random(in: 0..<200)).map { _ in UInt8.random(in: 0...255) } }
                for s in BrowserImport.allCases { _ = s.parse(Data(b)) }
            }
            done(.pass("3000 inputs per decoder"))
        }

        register("import-adds-folders-without-touching-open-tabs") { app, done in
            let before = app.tabs.map { $0.id }, folders = app.folders.count
            app.addImported([ImportedFolder(name: "", links: [("A", "https://a.test/")])], from: .chrome)
            let new = app.tabs.filter { !before.contains($0.id) }
            let ok = new.count == 1 && new[0].webIfLoaded == nil && app.folders.count == folders + 1 && app.folders.last?.name == "Chrome"
            app.tabs.removeAll { !before.contains($0.id) }; app.folders.removeLast(); app.reloadSidebar(); app.save()
            done(ok ? .pass("one unloaded tab in a new folder") : .fail("import did not add one unloaded tab in a folder"))
        }
    }
}
