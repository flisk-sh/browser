import Cocoa
import WebKit

// Downloads manager. A navigation that WebKit cannot show (or that is sent as an attachment) becomes a WKDownload (macOS 11.3+).
// DownloadManager picks ~/Downloads/<name> with a unique suffix, tracks progress, and reveals the finished file in Finder.
// The list lives in memory only: nothing about downloads is written to disk, so private browsing leaves no record here.
// The toolbar popover shows progress, Show in Finder, Cancel, and a Clear for finished rows.

/// Shows files in Finder. A test seam: the self-test swaps `show` to record the call and still reveals for real.
enum FinderReveal {
    static var show: ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }
}

final class DownloadItem {
    enum State { case running, done, failed, canceled }
    var name: String
    var destination: URL?
    var state: State = .running
    var fraction: Double = 0
    fileprivate var download: WKDownload?
    fileprivate var progressObs: NSKeyValueObservation?

    init(name: String, download: WKDownload) { self.name = name; self.download = download }

    /// Set by DownloadManager: settles a row whose cancel completed without a delegate call.
    fileprivate var cancelDone: ((DownloadItem) -> Void)?

    /// Stops the transfer. WebKit normally calls didFailWithError with NSURLErrorCancelled, which removes the partial file.
    /// The cancel completion is the fallback: WebKit can complete the cancel without that call, which left the row running.
    func cancel() {
        download?.cancel { [weak self] _ in
            guard let self else { return }
            self.cancelDone?(self)
        }
    }
}

final class DownloadManager: NSObject, WKDownloadDelegate {
    static let shared = DownloadManager()
    static let changed = Notification.Name("browser.downloads.changed")

    /// Newest first.
    private(set) var items: [DownloadItem] = []

    /// True when WebKit should hand this response to a download instead of rendering it.
    static func wantsDownload(_ r: WKNavigationResponse) -> Bool {
        if !r.canShowMIMEType { return true }
        if let h = r.response as? HTTPURLResponse, let cd = h.value(forHTTPHeaderField: "Content-Disposition") {
            return cd.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment")
        }
        return false
    }

    /// Called from the navigation delegate when a navigation turns into a download.
    func adopt(_ d: WKDownload) {
        let item = DownloadItem(name: DownloadManager.safeName(d.originalRequest?.url?.lastPathComponent ?? ""), download: d)
        d.delegate = self
        item.cancelDone = { [weak self] it in self?.settleCanceled(it) }
        items.insert(item, at: 0)
        let p: Progress? = d.progress
        item.progressObs = p?.observe(\.fractionCompleted, options: [.new]) { [weak self, weak item] _, change in
            guard let self, let item else { return }
            let f = change.newValue ?? 0
            // Post only on whole-percent steps so the popover is not rebuilt on every chunk.
            if Int(f * 100) != Int(item.fraction * 100) { item.fraction = f; self.changed() }
        }
        changed()
    }

    func clearFinished() {
        items.removeAll { $0.state != .running }
        changed()
    }

    /// Drops one row (the self-test uses it to remove only the rows it made).
    func forget(_ item: DownloadItem) {
        items.removeAll { $0 === item }
        changed()
    }

    // MARK: WKDownloadDelegate

    func download(_ d: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        guard let item = item(for: d) else { completionHandler(nil); return }
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
        let url = uniqueURL(in: dir, name: DownloadManager.safeName(suggestedFilename))
        item.name = url.lastPathComponent
        item.destination = url
        completionHandler(url)   // called exactly once per download
        changed()
    }

    func download(_ d: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let item = item(for: d) else { return }
        item.state = (error as NSError).code == NSURLErrorCancelled ? .canceled : .failed
        // No resume support: remove the partial file so nothing half-written is left behind.
        if let u = item.destination { try? FileManager.default.removeItem(at: u) }
        finish(item)
    }

    func downloadDidFinish(_ d: WKDownload) {
        guard let item = item(for: d) else { return }
        item.state = .done
        item.fraction = 1
        // Mark the file as downloaded from the web, so Gatekeeper checks it on first open. These are the values of
        // kLSQuarantineTypeKey and kLSQuarantineTypeWebDownload, written as strings to avoid depending on the symbols.
        if var u = item.destination {
            var v = URLResourceValues()
            v.quarantineProperties = ["LSQuarantineType": "LSQuarantineTypeWebDownload"]
            try? u.setResourceValues(v)
        }
        finish(item)
        if let u = item.destination { FinderReveal.show([u]) }
    }

    // MARK: helpers

    private func item(for d: WKDownload) -> DownloadItem? { items.first { $0.download === d } }

    /// A cancel that completed while the row still ran: mark it canceled and drop the partial file.
    private func settleCanceled(_ item: DownloadItem) {
        guard item.state == .running else { return }
        item.state = .canceled
        if let u = item.destination { try? FileManager.default.removeItem(at: u) }
        finish(item)
    }

    private func finish(_ item: DownloadItem) {
        item.download = nil
        item.progressObs = nil
        changed()
    }

    private func changed() { NotificationCenter.default.post(name: DownloadManager.changed, object: self) }

    /// Keeps the name a plain file name: no path parts, no leading dots, never empty.
    static func safeName(_ s: String) -> String {
        var n = s.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        while n.hasPrefix(".") { n.removeFirst() }
        return n.isEmpty ? "download" : n
    }

    /// "name.ext", then "name (1).ext", "name (2).ext", ... Skips names already on disk or held by a running download.
    private func uniqueURL(in dir: URL, name: String) -> URL {
        let fm = FileManager.default
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        func candidate(_ n: Int) -> URL {
            let stem = n == 0 ? name : (ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)")
            return dir.appendingPathComponent(stem)
        }
        var n = 0
        while true {
            let c = candidate(n)
            let held = items.contains { $0.state == .running && $0.destination == c }
            if !fm.fileExists(atPath: c.path) && !held { return c }
            n += 1
        }
    }
}

/// Toolbar popover listing downloads. Rebuilt on every change notification; progress steps arrive whole-percent only.
final class DownloadsPopover: NSPopover, NSPopoverDelegate {
    static let shared = DownloadsPopover()
    private let column = NSStackView()
    private var observer: NSObjectProtocol?
    private let width: CGFloat = 320

    override init() {
        super.init()
        behavior = .transient; animates = !reduceMotion; delegate = self
        column.orientation = .vertical; column.alignment = .leading; column.spacing = 8
        column.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        let vc = NSViewController(); vc.view = column; contentViewController = vc
        observer = NotificationCenter.default.addObserver(forName: DownloadManager.changed, object: nil, queue: .main) { [weak self] _ in
            if self?.isShown == true { self?.rebuild() }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func toggle(relativeTo v: NSView) {
        if isShown { performClose(nil); return }
        if PopoverToggle.justClosed(self) { return }
        rebuild()
        show(relativeTo: v.bounds, of: v, preferredEdge: .maxY)
    }

    private func rebuild() {
        column.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let items = DownloadManager.shared.items
        if items.isEmpty {
            let empty = label(L("downloads.empty"), size: 12, color: Theme.text2)
            column.addArrangedSubview(empty)
            empty.widthAnchor.constraint(equalToConstant: width).isActive = true
        } else {
            let title = label(L("downloads.title"), size: 13, weight: .semibold)
            let clear = HoverButton(symbol: "trash", key: "tip.download_clear", size: 12, box: 24)
            clear.onClick = { DownloadManager.shared.clearFinished() }
            clear.isEnabled = items.contains { $0.state != .running }
            let head = NSStackView(views: [title, NSView(), clear])
            head.orientation = .horizontal; head.alignment = .centerY; head.spacing = 8
            column.addArrangedSubview(head)
            head.widthAnchor.constraint(equalToConstant: width).isActive = true
            for item in items { column.addArrangedSubview(row(item)) }
        }
        column.layoutSubtreeIfNeeded()
        contentSize = column.fittingSize
    }

    private func row(_ item: DownloadItem) -> NSView {
        let (symbol, tint): (String, NSColor)
        switch item.state {
        case .running: (symbol, tint) = ("arrow.down.circle", Theme.text2)
        case .done: (symbol, tint) = ("checkmark.circle.fill", Theme.ok)
        case .failed: (symbol, tint) = ("exclamationmark.triangle.fill", Theme.bad)
        case .canceled: (symbol, tint) = ("xmark.circle", Theme.text3)
        }
        let icon = NSImageView(image: sym(symbol, 18, .regular) ?? NSImage())
        icon.contentTintColor = tint
        icon.setContentHuggingPriority(.required, for: .horizontal)
        switch item.state {
        case .failed: icon.toolTip = L("downloads.failed")
        case .canceled: icon.toolTip = L("downloads.canceled")
        default: break
        }
        icon.setAccessibilityLabel(icon.toolTip)

        let name = label(item.name, size: 13)
        name.lineBreakMode = .byTruncatingMiddle
        name.maximumNumberOfLines = 1
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let text = NSStackView(views: [name])
        text.orientation = .vertical; text.alignment = .leading; text.spacing = 4

        if item.state == .running {
            let bar = NSProgressIndicator()
            bar.style = .bar; bar.isIndeterminate = false; bar.minValue = 0; bar.maxValue = 1
            bar.doubleValue = item.fraction
            bar.widthAnchor.constraint(equalToConstant: 180).isActive = true
            text.addArrangedSubview(bar)
        }

        var buttons: [NSView] = []
        if item.state == .done {
            let show = HoverButton(symbol: "folder", key: "tip.download_show", size: 12, box: 24)
            show.onClick = { [weak item] in if let u = item?.destination { FinderReveal.show([u]) } }
            buttons.append(show)
        }
        if item.state == .running {
            let cancel = HoverButton(symbol: "xmark", key: "tip.download_cancel", size: 11, box: 24)
            cancel.onClick = { [weak item] in item?.cancel() }
            buttons.append(cancel)
        }

        let row = NSStackView(views: [icon, text, NSView()] + buttons)
        row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 8
        row.widthAnchor.constraint(equalToConstant: width).isActive = true
        return row
    }
}

// Navigation hooks. The response hook in Browser.swift returns .download for attachments and unshowable types;
// WebKit then calls one of these with the new download, which needs its delegate set right away.
extension App {
    @available(macOS 11.3, *)
    func webView(_ w: WKWebView, navigationAction a: WKNavigationAction, didBecome d: WKDownload) { DownloadManager.shared.adopt(d) }

    @available(macOS 11.3, *)
    func webView(_ w: WKWebView, navigationResponse r: WKNavigationResponse, didBecome d: WKDownload) { DownloadManager.shared.adopt(d) }

    func toggleDownloads() { DownloadsPopover.shared.toggle(relativeTo: toolbar.downloads) }
}
