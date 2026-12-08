import Cocoa
import WebKit

// Find in page: one bar per tab, floating at the top right of the page card.
// Cmd+F opens it, typing searches as you go, Return / Cmd+G step forward, Shift+Return / Shift+Cmd+G step back,
// Escape (or the close button) hides it and clears the page selection. Uses WKWebView.find, macOS 11+.

final class FindBar: Surface, NSTextFieldDelegate {
    private let page: () -> WKWebView?
    let field = NSTextField()
    let noMatches = label(L("find.no_matches"), size: 11, color: Theme.bad)
    private var generation = 0   // bumped on every search and on hide, so late completions are ignored

    init(page: @escaping () -> WKWebView?) {
        self.page = page
        super.init()
        fill = Theme.cardBG; stroke = Theme.cardBorder; radius = 10
        drop = (opacity: 0.18, radius: 6, dy: -1)

        let icon = NSImageView(image: sym("magnifyingglass", 12, .regular, desc: L("find.placeholder")) ?? NSImage())
        icon.contentTintColor = Theme.text2
        icon.translatesAutoresizingMaskIntoConstraints = false

        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = .systemFont(ofSize: 13); field.textColor = Theme.text
        field.placeholderString = L("find.placeholder")
        field.setAccessibilityLabel(L("find.placeholder"))
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 180).isActive = true

        let prev = HoverButton(symbol: "chevron.up", key: "find.prev", size: 11, weight: .semibold, box: 22)
        prev.onClick = { [weak self] in self?.search(backwards: true) }
        let next = HoverButton(symbol: "chevron.down", key: "find.next", size: 11, weight: .semibold, box: 22)
        next.onClick = { [weak self] in self?.search(backwards: false) }
        let close = HoverButton(symbol: "xmark", key: "find.close", size: 10, weight: .semibold, box: 22)
        close.onClick = { [weak self] in self?.hide() }

        let stack = NSStackView(views: [icon, field, noMatches, prev, next, close])
        stack.orientation = .horizontal; stack.alignment = .centerY; stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 10, bottom: 5, right: 5)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        noMatches.isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    var isShown: Bool { superview != nil }

    /// Cmd+F: show the bar over the page (keeping this tab's last query) and select the query so typing replaces it.
    func open(in container: NSView) {
        removeFromSuperview()   // also drops the constraints from any earlier host
        container.addSubview(self)
        NSLayoutConstraint.activate([
            trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
        ])
        window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    /// Escape, close button, or a tab switch: clear the page selection and take the bar away.
    func hide() {
        guard isShown else { return }
        generation += 1
        if let w = page() {
            w.evaluateJavaScript("window.getSelection().removeAllRanges()", completionHandler: nil)
            if window?.firstResponder === field.currentEditor() { window?.makeFirstResponder(w) }
        }
        removeFromSuperview()
    }

    /// Cmd+G (backwards: false) and Shift+Cmd+G (backwards: true). Opens the bar first if it is hidden.
    func step(backwards: Bool, in container: NSView) {
        if !isShown { open(in: container) }
        if field.stringValue.isEmpty { field.selectText(nil); return }
        search(backwards: backwards)
    }

    private func search(backwards: Bool) {
        guard let web = page() else { return }
        let q = field.stringValue
        generation += 1
        let g = generation
        if q.isEmpty {
            noMatches.isHidden = true
            web.evaluateJavaScript("window.getSelection().removeAllRanges()", completionHandler: nil)
            return
        }
        if #available(macOS 11.0, *) {
            let cfg = WKFindConfiguration()
            cfg.caseSensitive = false; cfg.wraps = true; cfg.backwards = backwards
            web.find(q, configuration: cfg) { [weak self] result in
                guard let self = self, g == self.generation else { return }
                self.noMatches.isHidden = result.matchFound
                self.field.textColor = result.matchFound ? Theme.text : Theme.bad
            }
        }
    }

    // MARK: NSTextFieldDelegate
    func controlTextDidChange(_ n: Notification) { search(backwards: false) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.insertNewline(_:)):
            search(backwards: NSEvent.modifierFlags.contains(.shift)); return true
        case #selector(NSResponder.cancelOperation(_:)):
            hide(); return true
        default: return false
        }
    }
}
