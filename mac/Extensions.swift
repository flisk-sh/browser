import Cocoa
import WebKit

// Web extensions brought over from a Chromium browser (Chrome, Dia). Only when ticked in Import from Another Browser.
// Each extension folder is copied into ~/Library/Application Support/browser/extensions/<id>/ and loaded with WebKit's own
// extension API (macOS 15.4+). Nothing is fetched from the network. WebKit decides what it can run: an extension that uses
// Chrome-only features loads with errors, and is reported instead of hidden.
// ExtensionImport is pure apart from the file reads and the copy; ExtensionHost wires it to WebKit.

enum ExtensionImport {
    static let maxExtensions = 50, maxBytes = 200_000_000

    /// Where the copies live.
    static func store(support: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]) -> URL {
        support.appendingPathComponent("browser/extensions")
    }

    /// The newest version folder of every extension a Chromium browser has installed, across its profiles.
    /// `userData` is the folder that holds "Default" and "Profile N". A folder without a manifest.json is not an extension.
    static func found(in userData: URL) -> [(id: String, dir: URL)] {
        let fm = FileManager.default
        let profiles = ((try? fm.contentsOfDirectory(atPath: userData.path)) ?? []).sorted()
            .filter { $0 == "Default" || $0.hasPrefix("Profile ") }
        var seen = Set<String>(), out: [(id: String, dir: URL)] = []
        for p in profiles {
            let root = userData.appendingPathComponent(p).appendingPathComponent("Extensions")
            for id in ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).sorted() where seen.insert(id).inserted {
                let versions = ((try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(id).path)) ?? []).sorted { $0.compare($1, options: .numeric) == .orderedAscending }
                guard let v = versions.last else { continue }
                let dir = root.appendingPathComponent(id).appendingPathComponent(v)
                if fm.fileExists(atPath: dir.appendingPathComponent("manifest.json").path), out.count < maxExtensions { out.append((id, dir)) }
            }
        }
        return out
    }

    /// Copies each extension into the store, replacing an older copy. Returns the ids that were copied.
    @discardableResult
    static func copy(_ items: [(id: String, dir: URL)], to store: URL = ExtensionImport.store()) -> [String] {
        let fm = FileManager.default
        try? fm.createDirectory(at: store, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var done: [String] = []
        for (id, dir) in items {
            guard id.range(of: "^[a-p]{32}$", options: .regularExpression) != nil,   // a Chromium extension id, never a path
                  size(of: dir) <= maxBytes else { continue }
            let to = store.appendingPathComponent(id)
            try? fm.removeItem(at: to)
            if (try? fm.copyItem(at: dir, to: to)) != nil { done.append(id) }
        }
        return done
    }

    static func size(of dir: URL) -> Int {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return e.compactMap { ($0 as? URL).flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } }.reduce(0, +)
    }

    /// The copies in the store.
    static func installed(store: URL = ExtensionImport.store()) -> [URL] {
        (((try? FileManager.default.contentsOfDirectory(atPath: store.path)) ?? []).sorted())
            .map { store.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) }
    }
}

/// One WebKit extension controller for the whole app. Window configurations share it; private windows do not get it.
@available(macOS 15.4, *)
@MainActor
final class ExtensionHost {
    static let shared = ExtensionHost()
    let controller = WKWebExtensionController(configuration: .default())
    private var loaded = Set<URL>()

    struct Result { var name: String; var problems: [String] }

    /// Loads every copy not loaded yet. The user ticked "extensions" for this import, so what each one asks for is granted.
    func loadAll(_ done: (([Result]) -> Void)? = nil) {
        let todo = ExtensionImport.installed().filter { loaded.insert($0).inserted }
        Task { @MainActor in
            var results: [Result] = []
            for dir in todo {
                do {
                    let ext = try await WKWebExtension(resourceBaseURL: dir)
                    let ctx = WKWebExtensionContext(for: ext)
                    for p in ext.requestedPermissions { ctx.setPermissionStatus(.grantedExplicitly, for: p) }
                    for m in ext.requestedPermissionMatchPatterns { ctx.setPermissionStatus(.grantedExplicitly, for: m) }
                    try controller.load(ctx)
                    results.append(Result(name: ext.displayName ?? dir.lastPathComponent, problems: ext.errors.map { $0.localizedDescription }))
                } catch {
                    results.append(Result(name: dir.lastPathComponent, problems: [error.localizedDescription]))
                }
            }
            done?(results)
        }
    }
}

extension App {
    /// Adds the shared extension controller to a window's configuration. Not in a private window.
    func installExtensions(in c: WKWebViewConfiguration) {
        guard !isPrivate, #available(macOS 15.4, *) else { return }
        c.webExtensionController = ExtensionHost.shared.controller
    }

    /// Loads the copies that exist at launch. Cheap when there are none.
    func loadExtensionsAtLaunch() {
        guard #available(macOS 15.4, *), !ExtensionImport.installed().isEmpty else { return }
        ExtensionHost.shared.loadAll()
    }

    /// Copies and loads the extensions of a Chromium source, then hands back one note for the import summary.
    func importExtensions(from source: BrowserImport, _ done: @escaping (String) -> Void) {
        guard #available(macOS 15.4, *) else { return done(L("import.extensions_old")) }
        let folder = source.folder()
        // Sizing and copying up to 50 extensions walks every file, so it runs off the main thread; only the WebKit load comes back to main.
        DispatchQueue.global(qos: .userInitiated).async {
            let copied = ExtensionImport.copy(ExtensionImport.found(in: folder))
            DispatchQueue.main.async {
                guard !copied.isEmpty else { return done(L("import.extensions_none", ["name": source.name])) }
                ExtensionHost.shared.loadAll { results in
                    let bad = results.filter { !$0.problems.isEmpty }
                    var note = L("import.extensions_done", ["n": "\(results.count - bad.count)", "name": source.name])
                    if !bad.isEmpty { note += "\n" + L("import.extensions_problems") + "\n" + bad.map { "\($0.name): \($0.problems.first ?? "")" }.joined(separator: "\n") }
                    done(note)
                }
            }
        }
    }
}
