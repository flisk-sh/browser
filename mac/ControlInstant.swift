// Commands that need no model. A wrong match is worse than no match, so anything unsure returns nil
// and the model plans it.
import Foundation

func controlInstant(_ heard: String, screen: ControlScreen?) -> ControlAction? {
  let s = stripLead(heard)
  guard !s.isEmpty else { return nil }
  if let rest = after("type", s) { return typed(rest) }
  let c = collapse(cleanTail(s)), low = c.lowercased()
  if let a = fixed[low] { return a }
  if let e = spokenElsewhere.first(where: { low.range(of: $0.0, options: .regularExpression) != nil }) { return fixed[e.1] }
  if let rest = without(newTabThen, c) { return place(rest) }                       // "open new tab, docs.new": an address makes its own tab
  if let rest = after("press", c) { return combo(rest) ?? clicking(rest, screen) }   // "press send" is the Send button
  if let rest = after("hit", c), let key = combo(rest) { return key }
  if let rest = after("tap", c) { return clicking(rest, screen) }
  // "open Google Chrome" is the app, also on a page with a link of that name. One word ("open news") can be such a link.
  if let rest = without(openVerb, c), let app = appNames[fold(rest)], controlMacApp(app) != nil { return .open(app: app) }
  if let rest = without(openVerb, c), let name = namedApp(rest) { return .open(app: appNames[fold(name)] ?? name) }
  if let rest = after("open", c), rest.contains(" "), controlMacApp(rest) != nil { return .open(app: rest) }
  if let rest = after("open", c) { return clicking(rest, screen) ?? place(rest) ?? opening(rest) }   // "open pull requests" is the link on this page when there is one
  if let rest = after("click", c) { return clicking(rest, screen) }
  if let rest = without(openVerb, c) { return clicking(rest, screen) ?? place(rest) }   // in another language only what is known, the rest is for the AI
  if let rest = without(#"^(?:натисни|клікни|нажми|кликни)\s+(?:на\s+)?"#, c) { return clicking(rest, screen) }
  return nil
}

/// The web address in "maps.google.com" or "flisk dot si", or nil when it is not one.
func controlAddress(_ s: String) -> String? { if case .openURL(let u)? = opening(s) { return u } else { return nil } }

/// The app on this Mac with that name: the whole name ("Google Chrome"), or its last words when only one app fits ("Chrome").
func controlMacApp(_ name: String) -> URL? {
  var want = fold(name)
  for tail in [" app", ".app"] where want.hasSuffix(tail) { want = String(want.dropLast(4)) }
  guard want.count > 1 else { return nil }
  let all = controlMacApps().filter { $0.standardizedFileURL != Bundle.main.bundleURL.standardizedFileURL }
  // Also the name in the person's own language, such as "Нотатки" for Notes.
  func names(_ u: URL) -> [String] { [u.lastPathComponent, FileManager.default.displayName(atPath: u.path)].map { fold($0.hasSuffix(".app") ? String($0.dropLast(4)) : $0) } }
  if let exact = all.first(where: { names($0).contains(want) }) { return exact }
  let ends = all.filter { names($0).contains { $0.hasSuffix(" " + want) } }
  return ends.count == 1 ? ends[0] : nil
}
/// Replaced by the self-test, so it does not depend on what is installed.
nonisolated(unsafe) var controlMacApps: () -> [URL] = {
  ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities", NSHomeDirectory() + "/Applications"].flatMap { dir in
    ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".app") }.map { URL(fileURLWithPath: dir).appendingPathComponent($0) }
  }
}

/// Models often leave out "https://". Only a plain domain, with or without a path, gets it: "javascript:..." and anything with a
/// sign-in part or a port stays as it is, and the gate refuses it.
func controlWebLink(_ s: String) -> String {
  s.range(of: #"^([A-Za-z0-9-]+\.)+[A-Za-z]{2,}([/?#]\S*)?$"#, options: .regularExpression) != nil ? "https://" + s : s
}

/// A complete simple command: nothing more needs to be said.
func controlIsWhole(_ heard: String) -> Bool {
  let t = collapse(cleanTail(stripLead(heard))).lowercased()
  return fixed[t] != nil || spokenElsewhere.contains { t.range(of: $0.0, options: .regularExpression) != nil }
}

// MARK: fixed phrases

private let fixed: [String: ControlAction] = {
  var m: [String: ControlAction] = [
    "scroll up": .scroll(.up), "scroll down": .scroll(.down),
    "scroll left": .scroll(.left), "scroll right": .scroll(.right),
    "go back": .press("cmd+["), "go forward": .press("cmd+]"),
    "zoom in": .press("cmd+="), "zoom out": .press("cmd+-"),
    "undo": .press("cmd+z"), "redo": .press("cmd+shift+z"),
    "paste": .press("cmd+v"), "paste it": .press("cmd+v"), "paste that": .press("cmd+v"),
    "select all": .press("cmd+a"),
  ]
  for p in ["next tab"] { m[p] = .press("ctrl+tab") }
  for p in ["previous tab", "prev tab"] { m[p] = .press("ctrl+shift+tab") }
  for p in ["new tab", "open a new tab", "open new tab"] { m[p] = .press("cmd+t") }
  for p in ["close tab", "close this tab", "close the tab", "close current tab"] { m[p] = .press("cmd+w") }
  for p in ["copy", "copy it", "copy that", "copy this", "скопіюй", "скопируй"] { m[p] = .press("cmd+c") }
  for p in ["встав", "вставити", "вставь"] { m[p] = .press("cmd+v") }
  for p in ["виділи все", "выдели все", "выдели всё"] { m[p] = .press("cmd+a") }
  for p in ["undo that", "undo it"] { m[p] = .press("cmd+z") }
  for p in ["redo that", "redo it"] { m[p] = .press("cmd+shift+z") }
  for (way, d) in [("down", ControlDirection.down), ("up", .up)] {
    for p in ["page \(way)", "scroll \(way) a bit", "scroll \(way) a little", "scroll \(way) more", "scroll \(way) again"] { m[p] = .scroll(d) }
  }
  // A bare direction is an arrow key, which moves a game; on an ordinary page the browser scrolls with it.
  for (key, words) in [("down", ["вниз"]), ("up", ["вверх", "вгору"]), ("left", ["влево", "вліво", "налево", "ліворуч"]), ("right", ["вправо", "направо", "праворуч"])] {
    for p in words + [key, "move \(key)", "swipe \(key)"] { m[p] = .press(key) }
  }
  return m
}()

// MARK: other languages, sites and the same thing said in other ways

/// "Docs New" is how a speech model may write docs.new. Only names that really are such addresses, and only in a request to open something.
func controlTidy(_ heard: String) -> String {
  let opens = #"\b(open|go to|new tab)\b|відкр|откр|перейди|вкладк"#
  guard heard.range(of: opens, options: [.regularExpression, .caseInsensitive]) != nil else { return heard }
  var t = heard.replacingOccurrences(of: #"\b(?:dax|dox|docx|docks|докс|документс)(?=(?:\s*[.,]\s*|\s+(?:dot\s+)?)(?:new|нью)\b)"#, with: "docs", options: [.regularExpression, .caseInsensitive])
  t = t.replacingOccurrences(of: #"\b(docs|sheets|slides|forms)(?:\s*[.,]\s*|\s+(?:dot\s+)?)(?:new|нью)(?=\W*$|\W+(?:in|on|у|в|and|then|та|і|и|please)\b)"#, with: "$1.new", options: [.regularExpression, .caseInsensitive])
  for name in ["Docs", "Sheets", "Slides", "Forms"] { t = t.replacingOccurrences(of: name + ".new", with: name.lowercased() + ".new") }
  return t
}

/// Commands in Ukrainian and Russian that need no AI, so they happen at once.
private let spokenElsewhere: [(String, String)] = [
  (#"^(?:прокрути|прокрутити|гортай|скроль|листай|пролистай)?\s*(?:(?:ще|трохи|трошки|еще|ещё|немного|чуть)\s+)*(?:сторінку\s+|страницу\s+)?(?:(?:ще|трохи|трошки|еще|ещё|немного|чуть)\s+)*(?:вниз|донизу|нижче|ниже)$"#, "scroll down"),
  (#"^(?:прокрути|прокрутити|гортай|скроль|листай|пролистай)?\s*(?:(?:ще|трохи|трошки|еще|ещё|немного|чуть)\s+)*(?:сторінку\s+|страницу\s+)?(?:(?:ще|трохи|трошки|еще|ещё|немного|чуть)\s+)*(?:вгору|догори|вверх|вище|выше)$"#, "scroll up"),
  (#"^(?:повернись|повернутися|вернись|іди|иди)?\s*назад$"#, "go back"), (#"^(?:іди|иди)?\s*впер[её]д$"#, "go forward"),
  (#"^(?:відкр\p{L}*|откр\p{L}*)?\s*нов\p{L}+ вкладк\p{L}+$"#, "new tab"), (#"^закр\p{L}+ (?:цю |эту )?вкладк\p{L}+$"#, "close tab"),
  (#"^(?:наступн|следующ)\p{L}+ вкладк\p{L}+$"#, "next tab"), (#"^(?:попередн|предыдущ)\p{L}+ вкладк\p{L}+$"#, "previous tab"),
]
private let openVerb = #"^(?:open|go to|відкр\p{L}+|откр\p{L}+|перейди на|зайди на|йди на)\s+"#
private let newTabThen = #"^(?:(?:open|відкр\p{L}+|откр\p{L}+)\s+)?(?:a\s+)?(?:new tab|нов\p{L}+ вкладк\p{L}+)[\s,.:]+(?:(?:and|with|then|і|й|та|и|з|с|go to|open|відкр\p{L}+|откр\p{L}+|перейди на)\s+)*"#
private func without(_ pattern: String, _ s: String) -> String? {
  guard let r = s.range(of: pattern, options: [.regularExpression, .caseInsensitive]), !r.isEmpty else { return nil }
  let rest = s[r.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " .,:;!?\"«»“”"))
  return rest.isEmpty ? nil : rest
}

/// Well-known places by the name people say. Anything else is left to the page, the Mac's apps or the AI.
private let sites: [String: String] = {
  var m: [String: String] = [:]
  func add(_ url: String, _ names: String...) { for n in names { m[n] = "https://" + url } }
  add("www.youtube.com", "youtube", "you tube", "ютуб", "ютюб", "ютьюб"); add("github.com", "github", "git hub", "гітхаб", "гитхаб")
  add("mail.google.com", "gmail", "g mail", "джимейл", "гмейл"); add("www.google.com", "google", "гугл", "ґуґл")
  add("www.google.com/maps", "google maps", "гугл мапс", "гугл мапи", "гугл карти", "гугл карты"); add("docs.google.com", "google docs", "гугл докс", "гугл документи")
  add("drive.google.com", "google drive", "гугл драйв", "гугл диск"); add("calendar.google.com", "google calendar", "гугл календар", "гугл календарь")
  add("www.wikipedia.org", "wikipedia", "вікіпедія", "вікіпедію", "википедия", "википедию"); add("www.linkedin.com", "linkedin", "linked in", "лінкедін", "линкедин")
  add("www.reddit.com", "reddit", "реддіт", "реддит"); add("www.facebook.com", "facebook", "фейсбук"); add("www.instagram.com", "instagram", "інстаграм", "инстаграм")
  add("chatgpt.com", "chatgpt", "chat gpt", "чат gpt", "чат джіпіті"); add("claude.ai", "claude ai", "клод"); add("www.netflix.com", "netflix", "нетфлікс", "нетфликс")
  return m
}()
private let appNames: [String: String] = ["хром": "Google Chrome", "гугл хром": "Google Chrome", "chrome": "Google Chrome", "сафарі": "Safari", "сафари": "Safari",
                                          "нотатки": "Notes", "заметки": "Notes", "термінал": "Terminal", "терминал": "Terminal", "телеграм": "Telegram", "слак": "Slack"]
/// Where "docs.new", "YouTube" or "ютуб" leads, or nil when it is not a place this app knows.
private func place(_ name: String) -> ControlAction? {
  if case .openURL(let u)? = opening(name) { return .openURL(u) }
  return sites[fold(name)].map { .openURL($0) }
}

/// "the Notes app", "програму Телеграм": the person said it is an app, so the rest is its name.
private func namedApp(_ s: String) -> String? {
  let t = s.replacingOccurrences(of: #"^(?:the\s+)?(?=.+\s+(?:app|application)$)|\s+(?:app|application)$|^(?:застосунок|програму|додаток|приложение|программу)\s+"#,
                                 with: "", options: [.regularExpression, .caseInsensitive])
  return t == s || t.isEmpty || t.lowercased() == "the" ? nil : t
}

// MARK: cleaning

private let leadFillers = ["please", "hey", "okay", "ok", "can you", "could you", "would you", "will you",
                           "go ahead and", "i want you to", "i would like you to", "i'd like you to", "i want to",
                           "just", "now", "and"]
private let tailFillers = [" please", " for me", " now", " thanks", " thank you"]

private func stripLead(_ text: String) -> String {
  var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
  var again = true
  while again {
    again = false
    for f in leadFillers {
      guard let r = s.range(of: f, options: [.caseInsensitive, .anchored]) else { continue }
      let rest = s[r.upperBound...]
      if let c = rest.first, c.isLetter || c.isNumber || c == "'" { continue }  // "okay" is not "ok" + "ay"
      s = String(rest).trimmingCharacters(in: CharacterSet(charactersIn: " ,\t\n"))
      again = true
      break
    }
  }
  return s
}

/// Drops trailing punctuation and filler, keeping the person's casing.
private func cleanTail(_ text: String) -> String {
  var t = text
  let punct = CharacterSet(charactersIn: ".!?,;: \t\n")
  var again = true
  while again {
    again = false
    t = t.trimmingCharacters(in: punct)
    for f in tailFillers where t.lowercased().hasSuffix(f) {
      t = String(t.dropLast(f.count)); again = true
    }
  }
  return t
}

private func collapse(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

/// The rest of `s` after a leading command word, or nil when `s` does not start with it.
private func after(_ word: String, _ s: String) -> String? {
  guard let r = s.range(of: word, options: [.caseInsensitive, .anchored]),
        let c = s[r.upperBound...].first, c.isWhitespace else { return nil }
  let rest = s[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
  return rest.isEmpty ? nil : rest
}

// MARK: type

private let joiners = [" and press", " then press", " and hit", " and click", " and open", " and send",
                       " and submit", " and enter", " and return", " and then ", " then "]

private let typingTalk: Set<String> = ["in", "into", "on", "my", "your", "the", "a", "an", "of", "it", "this", "that", "here", "there", "something", "anything"]

private func typed(_ rest: String) -> ControlAction? {
  var t = rest
  let low = " " + t.lowercased()
  if joiners.contains(where: { low.contains($0) }) { return nil }  // more than one thing
  // The speech model adds punctuation, so a second command can follow a full stop or a comma. Unsure: let the model plan it.
  if t.range(of: #"[.,;!?]\s+(and\s+|then\s+)?(press|click|open|hit|enter|send|submit|search|go|scroll)\b"#,
             options: [.regularExpression, .caseInsensitive]) != nil { return nil }
  // "type your name in the box" is an instruction, not text.
  if let first = t.lowercased().split(separator: " ").first, typingTalk.contains(String(first)) { return nil }
  if t.hasSuffix(".") && !t.hasSuffix("..") { t.removeLast() }       // the recognizer adds a full stop
  for (open, close) in [("\"", "\""), ("\u{201C}", "\u{201D}")] where t.count > 1 && t.hasPrefix(open) && t.hasSuffix(close) {
    t = String(t.dropFirst().dropLast())
  }
  return t.isEmpty ? nil : .type(text: t, into: nil)
}

// MARK: press

private let modifierNames: [String: String] = [
  "cmd": "cmd", "command": "cmd", "meta": "cmd", "\u{2318}": "cmd",
  "ctrl": "ctrl", "control": "ctrl",
  "alt": "alt", "option": "alt", "opt": "alt",
  "shift": "shift",
]
private let keyNames: [String: String] = [
  "return": "return", "enter": "return", "escape": "escape", "esc": "escape", "tab": "tab", "space": "space",
  "delete": "delete", "backspace": "delete", "up": "up", "down": "down", "left": "left", "right": "right",
  "home": "home", "end": "end",
]

private func combo(_ rest: String) -> ControlAction? {
  let spaced: String = rest.lowercased().replacingOccurrences(of: "+", with: " ")
  let skip: Set<String> = ["plus", "arrow", "key"]
  let words: [String] = spaced.split(whereSeparator: \.isWhitespace).map(String.init).filter { !skip.contains($0) }
  var mods: [String] = []
  var key: String?
  for w in words {
    if let m = modifierNames[w] { if !mods.contains(m) { mods.append(m) }; continue }
    guard key == nil else { return nil }
    if let k = keyNames[w] { key = k }
    else if w.count == 1, isPlainKey(w.first!) { key = w }
    else if w.count <= 3, w.first == "f", let n = Int(w.dropFirst()), (1...12).contains(n) { key = w }
    else { return nil }
  }
  guard let key else { return nil }
  let order = ["cmd", "ctrl", "alt", "shift"].filter { mods.contains($0) }
  return .press((order + [key]).joined(separator: "+"))
}

private func isPlainKey(_ c: Character) -> Bool {
  c.isASCII && (c.isLetter || c.isNumber || "[]=-,./;'`\\".contains(c))
}

// MARK: open

private let notFiles: Set<String> = ["app", "md", "txt", "pdf", "py", "js", "ts", "json", "doc", "docx", "xls", "xlsx",
                                     "png", "jpg", "jpeg", "gif", "zip", "dmg", "swift", "rs", "csv", "html", "css", "php", "rtf", "yml", "yaml", "mov",
                                     "mp3", "mp4", "xml", "toml", "log", "c", "h", "cpp", "go", "rb", "java", "kt", "lua"]
private let notApps: Set<String> = ["and", "then", "to", "for", "with", "in", "on", "at", "from", "my", "the", "a", "an",
                                    "new", "this", "that", "it", "also", "so", "i", "me", "up", "down", "tab", "window",
                                    "page", "link", "file", "folder", "first", "second", "third", "last", "next", "previous", "result", "results", "email",
                                    "emails", "one", "latest", "recent", "top", "message", "item", "button", "tabs"]
private let notAloneApps: Set<String> = ["settings", "preferences", "menu", "sidebar", "downloads", "history", "bookmarks",
                                         "inbox", "document", "documents", "files"]

private func opening(_ raw: String) -> ControlAction? {
  let r = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?; "))
  guard !r.isEmpty else { return nil }
  let lower = r.lowercased()
  if (lower.hasPrefix("http://") || lower.hasPrefix("https://")) && !r.contains(where: \.isWhitespace) { return .openURL(r) }
  let spoken = r.replacingOccurrences(of: " dot ", with: ".", options: .caseInsensitive).replacingOccurrences(of: " slash ", with: "/", options: .caseInsensitive)
  if spoken.range(of: #"^([A-Za-z0-9-]+\.)+[A-Za-z]{2,}(/\S*)?$"#, options: .regularExpression) != nil {
    let tld = spoken.split(separator: "/")[0].split(separator: ".").last!.lowercased()
    return notFiles.contains(tld) ? nil : .openURL("https://" + spoken)
  }
  let words = lower.split(separator: " ").map(String.init)
  guard (1...4).contains(words.count), !words.contains(where: notApps.contains),
        !(words.count == 1 && notAloneApps.contains(words[0])),
        r.range(of: #"^[\p{L}\p{N}][\p{L}\p{N} .&'+-]*$"#, options: .regularExpression) != nil else { return nil }
  return .open(app: r)
}

// MARK: click

private func fold(_ s: String) -> String {
  collapse(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil))
    .trimmingCharacters(in: CharacterSet(charactersIn: " .,:;!?\u{2026}\"'\u{201C}\u{201D}\u{2018}\u{2019}()"))
}
private func words(_ s: String) -> [String] { fold(s).split { !($0.isLetter || $0.isNumber) }.map(String.init) }

private let pointing: Set<String> = ["first", "second", "third", "fourth", "fifth", "last", "next", "previous", "prev", "this",
                                      "that", "it", "here", "there", "top", "bottom", "one"]

private func clicking(_ raw: String, _ screen: ControlScreen?) -> ControlAction? {
  guard let screen else { return nil }
  var t = raw
  for p in ["on ", "the "] where t.lowercased().hasPrefix(p) { t = String(t.dropFirst(p.count)) }
  var targets = [fold(t)]
  for suffix in [" button", " link", " tab", " icon"] where targets[0].hasSuffix(suffix) {
    targets.append(String(targets[0].dropLast(suffix.count)))
  }
  let candidates = screen.elements.filter { $0.role != "text" && !fold($0.label).isEmpty }
  for target in targets where !target.isEmpty {
    let exact = candidates.filter { fold($0.label) == target }
    if !exact.isEmpty { return exact.count == 1 ? .click(exact[0].id) : nil }
  }
  for target in targets where target.count >= 3 {
    let need = words(target)
    if need.contains(where: pointing.contains) { continue }   // "the second link" points, it does not name
    let near = candidates.filter { contains(words($0.label), need) }
    if !near.isEmpty { return near.count == 1 ? .click(near[0].id) : nil }
  }
  return nil
}

/// Whole words only: "send" is in "Send now" but not in "Resend".
private func contains(_ have: [String], _ need: [String]) -> Bool {
  guard !need.isEmpty, have.count >= need.count else { return false }
  return (0...(have.count - need.count)).contains { Array(have[$0..<($0 + need.count)]) == need }
}
