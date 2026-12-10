# ADR 0001: Turn on the HTML Fullscreen API in tabs

Status: accepted
Date: 2026-12-10

## Context

YouTube videos could not go full screen in the browser. The fullscreen button in the player did nothing, and double-click on the video did nothing.

Cause: WKWebView ships with the HTML Fullscreen API turned off. Unless `WKPreferences.isElementFullscreenEnabled` is set, `document.fullscreenEnabled` is `false` and `Element.requestFullscreen()` is rejected. YouTube, Vimeo, Twitch and most video players check that flag and hide or disable their fullscreen control when it is false. Embedded players in an `<iframe allowfullscreen>` are covered by the same preference.

The tab configuration is built in one place, `App.makeConfig(_:)` in `mac/Profiles.swift`. Every tab in a window (normal profile or private window) uses it.

docs/FEATURES.md already listed this as feature 22, "buildable now", with the API named.

## Decision

Set `c.preferences.isElementFullscreenEnabled = true` in `makeConfig`, behind `#available(macOS 12.3, *)` (the first macOS where the property is public). On older macOS the line is skipped and behavior is unchanged.

Only tab web views get it. The Terminal, the chat pane, the Bun preview, the Flisk sign-in window and the Agent Control helper keep the default (off): none of them show video, and the preview runs with JavaScript off.

WebKit owns the fullscreen presentation: it moves the element into its own full-screen window on a new Space, and Esc or the page's exit control returns it. The app adds no window code, menu item or setting.

## Answers to the feature checklist (AGENTS.md)

1. Layer: the macOS shell, `mac/Profiles.swift` (`makeConfig`). No policy logic involved.
2. Typed contract: the web platform's Fullscreen API (`document.fullscreenEnabled`, `requestFullscreen`, `exitFullscreen`, `fullscreenchange`). Nothing new on the app side.
3. Persists state: no.
4. Text and JSON output: none. The MCP and Agent Control surfaces are unchanged.
5. Docs and tests: this ADR, FEATURES.md row 22 marked "have", and the self-test `fullscreen-api-enabled-in-tab` (`mac/SelfTestFullscreen.swift`). It loads a local fixture and asserts `fullscreenEnabled` is true in the page and in an `allowfullscreen` iframe. It failed before the change (`false,false`).
6. Size and startup: one preference write per configuration. No measurable size or startup cost.

## Consequences

- Fullscreen works for YouTube and other video players, both on their own pages and embedded.
- Any page can request fullscreen, but only from a user gesture (a click or key press). WebKit enforces this. Esc always exits, and macOS shows the exit hint. This matches Safari, so it adds no new risk for users.
- The self-test does not actually enter fullscreen. That needs a real user gesture and would take over the screen during the run. Entering and leaving fullscreen is checked by hand: open a YouTube video, press the fullscreen button or `f`, then press Esc.

## Alternatives considered

- **Fake fullscreen by filling the browser window (hide the sidebar and toolbar, zoom the window).** This needs a user script that overrides `requestFullscreen`, app-side layout code, and handling for exit. It is more code and less correct than the platform feature. Rejected.
- **Turn it on for every WKWebView in the app.** None of the other views need it. Rejected under the smallest-change rule.
- **Make it a setting.** No one has asked for it to be off, and Safari has no such setting. Rejected (no setting for a need that does not exist yet).
