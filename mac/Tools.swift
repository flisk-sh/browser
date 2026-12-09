import Cocoa

// Tools popover (toolbar button and Tools menu): show or hide each pane, plus the layout chooser.
// Rows reuse ListRow from Plus.swift. Everything here is local.

final class ToolsPopover: NSPopover {
    unowned let app: App
    private let stack = NSStackView()

    init(app: App) {
        self.app = app
        super.init()
        behavior = .transient; animates = !reduceMotion
        let host = NSVisualEffectView()
        host.material = .popover; host.blendingMode = .behindWindow; host.state = .active
        // The stack spans the popover edge to edge, so the hairline does too; rows inset themselves by 8 pt on each side.
        stack.orientation = .vertical; stack.alignment = .centerX; stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(stack)
        NSLayoutConstraint.activate([
            host.widthAnchor.constraint(equalToConstant: 320),
            stack.leadingAnchor.constraint(equalTo: host.leadingAnchor), stack.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            stack.topAnchor.constraint(equalTo: host.topAnchor, constant: 8), stack.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -8),
        ])
        let vc = NSViewController(); vc.view = host; contentViewController = vc
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError() }

    func reload() { rebuild() }
    private func keys(_ s: String) -> NSView? {
        if s.isEmpty { return nil }
        let k = NSStackView(views: s.map { KeyCap(String($0)) }); k.spacing = 3
        return k
    }
    private func row(_ symbol: String, _ title: String, _ sub: String, _ shortcut: String, enabled: Bool = true, _ f: @escaping () -> Void) {
        let r = ListRow(symbol: symbol, title: title, subtitle: sub, trailing: keys(shortcut)) { [weak self] in self?.performClose(nil); f() }
        if !enabled { r.alphaValue = 0.4; r.onClick = nil }
        stack.addArrangedSubview(r); r.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -16).isActive = true
    }
    private func rebuild() {
        stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        let a = app
        row("globe", L("tools.browser"), L("tools.browser_sub"), "\u{21E7}\u{2318}B") { a.focusBrowser() }
        row("folder", L("tools.files"), L("tools.files_sub"), "\u{21E7}\u{2318}F") { a.revealFiles() }
        row("pencil.tip.crop.circle", L("tools.annotate"), L("tools.annotate_sub"), "") { a.toggleAnnotate() }
        row("terminal", L("tools.terminal"), a.visibleTerminal ? L("tools.shown") : L("tools.hidden"), "\u{2318}J") { a.toggleTerminal() }
        row("bubble.left.and.magnifyingglass", L("tools.chat"), a.visibleChat ? L("tools.shown") : L("tools.hidden"), "\u{2318};") { a.toggleChat() }
        row("square.stack.3d.up", L("tools.tasks"), L("tools.tasks_sub"), "\u{2318}Y") { a.showStats() }
        row("iphone.and.ipad", L("tools.device"), a.tab.device.on ? L("tools.device_on", ["name": a.tab.device.preset?.display ?? ""]) : L("tools.device_off"), "\u{2325}\u{2318}M") { a.toggleDevice() }
        let simOK = Simulator.webURL(for: a.tabURL(a.tab)) != nil
        row("iphone.gen3", L("tools.sim"), simOK ? L("tools.sim_ok") : L("tools.sim_no"), "\u{21E7}\u{2318}I", enabled: simOK) { a.openInSimulator() }
        let line = Surface(); line.fill = Theme.hairline
        stack.addArrangedSubview(line)
        NSLayoutConstraint.activate([line.heightAnchor.constraint(equalToConstant: 1), line.widthAnchor.constraint(equalTo: stack.widthAnchor)])
        row("rectangle.split.3x1", L("tools.layout"), L("tools.layout_sub", ["id": a.curLayout.rawValue, "title": a.curLayout.spec.title]), "\u{21E7}\u{2318}L") { a.showChooser() }
        row("clock", L("tools.auto"), App.autoOn ? L("tools.auto_on") : L("tools.auto_off"), "") { a.toggleAutoLayout() }
        row("person.crop.circle", L("tools.profile"), L("tools.profile_sub", ["emoji": a.profile.emoji, "name": ProfileStore.shared.displayName(a.profile)]), "\u{2325}\u{2318}P") { a.showProfileMenu() }
        let li = Localizer.shared.info
        row("globe", L("tools.language"), li.map { L("tools.language_sub", ["native": $0.native, "name": $0.name]) } ?? "English", "") { a.showLanguage() }
    }
}
