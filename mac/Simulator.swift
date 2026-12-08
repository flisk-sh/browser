import Cocoa

// Open the current page in Mobile Safari inside an iOS Simulator via xcrun simctl.
// Every command is an argv array (never a shell), runs off the main thread with a timeout, and every failure
// ends in a toast. SIMULATOR_DRYRUN=1 reports the argv lists instead of running them.

final class Simulator {
    static let shared = Simulator()
    static let xcrun = "/usr/bin/xcrun"
    static var dryRun: Bool { ProcessInfo.processInfo.environment["SIMULATOR_DRYRUN"] == "1" }
    private var running = false
    private let q = DispatchQueue(label: "sim", qos: .userInitiated)

    /// The real http(s) URL for a tab URL; nil when the page cannot open in a Simulator.
    static func webURL(for s: String) -> URL? {
        guard var u = URL(string: s), let sc = u.scheme?.lowercased(), sc == "http" || sc == "https", u.host != nil else { return nil }
        if u.host == "127.0.0.1", u.port == 7777, let c = URLComponents(url: u, resolvingAgainstBaseURL: false),
           let raw = c.queryItems?.first(where: { $0.name == "url" })?.value, let inner = URL(string: raw), inner.scheme?.hasPrefix("http") == true { u = inner }
        return u
    }

    struct Result { var code: Int32; var out: String; var err: String; var timedOut = false }
    func run(_ args: [String], timeout: TimeInterval = 20) -> Result {
        let p = Process(); p.executableURL = URL(fileURLWithPath: Simulator.xcrun); p.arguments = args
        let o = Pipe(), e = Pipe(); p.standardOutput = o; p.standardError = e
        do { try p.run() } catch { return Result(code: 127, out: "", err: "\(error.localizedDescription)") }
        var timedOut = false
        let kill = DispatchWorkItem { timedOut = true; p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        var od = Data(), ed = Data()
        let g = DispatchGroup()
        g.enter(); DispatchQueue.global().async { od = o.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        g.enter(); DispatchQueue.global().async { ed = e.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        p.waitUntilExit(); kill.cancel(); g.wait()
        return Result(code: p.terminationStatus, out: String(decoding: od, as: UTF8.self), err: String(decoding: ed, as: UTF8.self), timedOut: timedOut)
    }

    private func toast(_ title: String?, _ body: String, sticky: Bool = false, action: (String, () -> Void)? = nil) {
        DispatchQueue.main.async { ToastCenter.show(ToastSpec(title: title, body: body, actionTitle: action?.0, action: action?.1, sticky: sticky, id: "sim")) }
    }
    private func fail(_ short: String, details: String) {
        let line = details.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? short
        let body = String((line.isEmpty ? short : line).prefix(140))
        toast(L("sim.error"), body, action: (L("sim.copy_details"), { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(details, forType: .string) }))
        DispatchQueue.main.async { (NSApp.delegate as? App)?.statusBar.flash(L("sim.flash", ["short": short])) }
        running = false
    }

    func open(_ url: URL) {
        if running { toast(nil, L("sim.already")); return }
        running = true
        let ustr = url.absoluteString
        if Simulator.dryRun {
            let lines = ["xcrun --find simctl", "xcrun simctl list devices booted --json", "xcrun simctl boot <udid>", "open -a Simulator", "xcrun simctl bootstatus <udid>", "xcrun simctl openurl booted \(ustr)"]
            FileHandle.standardError.write(Data(("SIMULATOR_DRYRUN\n" + lines.joined(separator: "\n") + "\n").utf8))
            toast(L("sim.dry"), L("sim.dry_body", ["host": url.host ?? ustr])); running = false; return
        }
        q.async { [self] in
            guard FileManager.default.isExecutableFile(atPath: Simulator.xcrun), run(["--find", "simctl"], timeout: 10).code == 0 else {
                emulateInApp(); return
            }
            let shown = DispatchWorkItem { [self] in toast(nil, L("sim.opening")) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: shown)
            func done() { shown.cancel() }

            var target = "booted", name = "Simulator"
            let b = run(["simctl", "list", "devices", "booted", "--json"], timeout: 15)
            if b.code != 0 { done(); fail(L("sim.f.list"), details: "xcrun simctl list devices booted --json\n\(b.err)"); return }
            let booted = Simulator.devices(b.out).filter { $0.runtime.contains("iOS") && $0.state == "Booted" }
            if let d = booted.first { name = d.name }
            else {
                let a = run(["simctl", "list", "devices", "available", "--json"], timeout: 15)
                let avail = Simulator.devices(a.out).filter { $0.runtime.contains("iOS") && $0.name.hasPrefix("iPhone") }
                guard let pick = Simulator.prefer(avail, last: UserDefaults.standard.string(forKey: "sim.lastUDID")) else {
                    done(); emulateInApp(); return
                }
                name = pick.name; target = pick.udid
                toast(nil, L("sim.booting", ["name": name]), sticky: true)
                let bt = run(["simctl", "boot", pick.udid], timeout: 30)
                if bt.code != 0 && bt.code != 149 && !bt.err.contains("current state: Booted") {
                    done(); fail(L("sim.f.boot"), details: "xcrun simctl boot \(pick.udid)\n\(bt.err)"); return
                }
                UserDefaults.standard.set(pick.udid, forKey: "sim.lastUDID")
            }
            Simulator.openApp()
            if target != "booted" {
                let bs = run(["simctl", "bootstatus", target], timeout: 60)
                if bs.timedOut { done(); fail(L("sim.f.boot_timeout"), details: "xcrun simctl bootstatus \(target) did not finish in 60 s"); return }
                if bs.code != 0 { done(); fail(L("sim.f.boot"), details: "xcrun simctl bootstatus \(target)\n\(bs.err)"); return }
            }
            let r = run(["simctl", "openurl", target, ustr], timeout: 20)
            done()
            if r.code != 0 { fail(L("sim.f.open"), details: "xcrun simctl openurl \(target) \(ustr)\n\(r.err)"); return }
            toast(nil, L("sim.opened", ["name": name])); running = false
        }
    }
    /// No Xcode needed: preview the current tab in the built-in iPhone emulation instead.
    private func emulateInApp() {
        DispatchQueue.main.async { [self] in
            (NSApp.delegate as? App)?.setDevice("iphone15")
            ToastCenter.show(ToastSpec(title: nil, body: L("sim.fallback"), actionTitle: nil, action: nil, sticky: false, id: "sim"))
            running = false
        }
    }

    // MARK: Android (Android SDK only, no Xcode): adb + emulator
    static func sdkTool(_ rel: String) -> String? {
        let env = ProcessInfo.processInfo.environment
        let roots = [env["ANDROID_HOME"], env["ANDROID_SDK_ROOT"], NSHomeDirectory() + "/Library/Android/sdk", "/opt/homebrew/share/android-commandlinetools"].compactMap { $0 }
        return roots.map { $0 + "/" + rel }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    func runTool(_ path: String, _ args: [String], timeout: TimeInterval = 20) -> Result {
        let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        let o = Pipe(); p.standardOutput = o; p.standardError = o
        do { try p.run() } catch { return Result(code: 127, out: "", err: error.localizedDescription) }
        let kill = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); kill.cancel()
        return Result(code: p.terminationStatus, out: String(decoding: d, as: UTF8.self), err: "")
    }
    func openAndroid(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { toast(nil, L("toast.sim_web_only")); return }
        if running { toast(nil, L("sim.already")); return }
        running = true
        q.async { [self] in
            guard let adb = Simulator.sdkTool("platform-tools/adb") else {
                DispatchQueue.main.async { (NSApp.delegate as? App)?.setDevice("pixel8") }
                toast(L("sim.android_title"), L("sim.android_missing"),
                      action: (L("sim.copy_cmd"), { NSPasteboard.general.clearContents(); NSPasteboard.general.setString("brew install --cask android-commandlinetools", forType: .string) }))
                running = false; return
            }
            func hasDevice() -> Bool { runTool(adb, ["devices"]).out.split(separator: "\n").dropFirst().contains { $0.hasSuffix("device") } }
            if !hasDevice() {
                guard let emu = Simulator.sdkTool("emulator/emulator"),
                      let avd = runTool(emu, ["-list-avds"]).out.split(separator: "\n").map(String.init).first(where: { !$0.isEmpty && !$0.hasPrefix("INFO") }) else {
                    fail(L("sim.f.no_avd"), details: "No Android virtual device. Create one with avdmanager, or start any device and retry"); return
                }
                toast(nil, L("sim.booting", ["name": avd]), sticky: true)
                let p = Process(); p.executableURL = URL(fileURLWithPath: emu); p.arguments = ["-avd", avd]
                p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { fail(L("sim.f.boot"), details: error.localizedDescription); return }
                _ = runTool(adb, ["wait-for-device"], timeout: 120)
                var n = 0
                while runTool(adb, ["shell", "getprop", "sys.boot_completed"]).out.trimmingCharacters(in: .whitespacesAndNewlines) != "1" && n < 60 { Thread.sleep(forTimeInterval: 2); n += 1 }
            }
            // adb shell joins its arguments and runs them through the device's sh, and the URL is page-controlled: single-quote it.
            let quoted = "'" + url.absoluteString.replacingOccurrences(of: "'", with: "'\\''") + "'"
            let r = runTool(adb, ["shell", "am", "start", "-a", "android.intent.action.VIEW", "-d", quoted])
            if r.code != 0 { fail(L("sim.f.open"), details: "adb shell am start\n\(r.out)"); return }
            // Mirror the screen in a window when Genymobile/scrcpy is installed (brew install scrcpy)
            if let sc = ["/opt/homebrew/bin/scrcpy", "/usr/local/bin/scrcpy"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
                let p = Process(); p.executableURL = URL(fileURLWithPath: sc); p.arguments = ["--no-audio"]
                p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                if (NSRunningApplication.runningApplications(withBundleIdentifier: "scrcpy").isEmpty) { try? p.run() }
            }
            toast(nil, L("sim.opened", ["name": "Android"])); running = false
        }
    }

    static func openApp() {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-a", "Simulator"]
        try? p.run(); p.waitUntilExit()
    }

    struct Dev { let udid: String, name: String, state: String, runtime: String }
    static func devices(_ json: String) -> [Dev] {
        guard let d = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], let m = d["devices"] as? [String: [[String: Any]]] else { return [] }
        var out: [Dev] = []
        for (rt, list) in m { for e in list {
            guard let u = e["udid"] as? String, let n = e["name"] as? String else { continue }
            if (e["isAvailable"] as? Bool) == false { continue }
            out.append(Dev(udid: u, name: n, state: e["state"] as? String ?? "", runtime: rt))
        } }
        return out
    }
    /// Last used, else newest runtime's newest "iPhone N Pro", else any iPhone.
    static func prefer(_ l: [Dev], last: String?) -> Dev? {
        if let x = last, let d = l.first(where: { $0.udid == x }) { return d }
        func ver(_ s: String) -> [Int] { s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) } }
        func newer(_ a: [Int], _ b: [Int]) -> Bool { for (x, y) in zip(a, b) where x != y { return x > y }; return a.count > b.count }
        func model(_ n: String) -> Int { ver(n).first ?? 0 }
        return l.sorted { a, b in
            if a.runtime != b.runtime { return newer(ver(a.runtime), ver(b.runtime)) }
            let ap = a.name.contains("Pro") && !a.name.contains("Max"), bp = b.name.contains("Pro") && !b.name.contains("Max")
            if ap != bp { return ap }
            return model(a.name) > model(b.name)
        }.first
    }
}

extension App {
    @objc func openInSimulator() {
        guard !tabs.isEmpty else { return }
        openInSimulatorTab(tab)
    }
    func openInSimulatorTab(_ t: Tab) {
        guard let u = Simulator.webURL(for: tabURL(t)) else {
            ToastCenter.show(ToastSpec(body: L("toast.sim_web_only"), id: "sim")); return
        }
        Simulator.shared.open(u)
    }
    @objc func openInAndroid() {
        guard !tabs.isEmpty, let u = Simulator.webURL(for: tabURL(tab)) else { return }
        Simulator.shared.openAndroid(u)
    }
    @objc func menuSimulator(_ s: NSMenuItem) { if let t = tabFrom(s) { openInSimulatorTab(t) } }
}
