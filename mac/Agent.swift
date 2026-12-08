import Cocoa

// "New Agent": start a coding-agent CLI in the terminal pane. A harness is a CLI found on disk; the model is a flag value.
// Nothing is installed or downloaded here. The command is typed into the user's own login shell, so it runs exactly as if typed.

struct Harness {
    let id: String, name: String, bin: String
    let models: [String]                    // empty entry means "Default" is added by the chooser
    let installHint: String
    /// Command line for a model ("" = harness default). Model values come from the fixed lists above only.
    func command(model: String) -> String {
        if let o = ProcessInfo.processInfo.environment["BROWSER_AGENT_CMD"], !o.isEmpty { return o }   // test override: a harmless command instead of a real agent
        if model.isEmpty { return id == "goose" ? "goose session" : bin }
        switch id {
        case "goose": return "GOOSE_MODEL=\(model) goose session"
        default: return "\(bin) --model \(model)"
        }
    }
    // BANNED FOREVER: Gemini CLI (people got their accounts banned). Never add it back, not here, not in the palette, not in docs.
    static let all: [Harness] = [
        Harness(id: "claude", name: "Claude Code", bin: "claude", models: ["opus", "sonnet", "haiku"], installHint: "npm i -g @anthropic-ai/claude-code"),
        Harness(id: "codex", name: "Codex", bin: "codex", models: ["gpt-5", "gpt-5-codex", "o3"], installHint: "npm i -g @openai/codex"),
        Harness(id: "opencode", name: "OpenCode", bin: "opencode", models: ["anthropic/claude-sonnet-4-5", "openai/gpt-5"], installHint: "npm i -g opencode-ai"),
        Harness(id: "goose", name: "Goose", bin: "goose", models: ["gpt-5", "claude-sonnet-4-5"], installHint: "brew install block-goose-cli"),
        Harness(id: "aider", name: "Aider", bin: "aider", models: ["sonnet", "opus", "4o"], installHint: "pipx install aider-chat"),
    ]
    static func named(_ id: String?) -> Harness? { all.first { $0.id == id } }

    /// Folders a GUI app does not have on its PATH but a login shell does.
    static var searchDirs: [String] {
        let h = NSHomeDirectory()
        let env = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return env + ["\(h)/.local/bin", "\(h)/.bun/bin", "\(h)/.claude/local", "\(h)/.cargo/bin", "\(h)/.npm-global/bin", "\(h)/go/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
    }
    var installed: Bool { Harness.searchDirs.contains { FileManager.default.isExecutableFile(atPath: $0 + "/" + bin) } }
}

enum AgentPrefs {
    static let harnessKey = "agent.harness", modelKey = "agent.model"
    static var harness: Harness? { Harness.named(UserDefaults.standard.string(forKey: harnessKey)) }
    static var model: String { UserDefaults.standard.string(forKey: modelKey) ?? "" }
    static func save(_ h: Harness, _ m: String) { UserDefaults.standard.set(h.id, forKey: harnessKey); UserDefaults.standard.set(m, forKey: modelKey) }
    static var summary: String? {
        guard let h = harness else { return nil }
        return h.name + " \u{00B7} " + (model.isEmpty ? L("agent.default") : model)
    }
}

extension App {
    /// New Agent button: first use asks which harness and model, later uses start straight away.
    @objc func newAgent() {
        guard let h = AgentPrefs.harness, h.installed else { showAgentSettings(); return }
        runAgent(h, model: AgentPrefs.model)
    }
    @objc func showAgentSettings() {
        guard let root = window.contentView else { return }
        if let t = TipModal.current { t.dismiss(animated: false) }
        AgentChooser.show(in: root) { [weak self] h, m in self?.runAgent(h, model: m) }
    }
    func runAgent(_ h: Harness, model: String) {
        let fresh = term.proc == nil
        if !visibleTerminal { setPane(.terminal, on: true) }
        term.setVisible(true)
        if term.proc == nil { term.launch() }
        // Ctrl-U clears anything half typed on the prompt, then the command and Return go in as keystrokes.
        let line = "\u{15}" + h.command(model: model) + "\n"
        let b64 = Data(line.utf8).base64EncodedString()
        DispatchQueue.main.asyncAfter(deadline: .now() + (fresh ? 0.6 : 0.1)) { [weak self] in self?.term.send(["t": "in", "d": b64]) }
    }
    @objc func menuAgentSettings(_ s: Any?) { showAgentSettings() }
    func agentMenu() -> NSMenu {
        let m = NSMenu()
        if let s = AgentPrefs.summary { let i = m.addItem(withTitle: s, action: nil, keyEquivalent: ""); i.isEnabled = false }
        let c = m.addItem(withTitle: L("agent.change"), action: #selector(menuAgentSettings(_:)), keyEquivalent: ""); c.target = self
        return m
    }
}

// MARK: two-step chooser sheet: harness, then model
final class AgentChooser: Surface {
    static weak var current: AgentChooser?
    private var onPick: ((Harness, String) -> Void)?
    private var harness: Harness?
    private let card = Surface()
    private let stack = NSStackView()
    let heading = label("", size: 17, weight: .semibold)
    private let sub = label("", size: 12, color: Theme.text2)
    var back: HoverButton?

    static func show(in root: NSView, onPick: @escaping (Harness, String) -> Void) {
        guard current == nil else { return }
        let m = AgentChooser(); current = m; m.onPick = onPick
        root.addSubview(m)
        NSLayoutConstraint.activate([m.leadingAnchor.constraint(equalTo: root.leadingAnchor), m.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                                     m.topAnchor.constraint(equalTo: root.topAnchor), m.bottomAnchor.constraint(equalTo: root.bottomAnchor)])
        m.step1()
        m.alphaValue = 0
        root.window?.makeFirstResponder(m)
        NSAnimationContext.runAnimationGroup { $0.duration = reduceMotion ? 0 : 0.15; m.animator().alphaValue = 1 }
    }
    override var acceptsFirstResponder: Bool { true }

    override init() {
        super.init()
        translatesAutoresizingMaskIntoConstraints = false
        fill = Theme.scrim
        card.translatesAutoresizingMaskIntoConstraints = false
        card.fill = Theme.cardBG; card.radius = 14; card.stroke = Theme.cardBorder; card.drop = (0.5, 30, -10)
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card); card.addSubview(heading); card.addSubview(sub); card.addSubview(stack)
        let bk = HoverButton(symbol: "chevron.left", label: L("agent.back"), size: 12, weight: .semibold, box: 24)
        bk.onClick = { [weak self] in self?.step1() }
        card.addSubview(bk); back = bk
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor), card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 400),
            bk.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12), bk.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            heading.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 44), heading.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            heading.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -16),
            sub.leadingAnchor.constraint(equalTo: heading.leadingAnchor), sub.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 2),
            sub.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10), stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: sub.bottomAnchor, constant: 12), stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
        ])
        setAccessibilityRole(.group); setAccessibilityLabel(L("agent.title"))
    }
    required init?(coder: NSCoder) { fatalError() }

    private func clear() { stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() } }
    private func add(_ r: NSView) { stack.addArrangedSubview(r); r.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }

    private func step1() {
        harness = nil; clear(); back?.isHidden = true
        heading.stringValue = L("agent.choose_harness"); sub.stringValue = L("agent.step", ["n": 1])
        let cur = AgentPrefs.harness?.id
        for h in Harness.all {
            let ok = h.installed
            let subtitle = ok ? (h.id == cur ? L("agent.current") : h.bin) : L("agent.install_hint", ["cmd": h.installHint])
            let r = ListRow(symbol: ok ? "sparkle" : "arrow.down.circle", title: h.name, subtitle: subtitle, trailing: nil) { [weak self] in if ok { self?.step2(h) } }
            if !ok { r.alphaValue = 0.45; r.setAccessibilityLabel(L("agent.not_installed", ["name": h.name])); r.toolTip = L("agent.not_installed", ["name": h.name]) }
            else { r.toolTip = h.name }
            add(r)
        }
    }
    func step2(_ h: Harness) {
        harness = h; clear(); back?.isHidden = false
        heading.stringValue = L("agent.choose_model", ["name": h.name]); sub.stringValue = L("agent.step", ["n": 2])
        let cur = AgentPrefs.harness?.id == h.id ? AgentPrefs.model : nil
        for m in [""] + h.models {
            let title = m.isEmpty ? L("agent.default") : m
            let r = ListRow(symbol: cur == m ? "checkmark.circle.fill" : "cpu", title: title, subtitle: h.command(model: m), trailing: nil) { [weak self] in self?.pick(h, m) }
            add(r)
        }
    }
    private func pick(_ h: Harness, _ m: String) {
        AgentPrefs.save(h, m)
        let cb = onPick
        dismiss()
        cb?(h, m)
    }
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 { if harness != nil { step1() } else { dismiss() } } else { super.keyDown(with: e) }
    }
    override func mouseDown(with e: NSEvent) {
        if card.frame.contains(convert(e.locationInWindow, from: nil)) { return }
        dismiss()
    }
    override var mouseDownCanMoveWindow: Bool { false }
    func dismiss() {
        AgentChooser.current = nil
        let end: () -> Void = { [weak self] in self?.removeFromSuperview() }
        if !reduceMotion { NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; self.animator().alphaValue = 0 }, completionHandler: end) } else { end() }
    }
}
