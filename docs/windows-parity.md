# Windows feature parity ledger

Source: the numbered rows of `docs/FEATURES.md`. Scope and exit criteria: `docs/windows-dod.md`. Stack decisions: `docs/adr/0003-windows-engine-stack.md`.

Status: `works`, `degraded`, `n/a` (Mac app only) or `todo`.

| # | Feature | Status | Reason |
|---|---|---|---|
| 1 | Tabs | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 2 | Pinned tabs and tab groups | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 3 | Ad and tracker blocking | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 4 | Profiles (isolated cookies and logins) | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 5 | Dark mode and appearance | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 6 | Device and user-agent emulation | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 7 | Command palette (Cmd+K) | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 8 | Terminal pane | degraded | Engine terminal runs in pipe mode without a pty on Windows (see docs/windows-dod.md Terminal and docs/adr/0003-windows-engine-stack.md). |
| 9 | Find in page (Cmd+F) | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 10 | File upload picker | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 11 | JS alert, confirm, prompt dialogs | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 12 | Downloads manager | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 13 | Private window | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 14 | Print and save as PDF | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 15 | Page zoom (per site) | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 16 | Browsing history | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 17 | Bookmarks | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 18 | Address bar suggestions | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 19 | Session restore on launch | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 20 | Reader mode | works | Engine reader (fetch, extract, Markdown) must match other platforms (see docs/windows-dod.md Reader and docs/adr/0003-windows-engine-stack.md). |
| 21 | Picture-in-picture (video) | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 22 | Element fullscreen (video) | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 23 | AirPlay from web video | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 24 | Camera, microphone, location prompts | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 25 | Web context menu (copy link, open in new tab, inspect) | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 26 | Share sheet | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 27 | Spellcheck in fields | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 28 | Web Inspector (devtools) | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 29 | Default browser registration | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 30 | Handoff and Continuity | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 31 | Open in system browser fallback | n/a | Mac app pattern (`Passkeys.openInSystemBrowser`); the engine MCP opens URLs through the platform opener per docs/windows-dod.md MCP and the ADR. |
| 32 | Password manager (own store) | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 33 | Save-password prompt on login | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 34 | Address autofill (own store) | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 35 | Card autofill (own store) | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 36 | Contacts-based autofill | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 37 | Passkeys (WebAuthn) on all sites | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 38 | iCloud Keychain passwords in the app | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 39 | Apple Pay on web (ApplePaySession) | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 40 | Payment Request API | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 41 | Fallback for failed checkout | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 42 | Web push notifications | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 43 | Sync across devices | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 44 | Translate whole page | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 45 | Import from another browser | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |
| 46 | Control: say it or type it, and the open page does it | n/a | WKWebView/macOS feature in the Mac app; no engine code and no Windows app shell yet. |

## Engine components outside the numbered rows

- MCP and Agent Control (`engine/mcp.ts`, `engine/control.ts`): see docs/windows-dod.md MCP and Control, and docs/adr/0003-windows-engine-stack.md. Tools needing the Mac app report an unavailable error.
