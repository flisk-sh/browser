// Control: say it or type it, and the open page does it. This file is the contract between the parts; pure Swift, no page, no network.
// ControlTypes, ControlGate, ControlInstant, ControlLoop and ControlModel come from flisk-sh/control (Sources/TalkCore), adapted to a web page.
import Foundation

/// One thing on screen the person could act on, read from the page. Never holds the value of a password or card field.
struct ControlElement: Sendable, Equatable {
  let id: Int            // stays with the same page element until the page goes away (ControlPage.swift)
  let role: String       // short and plain: button, field, link, menu, checkbox, tab, row, text
  let label: String      // at most 60 characters, one line
  let value: String      // at most 60 characters, "" when empty; "(hidden)" for a secure field
  let secure: Bool
  let focused: Bool
  init(id: Int, role: String, label: String, value: String = "", secure: Bool = false, focused: Bool = false) {
    self.id = id; self.role = role; self.label = label; self.value = value; self.secure = secure; self.focused = focused
  }
}

/// The open page as text. This, the request and the step history are all that can leave the Mac, and only when the person chose an AI.
struct ControlScreen: Sendable, Equatable {
  let app: String               // the site's host
  let bundleID: String          // tab and document: a new page or another tab is another value
  let window: String            // the page title
  let elements: [ControlElement]
  init(app: String, bundleID: String, window: String, elements: [ControlElement]) {
    self.app = app; self.bundleID = bundleID; self.window = window; self.elements = elements
  }
  func element(_ id: Int) -> ControlElement? { elements.first { $0.id == id } }
}

enum ControlDirection: String, Sendable { case up, down, left, right }

enum ControlAction: Sendable, Equatable {
  case click(Int)
  case type(text: String, into: Int?)      // into nil: the focused field
  case press(String)                       // "return", "cmd+t", "escape"
  case scroll(ControlDirection)
  case open(app: String)                   // an open tab with that name, else a search
  case openURL(String)                     // http and https only
  case say(String)                         // an answer, shown and (if on) spoken; changes nothing
  case done(String)                        // the task is finished; the text says what happened
}

enum ControlVerdict: Sendable, Equatable {
  case allow
  case confirm(String)                     // ask the person, with this plain question
  case refuse(String)                      // never do it, and say this
}

/// One finished step, told back to the model on the next turn.
struct ControlStep: Sendable, Equatable {
  let action: ControlAction
  let result: String                // "ok" or a short plain reason it failed
  init(action: ControlAction, result: String) { self.action = action; self.result = result }
}

protocol ControlScreenReader: Sendable { func read() async throws -> ControlScreen }
/// Runs one action against the elements of the most recent read(). Throws ControlError with a plain message.
protocol ControlActionRunner: Sendable {
  /// Returns what really happened when the action alone does not tell, such as a web search instead of an app.
  func run(_ action: ControlAction, on screen: ControlScreen) async throws -> String?
}
protocol ControlPlanner: Sendable { func next(request: String, screen: ControlScreen, history: [ControlStep]) async throws -> [ControlAction] }

enum ControlEvent: Sendable, Equatable {
  case thinking, asking(ControlAction), acting(ControlAction), said(String), finished(String), failed(String), stopped
}

struct ControlError: Error, Sendable, Equatable, LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
