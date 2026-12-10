# ADR 0002: Address bar autocomplete, local only

Status: accepted
Date: 2026-12-10

## Context

Typing in the address bar gave no help. "yo" stayed "yo", and Return searched for it. Every other browser completes it to youtube.com and shows a list of matching pages. docs/FEATURES.md lists this as feature 18, "address bar suggestions", marked as needing history and bookmarks.

The app already keeps a visit log: `~/Library/Application Support/browser/stats.jsonl`, one JSON line per page load with `url`, `ts`, `status` and `error` (`App.record`, Browser.swift). Private windows write nothing to it. That is enough history to rank by, so autocomplete does not have to wait for a separate history store.

The rules in AGENTS.md that shape this decision: no telemetry, no startup network calls, page text is data, policy logic is pure, and smallest change.

## Decision

1. **Local sources only.** Suggestions come from the visit log and a short built-in list of well-known sites (`Autocomplete.topSites`, about 30 hosts). The list means a fresh profile still completes "yo" to youtube.com. It is static data, never fetched. Nothing the person types leaves the machine until they press Return.
2. **Inline completion.** While the person types forward with the caret at the end, the bar completes to the best host and selects the added text: "yo" becomes "yo|utube.com". Pressing Return opens it, typing on narrows it, and Delete removes it without it coming back. A full address is completed only once the typed text contains a slash ("github.com/fl" becomes "github.com/flisk-sh/browser"). The most visited host wins, and the built-in list is the fallback. Text with a space never completes, because it is a search.
3. **Dropdown list** under the bar, with up to 6 page rows plus one search row. Row 0 is always what Return does with the field as it reads now, so Return and row 0 cannot disagree. After that come history and built-in matches, ranked by where the words match (start of address > start of a part > anywhere) plus visit count, then recency. Last comes "Search for '...'" unless row 0 is already that search. Up and Down move the selection, Return opens the selected row, Esc drops the completion and closes the list, and clicking a row opens it. The list reuses the command palette's row drawing (`PaletteRow`), so it matches the app in both themes and in right-to-left languages.
4. **Pure core.** `Autocomplete.visits(fromLog:)`, `inline(_:visits:)`, `matches(_:visits:)` and `suggest(typed:field:visits:)` do no I/O and read no clock. `App` reads the log on a background queue each time the bar gets focus (a 2 MB / 7k line log is typical after weeks of use) and calls the pure functions on each keystroke.

## Answers to the feature checklist (AGENTS.md)

1. Layer: the macOS shell. `mac/Autocomplete.swift` holds the ranking (pure), the dropdown view and the App wiring. `Browser.swift` gets three properties and three delegate lines, and `Chrome.swift` gets an `onFocus` hook on `URLField`.
2. Typed contract: `Autocomplete.Visit { url, count, last }` in, `[Autocomplete.Suggestion { kind: url | history | site | search, text, url }]` out.
3. Persists state: no new state. It reads the existing visit log and writes nothing.
4. Text and JSON output: none. MCP and Agent Control are unchanged.
5. Docs and tests: this ADR, FEATURES.md row 18, two new strings in `i18n/en.json` (`url.suggest_search`, `url.suggest_ax`; other languages fall back to English until translated), and four self-tests in `mac/SelfTestAutocomplete.swift`. Three test the pure functions: log parsing, inline cases, and row composition. One types into the real bar with a fixed history and checks the completion, the list, Down, Delete and Esc.
6. Size and startup: no startup work. The log is read only when the bar is focused, off the main thread. One new Swift file and no dependencies.

## Consequences

- The visit log is shared by all profiles, and private windows read it too (they never write to it). So a suggestion can show a page visited in another profile. Safari behaves the same way for private windows. A per-profile history store (FEATURES.md item 16) would fix this, and the pure functions would not change.
- The log has no page titles, so rows show the address only.
- The log grows without bound, and parse time grows with it. Parsing is off the main thread, so a large log delays the history rows, not typing. If it becomes noticeable, cap the read to the newest N lines.

## Alternatives considered

- **Remote search suggestions** (asking a search engine for completions on each keystroke). This sends everything typed in the address bar to a server before the person decides to search, which conflicts with "no telemetry". Rejected for now. If it is ever added, it must be opt-in and only use search.flisk.si.
- **Build the history store first** (FEATURES.md item 16, SQLite). It is more code and more state, and the existing log already answers the question. Deferred until titles or per-profile history are needed.
- **NSTextField's built-in completion** (`complete:` and `control(_:textView:completions:...)`). It shows a plain system menu, has no inline completion, and takes keyboard focus away from the bar. Rejected.
- **Fuzzy matching** (the palette's `Fuzzy.score`). It matches letters in order with gaps, which is right for command names but too loose for addresses ("yo" would match any URL with a "y" somewhere before an "o"). Rejected in favor of word-start and substring matching.
