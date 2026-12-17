import Cocoa
import WebKit

// Control's eyes and hands on the open page. The script runs in its own content world, so the page cannot see it, change it
// or answer for it. It reads what a person could act on, and acts on an element only while that element is still there with
// the same name. It needs no Accessibility permission and does not use the Agent Control socket.
// Password, card and one-time-code fields are reported as hidden and are never typed into.
// Not read: frames from other sites, closed shadow roots, and anything drawn on a canvas.

enum ControlScript {
    static let world = WKContentWorld.world(name: "control")

    /// Body for callAsyncJavaScript. Arguments: op, id, name, text, dir, base. Every op first makes sure the helpers exist.
    static let body = #"""
    var W = window.__control;
    if (!W) {
      W = window.__control = { doc: String(Math.random()).slice(2), next: base, ids: new WeakMap(), els: new Map() };
      var clean = function (s) { return String(s == null ? '' : s).replace(/\s+/g, ' ').trim().slice(0, 300); };
      var SEL = 'a[href],button,input,select,textarea,summary,[contenteditable=""],[contenteditable="true"],[contenteditable="plaintext-only"],[onclick],' +
        ['button','link','menuitem','menuitemcheckbox','menuitemradio','tab','checkbox','switch','radio','option','textbox','searchbox','combobox'].map(function (r) { return '[role="' + r + '"]'; }).join(',');
      W.secret = function (el) {
        // once a password box, always one: the "show password" eye turns it into a text box
        if (el.type === 'password') { el.__secret = true; return true; }
        if (el.__secret || /(^|\s)(cc-|one-time-code|current-password|new-password)/.test((el.getAttribute('autocomplete') || '').toLowerCase())) return true;
        if (!(el.tagName === 'TEXTAREA' || (el.tagName === 'INPUT' && !/^(button|submit|reset|image|checkbox|radio|hidden|file|range|color)$/.test((el.type || '').toLowerCase())))) return false;
        if (/^(email|search)$/i.test(el.getAttribute('type') || '')) return false;   // "enter your email to reset your password"
        // many sites mark card and code fields only by name, id or label
        var by = [el.name, el.id, el.getAttribute('aria-label'), el.getAttribute('placeholder')].concat([].map.call(el.labels || [], function (l) { return l.innerText; })).join(' ').toLowerCase().replace(/[_-]+/g, ' ');
        return /passw|passcode|\bpwd\b|\bcv[cv]2?\b|card ?num|\bcc ?num|credit ?card|one ?time ?(code|pass)|\botp\b|\b2fa\b|(verification|security|auth) ?code|\bssn\b|\biban\b|\bpin( code)?\b|private key|recovery phrase|seed phrase|api ?key|\bsecret\b|secret ?key|пароль|код підтвердження|код подтверждения|номер карт/.test(by);
      };
      W.editable = function (el) { return el.isContentEditable || el.tagName === 'TEXTAREA' || (el.tagName === 'INPUT' && W.role(el) === 'field'); };
      W.name = function (el) {
        var v = clean(el.getAttribute('aria-label')); if (v) return v;
        var by = el.getAttribute('aria-labelledby'), root = el.getRootNode();
        if (by) { v = clean(by.split(/\s+/).map(function (i) { var e = root.getElementById ? root.getElementById(i) : null; return e ? e.textContent : ''; }).join(' ')); if (v) return v; }
        if (el.labels && el.labels.length) { v = clean([].map.call(el.labels, function (l) { return l.innerText; }).join(' ')); if (v) return v; }
        if (el.tagName === 'INPUT' && /^(button|submit|reset|image)$/.test(el.type)) return clean(el.value || el.alt || el.title || el.type);
        if (/^(INPUT|SELECT|TEXTAREA)$/.test(el.tagName) || el.isContentEditable) return clean(el.getAttribute('placeholder') || el.getAttribute('aria-placeholder') || el.title || el.getAttribute('name'));
        v = clean(el.innerText); if (v) return v;
        var pic = el.querySelector('img[alt],svg title,[aria-label]');
        return clean(el.title || (pic && (pic.getAttribute('alt') || pic.getAttribute('aria-label') || pic.textContent)));
      };
      W.role = function (el) {
        var t = el.tagName, r = (el.getAttribute('role') || '').split(' ')[0], ty = (el.type || '').toLowerCase();
        if (t === 'INPUT') {
          if (/^(hidden|file|range|color)$/.test(ty)) return null;
          if (ty === 'checkbox' || ty === 'radio') return 'checkbox';
          if (!/^(button|submit|reset|image)$/.test(ty)) return 'field';
        }
        if (t === 'TEXTAREA' || (el.isContentEditable && !/^(A|BUTTON)$/.test(t))) return 'field';
        if (t === 'SELECT') return 'choice';
        if ((t === 'BUTTON' && ty === 'submit') || (t === 'INPUT' && (ty === 'submit' || ty === 'image'))) {
          var f = el.form;
          if (f && (String(f.method).toLowerCase() === 'post' || [].some.call(f.elements, W.secret))) return 'submit';
        }
        if (t === 'A' && el.hasAttribute('href') && r !== 'button' && r !== 'menuitem') {
          // only a real address is a link: "#" and javascript: run the page's own code, so they count as buttons
          return /^https?:$/.test(el.protocol) && el.getAttribute('href') !== '#' ? (r === 'tab' ? 'tab' : 'link') : 'button';
        }
        if (/^menuitem/.test(r) || r === 'option') return 'menu';
        if (r === 'tab') return 'tab';
        if (r === 'checkbox' || r === 'switch' || r === 'radio') return 'checkbox';
        if (r === 'textbox' || r === 'searchbox') return 'field';
        return 'button';
      };
      W.shown = function (el, rect) {
        if (!(rect.width > 1 && rect.height > 1)) return false;
        if (el.checkVisibility) return el.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true });
        return getComputedStyle(el).visibility !== 'hidden';
      };
      W.id = function (el) { var n = W.ids.get(el); if (!n) { n = W.next++; W.ids.set(el, n); W.els.set(n, new WeakRef(el)); } return n; };
      W.focused = function () { var a = document.activeElement; while (a && a.shadowRoot && a.shadowRoot.activeElement) a = a.shadowRoot.activeElement; return a === document.body ? null : a; };
      // the document, its open shadow roots and its same-site frames
      W.roots = function () {
        var out = [document], seen = 0;
        for (var i = 0; i < out.length && out.length < 60; i++) {
          var all = out[i].querySelectorAll('*');
          for (var j = 0; j < all.length && seen < 40000; j++, seen++) {
            if (all[j].shadowRoot) out.push(all[j].shadowRoot);
            else if (all[j].tagName === 'IFRAME') { try { if (all[j].contentDocument) out.push(all[j].contentDocument); } catch (e) {} }
          }
        }
        return out;
      };
      W.read = function () {
        var here = [], rest = [], foc = W.focused(), H = innerHeight, n = 0;
        W.roots().forEach(function (root) {
          var list = root.querySelectorAll(SEL);
          for (var i = 0; i < list.length && n < 1500; i++) {
            var el = list[i], rect = el.getBoundingClientRect(), role = W.role(el);
            if (!role || el.disabled || el.getAttribute('aria-disabled') === 'true' || el.closest('[inert]') || !W.shown(el, rect)) continue;
            var up = el.parentElement && el.parentElement.closest('a[href],button');
            if (up && !W.editable(el)) continue;   // an icon inside a button is the button
            var name = W.name(el); if (!name && role !== 'field' && role !== 'choice') continue;   // nothing to call it by, so nobody can ask for it
            n++;
            var hidden = W.secret(el), v = '';
            if (!hidden) {
              if (role === 'checkbox') v = (el.checked || el.getAttribute('aria-checked') === 'true') ? 'on' : 'off';
              else if (role === 'choice') v = (el.selectedOptions && el.selectedOptions[0] ? clean(el.selectedOptions[0].text) : '') + ' (can be: ' + Array.prototype.slice.call(el.options, 0, 12).map(function (o) { return clean(o.text) }).join(', ') + ')';
              else if (role === 'field') v = clean(el.isContentEditable ? el.innerText : el.value);
            }
            (rect.bottom > 0 && rect.top < H ? here : rest).push({ id: W.id(el), role: role, name: name, value: v.slice(0, 60), secure: hidden, focused: el === foc });
          }
        });
        var text = [], heads = document.querySelectorAll('h1,h2,h3,p,li,td,dd,blockquote');
        for (var k = 0; k < heads.length && text.length < 25; k++) {
          var b = heads[k].getBoundingClientRect();
          if (b.bottom < 0 || b.top > H || !W.shown(heads[k], b)) continue;
          var s = clean(heads[k].innerText); if (s.length > 2) text.push({ id: W.id(heads[k]), role: 'text', name: s, value: '', secure: false, focused: false });
        }
        return { doc: W.doc, next: W.next, title: clean(document.title), items: here.concat(rest).slice(0, 400).concat(text) };
      };
      W.ring = function (el) {
        var r = el.getBoundingClientRect(), d = document.createElement('div');
        d.setAttribute('aria-hidden', 'true');
        d.style.cssText = 'all:initial;position:fixed;z-index:2147483647;pointer-events:none;border:3px solid #1fa870;border-radius:10px;box-shadow:0 0 0 4px rgba(31,168,112,.25);left:' + (r.left - 6) + 'px;top:' + (r.top - 6) + 'px;width:' + (r.width + 6) + 'px;height:' + (r.height + 6) + 'px';
        (el.ownerDocument.body || el.ownerDocument.documentElement).appendChild(d);
        setTimeout(function () { d.remove(); }, 900);
      };
      W.press = function (el) {
        var r = el.getBoundingClientRect(), o = { bubbles: true, cancelable: true, composed: true, view: el.ownerDocument.defaultView, button: 0, detail: 1, clientX: r.left + r.width / 2, clientY: r.top + r.height / 2 };
        el.dispatchEvent(new PointerEvent('pointerdown', Object.assign({ pointerId: 1, pointerType: 'mouse', isPrimary: true, buttons: 1 }, o)));
        el.dispatchEvent(new MouseEvent('mousedown', Object.assign({ buttons: 1 }, o)));
        if (el.focus) el.focus({ preventScroll: true });
        el.dispatchEvent(new PointerEvent('pointerup', Object.assign({ pointerId: 1, pointerType: 'mouse', isPrimary: true }, o)));
        el.dispatchEvent(new MouseEvent('mouseup', o));
        el.click();
      };
      W.type = function (el, text, whole) {
        if (W.secret(el)) return 'secret';
        if (el.tagName === 'SELECT') {
          var want = text.trim().toLowerCase(), opts = [].filter.call(el.options, function (o) { return !o.disabled; });
          var hit = opts.filter(function (o) { return clean(o.text).toLowerCase() === want; });
          if (!hit.length) hit = opts.filter(function (o) { return clean(o.text).toLowerCase().indexOf(want) === 0; });
          if (hit.length !== 1) return 'option';
          el.value = hit[0].value; el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true }));
          return 'ok';
        }
        if (!W.editable(el) || el.readOnly) return 'field';
        var was = W.focused() === el;
        el.focus({ preventScroll: true });
        // a named one-line field is filled from scratch; longer text is added to at its end; the focused field at its caret
        if (whole && el.tagName === 'INPUT') el.select();
        else if (!was) { var sel = el.ownerDocument.getSelection(); if (el.isContentEditable) { sel.selectAllChildren(el); sel.collapseToEnd(); } else el.setSelectionRange(el.value.length, el.value.length); }
        var doc = el.ownerDocument, before = el.isContentEditable ? el.innerText : el.value;
        var done = doc.execCommand('insertText', false, text), after = el.isContentEditable ? el.innerText : el.value;
        if ((!done || after === before) && !el.isContentEditable) {
          var set = Object.getOwnPropertyDescriptor(el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype, 'value').set;
          set.call(el, el.tagName === 'INPUT' && whole ? text : before + text);
          el.dispatchEvent(new InputEvent('input', { bubbles: true, data: text, inputType: 'insertText' })); el.dispatchEvent(new Event('change', { bubbles: true }));
          after = el.value;
        }
        return after === before && text ? 'field' : 'ok';
      };
      // A game takes the arrow and says so (preventDefault). A page that does not is scrolled, as a real arrow would.
      W.arrow = function (dir) {
        var t = document.activeElement || document.body;
        if (W.editable(t) || /^(INPUT|SELECT|IFRAME|VIDEO|AUDIO)$/.test(t.tagName) || t.shadowRoot) return 'real';
        var name = 'Arrow' + dir[0].toUpperCase() + dir.slice(1), n = { left: 37, up: 38, right: 39, down: 40 }[dir];
        var o = { key: name, code: name, keyCode: n, which: n, bubbles: true, cancelable: true, composed: true };
        var free = t.dispatchEvent(new KeyboardEvent('keydown', o));
        t.dispatchEvent(new KeyboardEvent('keyup', o));
        return free ? W.scroll(dir) : 'ok';
      };
      W.scroll = function (dir) {
        var x = dir === 'left' ? -1 : dir === 'right' ? 1 : 0, y = dir === 'up' ? -1 : dir === 'down' ? 1 : 0, page = document.scrollingElement || document.documentElement;
        var can = function (e) {
          if (e !== page) { var s = getComputedStyle(e), o = x ? s.overflowX : s.overflowY; if (!/auto|scroll|overlay/.test(o)) return false; }
          var at = x ? e.scrollLeft : e.scrollTop, max = x ? e.scrollWidth - e.clientWidth : e.scrollHeight - e.clientHeight;
          return max > 1 && ((x || y) > 0 ? at < max - 1 : at > 0);
        };
        for (var e = document.elementFromPoint(innerWidth / 2, innerHeight / 2); e; e = e.parentElement) if (e !== document.body && can(e)) break;
        e = e || page;
        if (!can(e)) return 'end';
        e.scrollBy({ left: x * e.clientWidth * 0.8, top: y * (e === page ? innerHeight : e.clientHeight) * 0.8, behavior: 'instant' });
        return 'ok';
      };
    }
    if (op === 'read') return W.read();
    if (op === 'scroll') return W.scroll(dir);
    if (op === 'arrow') return W.arrow(dir);
    var el = id ? (W.els.get(id) && W.els.get(id).deref()) : W.focused();
    if (!el || !el.isConnected) return id ? 'gone' : 'focus';
    if (id && W.name(el) !== name) return 'gone';
    if (op === 'ring') { W.ring(el); return 'ok'; }
    if (id) el.scrollIntoView({ block: 'center', inline: 'nearest', behavior: 'instant' });
    W.ring(el);
    if (op === 'click') { W.press(el); return 'ok'; }
    if (op === 'type') return W.type(el, text, !!id);
    return 'op';
    """#
}

/// Reads and acts on the current tab of one window. Every call runs on the main thread.
final class ControlPage: ControlScreenReader, ControlActionRunner, @unchecked Sendable {
    private weak var app: App?
    private weak var readTab: Tab?            // the tab the last read came from: never act on another one
    private var outside: URL?                 // the Mac app this request opened
    private var opened: URL?                  // the last address this request opened, which may have led somewhere else
    private var names: [Int: String] = [:]    // the full names behind the shortened labels
    private static var nextID = 1             // ids are not reused by a later page, so an old id cannot hit a new element
    /// The other app this conversation is in, such as Chrome. Addresses open there until something is done in this window.
    private(set) var stay: URL?
    init(app: App, stay: URL? = nil) { self.app = app; self.stay = stay }

    // MARK: read

    func read() async throws -> ControlScreen { try await look() }

    @MainActor private func look() async throws -> ControlScreen {
        guard let app = app, app.tabs.indices.contains(app.cur) else { throw ControlError("There is no page open.") }
        let tab = app.tab
        for _ in 0..<40 where tab.web.isLoading { try await Task.sleep(nanoseconds: 100_000_000) }   // at most 4 s, then read what is there
        guard let r = try await call(tab.web, ["op": "read"]) as? [String: Any], let doc = r["doc"] as? String else { throw ControlError("I cannot read this page.") }
        readTab = tab; names = [:]
        ControlPage.nextID = max(ControlPage.nextID, r["next"] as? Int ?? 0)
        var items: [ControlElement] = []
        for o in r["items"] as? [[String: Any]] ?? [] {
            guard let id = o["id"] as? Int, let role = o["role"] as? String, let name = o["name"] as? String else { continue }
            names[id] = name
            let hidden = o["secure"] as? Bool ?? false
            items.append(ControlElement(id: id, role: role, label: role == "text" ? String(name.prefix(220)) : ControlPage.label(name), value: hidden ? "(hidden)" : (o["value"] as? String ?? ""),
                                        secure: hidden, focused: o["focused"] as? Bool ?? false))
        }
        return ControlScreen(app: tab.web.url?.host ?? "", bundleID: tab.id.uuidString + "|" + doc, window: r["title"] as? String ?? "", elements: items)
    }

    /// At most 60 characters. The gate asks about a name that ends in "…" because the cut part may hide a risky word, so that
    /// ending is kept for names whose full text needs a question or is itself cut. Other long names (headlines) end in "...".
    static func label(_ full: String) -> String {
        guard full.count > 60 else { return full }
        return controlLabelNeedsAsk(full) || full.count >= 300 ? full.prefix(59) + "\u{2026}" : full.prefix(57) + "..."
    }

    // MARK: act

    func run(_ action: ControlAction, on screen: ControlScreen) async throws -> String? { try await act(action) }

    @MainActor private func act(_ action: ControlAction) async throws -> String? {
        guard let app = app, let tab = readTab, app.tabs.indices.contains(app.cur), app.tab === tab else { throw ControlError("You moved to another tab, so I stopped.") }
        if let other = outside ?? stay, case .press("cmd+t") = action, ControlPage.opensLinks(other) { return "An address opens in a new tab of \(ControlPage.title(other)) by itself." }
        if outside != nil || (stay != nil && !NSApp.isActive) {   // meant for the other app, not for this page
            switch action { case .click, .type, .scroll, .press: throw ControlError("That app is outside this browser, so I can only open it or an address in it."); default: break }
        }
        switch action { case .click, .type, .scroll, .press: stay = nil; default: break }
        switch action {
        case .say, .done: break
        case .click(let id): try await page(tab, ["op": "click", "id": id, "name": names[id] ?? ""])
        case .type(let text, let into):
            app.window.makeFirstResponder(tab.web)
            try await page(tab, ["op": "type", "id": into ?? 0, "name": into.flatMap { names[$0] } ?? "", "text": text])
        case .scroll(let d): try await page(tab, ["op": "scroll", "dir": d.rawValue])
        case .press(let combo):
            if ["left", "right", "up", "down"].contains(combo) { try await arrow(combo, app, tab) } else { try press(combo, app, tab) }
        case .open(let name): if let s = controlAddress(name), let u = URL(string: s) { return try await go(u, app) } else { return try await open(name, app) }
        case .openURL(let s):
            guard let u = URL(string: s), ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { throw ControlError("That link does not work.") }
            return try await go(u, app)
        }
        return nil
    }

    /// A model that opens the same page again has to use what is on it.
    @MainActor private func go(_ u: URL, _ app: App) async throws -> String? {
        if let other = outside ?? stay, ControlPage.opensLinks(other) {   // "open Chrome and go to github.com"
            do { try await ControlPage.launch(other, u) } catch { throw ControlError("I could not open that in \(ControlPage.title(other)).") }
            return "Opened \(u.host ?? "the link") in \(ControlPage.title(other))."
        }
        func key(_ x: URL?) -> String { (x?.host ?? "") + (x?.path ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "?" + (x?.query ?? "") }
        if key(app.tab.web.url) == key(u) || opened == u { throw ControlError("That page is open already. Use what is on it.") }
        opened = u; backHere(app)
        if app.tab.web.url == nil, app.tabURL(app.tab).isEmpty { app.load(u) } else { app.addTab(url: u) }   // an empty new tab is used, not left behind
        return nil
    }

    /// The step in a few words for the panel's log, or nil when there is nothing to show.
    func words(for action: ControlAction) -> String? {
        func name(_ id: Int) -> String { ControlPage.label(names[id] ?? "") }
        switch action {
        case .click(let id): return L("control.step_click", ["name": name(id)])
        case .type(let t, let id): return L("control.step_type", ["text": t.count > 60 ? t.prefix(57) + "..." : t, "name": id.map(name) ?? L("control.step_here")])
        case .press(let k): return L("control.step_press", ["key": k])
        case .scroll: return L("control.step_scroll")
        case .open(let n): return L("control.step_open", ["name": n])
        case .openURL(let u): return L("control.step_open", ["name": URL(string: u)?.host ?? u])
        case .say, .done: return nil
        }
    }

    /// Outlines what the question on screen is about.
    @MainActor func point(at action: ControlAction) {
        guard let tab = readTab else { return }
        let id: Int
        switch action { case .click(let i): id = i; case .type(_, let i?): id = i; default: return }
        Task { _ = try? await call(tab.web, ["op": "ring", "id": id, "name": names[id] ?? ""]) }
    }

    @MainActor private func arrow(_ key: String, _ app: App, _ tab: Tab) async throws {
        app.window.makeFirstResponder(tab.web)
        // "real": the arrow belongs to a field, a video or a frame, which only a real key press reaches.
        if try await call(tab.web, ["op": "arrow", "dir": key]) as? String == "real" { return try press(key, app, tab) }
    }

    @MainActor private func page(_ tab: Tab, _ args: [String: Any]) async throws {
        switch try await call(tab.web, args) as? String {
        case "ok": return
        case "gone": throw ControlError("That is not on the page any more.")
        case "focus": throw ControlError("Click in a field first, or say which field.")
        case "secret": throw ControlError("I will not type into a password or card field.")
        case "field": throw ControlError("I cannot type there.")
        case "option": throw ControlError("That choice is not in the list.")
        case "end": throw ControlError("The page does not scroll any further that way.")
        default: throw ControlError("That did not work on this page.")
        }
    }

    /// The request goes on in a tab of this window, so the other app is no longer where clicks and addresses belong.
    @MainActor private func backHere(_ app: App) {
        if outside != nil || (stay != nil && !NSApp.isActive) { ControlPage.comeBack(app) }
        outside = nil; stay = nil
    }
    /// Brings this window to the front. Replaced by the self-test, like the two below.
    static var comeBack: (App) -> Void = { app in NSApp.activate(ignoringOtherApps: true); app.window.makeKeyAndOrderFront(nil) }
    /// Opens an app, and an address in it.
    static var launch: (URL, URL?) async throws -> Void = { app, link in
        let c = NSWorkspace.OpenConfiguration()
        if let link = link { _ = try await NSWorkspace.shared.open([link], withApplicationAt: app, configuration: c) } else { _ = try await NSWorkspace.shared.openApplication(at: app, configuration: c) }
    }
    static var opensLinks: (URL) -> Bool = { app in
        NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://flisk.si")!).contains { $0.standardizedFileURL == app.standardizedFileURL }
    }
    private static func title(_ app: URL) -> String { app.deletingPathExtension().lastPathComponent }

    /// An open tab with that name, else the app on this Mac, else a web search. Says which, because "Opened" would hide a search.
    @MainActor private func open(_ name: String, _ app: App) async throws -> String? {
        let q = name.lowercased()
        func hit(_ t: Tab) -> Bool {
            let host = URL(string: app.tabURL(t))?.host?.lowercased() ?? ""
            return t.title.lowercased().contains(q) || host.split(separator: ".").contains { $0 == q.replacingOccurrences(of: " ", with: "") }
        }
        // A tab of that site comes first, then the app of that name, and only then a tab whose title merely mentions it:
        // a search tab titled "Google Chrome - search" must not stand in for Chrome.
        func site(_ t: Tab) -> Bool { (URL(string: app.tabURL(t))?.host?.lowercased() ?? "").split(separator: ".").contains { $0 == q.replacingOccurrences(of: " ", with: "") } }
        let mac = controlMacApp(name)
        let found = app.visible.first(where: { site($0) && $0 !== app.tab }) ?? (mac == nil ? app.visible.first(where: { hit($0) && $0 !== app.tab }) : nil)
        if let t = found, let i = app.idx(t.id) { backHere(app); app.show(i); return nil }
        if let mac = mac {
            do { try await ControlPage.launch(mac, nil) } catch { throw ControlError("I could not open \(ControlPage.title(mac)).") }
            outside = mac; stay = mac
            return "Opened \(ControlPage.title(mac))."
        }
        if let other = outside ?? stay, ControlPage.opensLinks(other), let u = searchURL(name) { return try await go(u, app).map { _ in "Searched the web for \"\(name)\" in \(ControlPage.title(other))." } }
        backHere(app); app.addTab(url: searchURL(name))
        return "Searched the web for \"\(name)\"."
    }

    // MARK: keys

    private static let keys: [String: (UInt16, String)] = [
        "return": (36, "\r"), "tab": (48, "\t"), "space": (49, " "), "delete": (51, "\u{7f}"), "escape": (53, "\u{1b}"),
        "left": (123, "\u{F702}"), "right": (124, "\u{F703}"), "down": (125, "\u{F701}"), "up": (126, "\u{F700}"), "home": (115, "\u{F729}"), "end": (119, "\u{F72B}"),
    ]

    /// Browser shortcuts call the browser's own commands. Other keys go to the page as real key events.
    @MainActor private func press(_ combo: String, _ app: App, _ tab: Tab) throws {
        let web = tab.web
        func edit(_ s: Selector) { app.window.makeFirstResponder(web); NSApp.sendAction(s, to: web, from: nil) }
        switch combo {
        case "cmd+[": guard web.canGoBack else { throw ControlError("There is no page to go back to.") }; app.goBack()
        case "cmd+]": guard web.canGoForward else { throw ControlError("There is no page to go forward to.") }; app.goForward()
        case "cmd+r": app.reloadPage()
        case "cmd+t": app.newTab()
        case "cmd+w": app.closeTab()
        case "cmd+f": app.showFind()
        case "cmd+l": app.focusBar()
        case "cmd+d": app.togglePin()
        case "ctrl+tab": app.nextTab()
        case "ctrl+shift+tab": app.prevTab()
        case "cmd+=", "cmd++", "cmd+shift+=": web.pageZoom = min(web.pageZoom * 1.15, 4)
        case "cmd+-": web.pageZoom = max(web.pageZoom / 1.15, 0.4)
        case "cmd+0": web.pageZoom = 1
        case "cmd+a": edit(#selector(NSText.selectAll(_:)))
        case "cmd+c": edit(#selector(NSText.copy(_:)))
        case "cmd+v": edit(#selector(NSText.paste(_:)))
        case "cmd+x": edit(#selector(NSText.cut(_:)))
        case "cmd+z": edit(Selector(("undo:")))
        case "cmd+shift+z": edit(Selector(("redo:")))
        default:
            var parts = combo.split(separator: "+").map(String.init)
            guard let last = parts.popLast() else { throw ControlError("I do not know that key.") }
            var flags: NSEvent.ModifierFlags = []
            for m in parts {
                switch m { case "shift": flags.insert(.shift); case "alt": flags.insert(.option); default: throw ControlError("\(combo) does nothing in this browser.") }
            }
            guard let (code, chars) = ControlPage.keys[last] ?? (last.count == 1 ? (0, last) : nil) else { throw ControlError("I do not know that key.") }
            app.window.makeFirstResponder(web)
            for kind in [NSEvent.EventType.keyDown, .keyUp] {
                if let e = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: app.window.windowNumber,
                                            context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) { app.window.sendEvent(e) }
            }
        }
    }

    // MARK: page call

    /// One call into the page with a 5 second limit, so a page that hangs cannot hold Control. A click that opens the page's own
    /// dialog box answers only after the person closes it, so a late click counts as done.
    @MainActor private func call(_ web: WKWebView, _ args: [String: Any]) async throws -> Any? {
        var full: [String: Any] = ["op": "", "id": 0, "name": "", "text": "", "dir": "", "base": ControlPage.nextID]
        full.merge(args) { $1 }
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<Any?, Error>) in
            var open = true
            func end(_ r: Result<Any?, Error>) { if open { open = false; c.resume(with: r) } }
            web.callAsyncJavaScript(ControlScript.body, arguments: full, in: nil, in: ControlScript.world) { r in
                switch r {
                case .success(let v): end(.success(v))
                case .failure: end(.failure(ControlError("This page did not answer.")))
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                end(args["op"] as? String == "click" ? .success("ok") : .failure(ControlError("This page did not answer.")))
            }
        }
    }
}
