// Runs one spoken task: instant command if there is one, otherwise ask the model in short rounds.
// Every action goes through the gate. Stop by cancelling the Task that runs handle.
import Foundation

actor ControlLoop {
  private let reader: ControlScreenReader
  private let runner: ControlActionRunner
  private let brain: ControlPlanner
  private let confirm: @Sendable (String) async -> Bool
  private let onEvent: @Sendable (ControlEvent) -> Void
  private let settle: Duration

  init(reader: ControlScreenReader, runner: ControlActionRunner, brain: ControlPlanner,
              confirm: @escaping @Sendable (String) async -> Bool, onEvent: @escaping @Sendable (ControlEvent) -> Void) {
    self.init(reader: reader, runner: runner, brain: brain, confirm: confirm, onEvent: onEvent,
              settle: .milliseconds(350))
  }

  /// Same, with a chosen wait after an action that can change the screen (tests use a tiny one).
  init(reader: ControlScreenReader, runner: ControlActionRunner, brain: ControlPlanner,
              confirm: @escaping @Sendable (String) async -> Bool, onEvent: @escaping @Sendable (ControlEvent) -> Void,
              settle: Duration) {
    self.reader = reader; self.runner = runner; self.brain = brain
    self.confirm = confirm; self.onEvent = onEvent; self.settle = settle
  }

  func handle(_ heard: String) async {
    let request = heard.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !request.isEmpty else { return }
    switch await execute(request) {
    case .finished(let t): onEvent(.finished(t))
    case .failed(let t): onEvent(.failed(t))
    case .stopped: onEvent(.stopped)   // the only place that emits it, so it happens once
    }
  }

  // MARK: one task

  private enum Ending { case finished(String), failed(String), stopped }
  private enum Batch { case end(Ending), more(ControlScreen?), completed }
  private struct RunState {
    var cur: ControlScreen                 // the latest read; the runner's ids refer to this one
    var history: [ControlStep] = []
    var brainCalls = 0
    var actionCount = 0
    var last: ControlAction?
    var streak = 0
    var checkedDone = false         // asked once more after a page was opened and the model said done
    var did: String?                // what the last action really did, when the runner says so
    var dirty = false               // the screen may have changed since `cur` was read
    var tab: String?                // the tab this request is on
    var mayMove = false             // our own last step could have changed it
    /// True when the page in front is another tab and nothing of ours took us there.
    mutating func wentElsewhere(_ s: ControlScreen) -> Bool {
      let now = String(s.bundleID.prefix { $0 != "|" })
      if tab == nil || mayMove { tab = now; mayMove = false; return false }
      return tab != now
    }
  }

  private static let maxBrainCalls = 6
  private static let maxActions = 20
  private static let tooMany = "That is taking too many steps, so I stopped."
  private static let movedAway = "You moved to another tab, so I stopped."

  private func execute(_ request: String) async -> Ending {
    if Task.isCancelled { return .stopped }
    guard var screen = await freshRead() else {
      return Task.isCancelled ? .stopped : .failed("I cannot read this page.")
    }
    var st = RunState(cur: screen)
    _ = st.wentElsewhere(screen)

    if let a = controlInstant(request, screen: screen) {
      switch await runBatch([a], seen: screen, request: request, st: &st, instant: true) {
      case .end(let e): return e
      case .completed: return .finished(st.did ?? summary(a, screen))
      case .more(let s): if let s { screen = s }   // the screen moved on: let the model plan it
      }
    }

    while true {
      if Task.isCancelled { return .stopped }
      guard st.brainCalls < Self.maxBrainCalls else { return .failed(Self.tooMany) }
      st.brainCalls += 1
      onEvent(.thinking)
      let actions: [ControlAction]
      do { actions = try await brain.next(request: request, screen: screen, history: st.history) }
      catch {
        return Task.isCancelled ? .stopped : .failed((error as? ControlError)?.message ?? "I could not reach the model. Try again in a moment.")
      }
      if Task.isCancelled { return .stopped }
      if actions.isEmpty { return .failed("I did not know what to do.") }
      st.dirty = true   // time passed while the model thought
      var next: ControlScreen?
      switch await runBatch(actions, seen: screen, request: request, st: &st, instant: false) {
      case .end(let e): return e
      case .more(let s): next = s
      case .completed: break
      }
      if let next { screen = next }
      else if let s = await freshRead() {
        if st.wentElsewhere(s) { return .failed(Self.movedAway) }
        screen = s; st.cur = s
      }
      else { return Task.isCancelled ? .stopped : .failed("I lost sight of the page.") }
    }
  }

  /// Runs the actions in order. `seen` is the screen the ids were chosen from.
  private func runBatch(_ actions: [ControlAction], seen: ControlScreen, request: String, st: inout RunState, instant: Bool) async -> Batch {
    var lastSaid: String?
    var touchedMac = false
    var appMayChange = false      // an open in this batch means later steps may meet another app
    var clicked = false
    var firstInBatch = true       // only the first step still matches what the model saw
    for action in actions {
      if Task.isCancelled { return .end(.stopped) }
      switch action {
      case .say(let t):
        onEvent(.said(t)); st.history.append(ControlStep(action: action, result: "ok")); lastSaid = t; continue
      case .done(let t):
        // "Open the map and find a route": a quick model opens the map and says done. Show it the new page once.
        if appMayChange || clicked, !st.checkedDone, st.brainCalls < Self.maxBrainCalls, hasParts(request) {
          let now = appMayChange ? nil : await freshRead()   // a click counts only when it led to another page
          if appMayChange || (now != nil && now?.bundleID != seen.bundleID) {
            st.checkedDone = true
            st.history.append(ControlStep(action: action, result: (st.did ?? "The new page is open now.") + " Do what is left of the request. If nothing is left, say done."))
            return .more(nil)
          }
        }
        // The answer the person should see and hear is the said text, not a bare "Answered.".
        st.history.append(ControlStep(action: action, result: "ok")); return .end(.finished(lastSaid ?? st.did ?? t))   // never "Opened X" for a search
      default: break
      }
      touchedMac = true
      defer { firstInBatch = false; if opensApp(action) { appMayChange = true }; if case .click = action { clicked = true } }

      if st.actionCount >= Self.maxActions { return .end(.failed(Self.tooMany)) }
      // Repeating a key or a scroll is normal ("down three times"); repeating a click, typing or opening is a stuck model.
      let streak = action == st.last ? st.streak + 1 : 1
      if streak >= 3, repeatable(action) == false { return .end(.failed("I kept trying the same thing, so I stopped.")) }

      if st.dirty {
        guard let fresh = await freshRead() else { return .end(Task.isCancelled ? .stopped : .failed("I lost sight of the page.")) }
        st.dirty = false
        // Another tab that no step of ours opened means the person went there: stop, do not follow.
        if st.wentElsewhere(fresh) { return .end(.failed(Self.movedAway)) }
        if !opensApp(action) && !appMayChange {
          // The page may have moved on, or the person switched tabs, while the model thought: never act on a page the model did not see.
          let moved = fresh.bundleID != seen.bundleID
            || (firstInBatch && usesFocus(action) && !sameFocus(seen, fresh))
          if moved {
            st.history.append(ControlStep(action: action, result: "The screen changed, so I did not do this."))
            st.cur = fresh; return .more(fresh)
          }
        }
        if let id = idOf(action) {
          guard seen.element(id) != nil else {   // the model made up an id: tell it, do not guess
            st.history.append(ControlStep(action: action, result: "That item is not on the screen."))
            st.cur = fresh; return .more(fresh)
          }
          if !same(seen.element(id), fresh.element(id)) {
            st.history.append(ControlStep(action: action, result: "The screen changed, so I did not do this."))
            st.cur = fresh; return .more(fresh)
          }
        }
        st.cur = fresh
      }

      switch controlJudge(action, on: st.cur, request: request) {
      case .allow: break
      case .refuse(let why):
        st.history.append(ControlStep(action: action, result: why)); return .end(.failed(why))
      case .confirm(let question):
        onEvent(.asking(action))
        guard let yes = await ask(question) else { return .end(.stopped) }
        if !yes {
          st.history.append(ControlStep(action: action, result: "The person said no."))
          return .end(.finished("Okay. I did not do that."))
        }
        // The screen may have changed while the person thought: look again before acting.
        guard let fresh = await freshRead() else { return .end(Task.isCancelled ? .stopped : .failed("I lost sight of the page.")) }
        if Task.isCancelled { return .end(.stopped) }
        if st.wentElsewhere(fresh) { return .end(.failed(Self.movedAway)) }
        var unchanged = sameTarget(action, st.cur, fresh)
        let again = controlJudge(action, on: fresh, request: request)
        // A different question on the fresh screen means the person said yes to something else.
        if case .confirm(let q2) = again, q2 != question { unchanged = false }
        st.cur = fresh
        if !unchanged {
          st.history.append(ControlStep(action: action, result: "The screen changed, so I did not do this."))
          return .more(fresh)
        }
        if case .refuse(let why) = again {
          st.history.append(ControlStep(action: action, result: why)); return .end(.failed(why))
        }
      }

      if Task.isCancelled { return .end(.stopped) }
      onEvent(.acting(action))
      st.last = action; st.streak = streak; st.actionCount += 1
      switch action { case .type, .scroll: st.mayMove = false; default: st.mayMove = true }
      do {
        st.did = nil
        st.did = try await runner.run(action, on: st.cur)
        st.history.append(ControlStep(action: action, result: st.did ?? "ok"))
      } catch {
        if Task.isCancelled { return .end(.stopped) }
        let why = (error as? ControlError)?.message ?? "That did not work."
        st.history.append(ControlStep(action: action, result: why))
        // An instant "open x" can be a guess at an app name, so the model gets to try; other instant failures end.
        if instant, case .open = action { return .more(nil) }
        return instant ? .end(.failed(why)) : .more(nil)   // the model sees the failure and can try another way
      }
      if changesScreen(action) {
        if settle > .zero { do { try await Task.sleep(for: settle) } catch { return .end(.stopped) } }
        st.dirty = true
      } else if case .type = action {
        st.dirty = true   // focus and buttons may have changed: judge the next step on what is there now
      }
    }
    if !touchedMac, let said = lastSaid { return .end(.finished(said)) }
    return .completed
  }

  // MARK: helpers

  private func freshRead() async -> ControlScreen? { try? await reader.read() }

  /// Asks the person. Returns nil when the task is cancelled while the question is open.
  private func ask(_ question: String) async -> Bool? {
    let answer = Answer()
    let confirm = self.confirm
    return await withTaskCancellationHandler {
      await withCheckedContinuation { (c: CheckedContinuation<Bool?, Never>) in
        answer.install(c)
        answer.attach(Task { answer.finish(await confirm(question)) })
      }
    } onCancel: { answer.finish(nil) }
  }
}

// MARK: pure helpers

/// Resumes the waiting task once, from whichever comes first: the answer or the cancel.
private final class Answer: @unchecked Sendable {
  private let lock = NSLock()
  private var cont: CheckedContinuation<Bool?, Never>?
  private var task: Task<Void, Never>?
  private var done = false
  private var value: Bool?

  func install(_ c: CheckedContinuation<Bool?, Never>) {
    lock.lock()
    if done { let v = value; lock.unlock(); c.resume(returning: v) } else { cont = c; lock.unlock() }
  }
  func attach(_ t: Task<Void, Never>) {
    lock.lock(); let stop = done && value == nil; if !done { task = t }; lock.unlock()
    if stop { t.cancel() }
  }
  func finish(_ v: Bool?) {
    lock.lock()
    if done { lock.unlock(); return }
    done = true; value = v
    let c = cont, t = task; cont = nil; task = nil
    lock.unlock()
    if v == nil { t?.cancel() }   // let the question go away too
    c?.resume(returning: v)
  }
}

private func idOf(_ a: ControlAction) -> Int? {
  switch a {
  case .click(let id): return id
  case .type(_, let into): return into
  default: return nil
  }
}

private func same(_ a: ControlElement?, _ b: ControlElement?) -> Bool {
  guard let a, let b else { return false }
  return a.role == b.role && a.label == b.label
}

/// Still safe to do what was just confirmed: same tab, same document, same target and focus. Ids stay with their page
/// element, so a ticker or a counter elsewhere on the page does not undo the person's yes.
private func sameTarget(_ action: ControlAction, _ old: ControlScreen, _ new: ControlScreen) -> Bool {
  switch action {
  case .click, .type, .press:
    guard old.bundleID == new.bundleID else { return false }
    if let id = idOf(action) { return same(old.element(id), new.element(id)) }
    let a = old.elements.first { $0.focused }, b = new.elements.first { $0.focused }
    return (a == nil && b == nil) || (a?.id == b?.id && same(a, b))
  default:
    return true
  }
}

/// Goes to whatever has the focus, so it must still be the same thing. A scroll does not.
private func usesFocus(_ a: ControlAction) -> Bool {
  switch a {
  case .press, .type(_, nil): return true
  default: return false
  }
}

/// Nothing focused before and after is no change either.
private func sameFocus(_ a: ControlScreen, _ b: ControlScreen) -> Bool {
  let x = a.elements.first { $0.focused }, y = b.elements.first { $0.focused }
  return (x == nil && y == nil) || same(x, y)
}

/// More than one thing was asked, as far as the words show. A wrong yes only costs one more look.
private func hasParts(_ request: String) -> Bool {
  request.range(of: #",|\b(and|then|after|і|й|та|потім|щоб|и|потом|затем|en|dan|und|dann|et|puis|y|luego|e|poi)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
}

private func opensApp(_ a: ControlAction) -> Bool {
  switch a {
  case .open, .openURL: return true
  default: return false
  }
}

/// Keys and scrolls may repeat; the other actions repeated three times mean the model is stuck.
private func repeatable(_ a: ControlAction) -> Bool {
  switch a {
  case .press, .scroll: return true
  default: return false
  }
}

private func changesScreen(_ a: ControlAction) -> Bool {
  switch a {
  case .click, .press, .open, .openURL: return true
  default: return false
  }
}

private func summary(_ a: ControlAction, _ screen: ControlScreen) -> String {
  switch a {
  case .click(let id): return "Clicked \"\(screen.element(id)?.label ?? "it")\"."
  case .type: return "Typed it."
  case .press(let k): return "Pressed \(k)."
  case .scroll(let d): return "Scrolled \(d.rawValue)."
  case .open(let app): return "Opened \(app)."
  case .openURL(let s): return "Opened \(URLComponents(string: s)?.host ?? "the link")."
  case .say(let t), .done(let t): return t
  }
}
