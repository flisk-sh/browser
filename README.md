# browser

A lightweight browser for simple pages and for AI agents, with an escape hatch to the system webview. Status: design only. Nothing here is built or benchmarked yet.

## Vision

One small static binary that can fetch a page, run its JavaScript, and dump it as HTML, Markdown, PNG or PDF. A tabbed UI comes after that. It is not a Chrome replacement.

## Why lightweight

- JS engine: QuickJS-ng (MIT, about 1 MB, ES2023) instead of V8 (20-40 MB or more, heavy build, unstable embedding API).
- Rendering: reuse html5ever and a CSS parser, with a small own block/inline/flex layout. No from-scratch full engine.
- Compatibility: an optional "full compat" mode hands the page to the OS webview (WKWebView, WebKitGTK).
- Discipline borrowed from vercel-labs/fx: CI budgets for startup time and binary size, MCP server, single binary.

## Honest limits

- vercel-labs/fx is a Zig terminal coding agent, not a browser. It is the methodology model (layout, docs, tests, size budget, scope discipline), not code: no fx code is used. See [PLAYBOOK.md](PLAYBOOK.md).
- QuickJS has no JIT, so it is roughly 20-50x slower than V8 on hot loops (estimate, not measured), and it has no WebAssembly. A separate runtime (wasmi or wasm3) is needed, and Wasm is interpreted.
- Not realistic soon: full CSS grid fidelity, JIT-class JS speed, video/DRM, WebGL/WebGPU, a real extension store, Chrome-level compatibility.
- The linux2wasm/unkernel sandbox is a stretch goal. unkernel is GPL-2.0, so keep it a separate add-on.

## Passkeys and profiles (mac app)
Passkeys work on every site: the app is the local passkey provider (Touch ID or login password per sign-in; keys stay in the Keychain, one store per profile), and a build signed with Apple's browser entitlement hands the same calls to WebKit's platform authenticator instead. Profiles (Option+Cmd+P) isolate cookies and logins, and "Sign in with Flisk" makes one from your account.flisk.si identity. Details and limits: ARCHITECTURE.md.

## Docs

- [PLAYBOOK.md](PLAYBOOK.md) what fx teaches us about starting
- [AGENTS.md](AGENTS.md) rules for agents
- [ARCHITECTURE.md](ARCHITECTURE.md)
- [ICE.md](ICE.md) prioritised features
- [ROADMAP.md](ROADMAP.md)
- [RESEARCH.md](RESEARCH.md) sources and what was not verified

## Dev

    bun test

## MCP server

`engine/mcp.ts` is a zero-dependency MCP server (stdio). Tools: `fetch_page` (`url`, optional `js`: `"auto"` default, `true`, `false`) and `search` (search.flisk.si, same `js`), `open_in_browser` (opens a tab in the Mac app via the `flisk-browser://` URL scheme), `browser_stats`, plus tools that drive the real app (WKWebView, so JS-rendered pages work, and far cheaper than screenshots). Every output is capped and says when it is truncated.

**JS mode.** The Bun reader never runs page JavaScript (Bun can read your files and network, so it is not a place for untrusted code). With `js: "auto"` a page with under 800 chars of text is re-read by rendering it in the app's sandboxed WKWebView through Agent Control (isolated, non-persistent tab, closed afterwards, capped at about 8 s: `BROWSER_RENDER_TIMEOUT_MS`; at most 4 renders at once, the rest queue: `BROWSER_RENDER_MAX`) and the output says `(rendered with JavaScript in the browser app)`. `js: true` forces that and fails clearly if Agent Control is off; `js: false` never renders. If Agent Control is off the static result is kept and the warning says to call `enable_agent_control`, then retry with `js:true`. The reader server on 127.0.0.1:7777 stays static: the app already falls back to WebKit for JS pages.

- Tabs: `list_tabs`, `open_tab {url | html, isolated?}` (a background tab for this agent: not in the sidebar, never takes focus; `isolated` defaults to true and gives it its own non-persistent cookie/localStorage store so parallel agents share nothing; `isolated:false` shares the logged-in profile; capped at 64, `BROWSER_AGENT_MAX_TABS`; idle tabs are reaped after 10 min, `BROWSER_AGENT_IDLE_SEC`), `close_tab`.
- Read a page: `get_dom_outline`, `accessibility_snapshot` (both take `url`: new tab, or navigate `tab`), `query_selector`, `page_text`, `get_storage` (cookies, localStorage, sessionStorage), `get_console_and_network`, `eval` (JSON, capped), `screenshot` (PNG image, only when asked).
- Act and check: `click`, `fill_form`, `key`, `wait_for`, `assert_text_or_state`, and `run_steps {tab, steps:[{do:'click'|'fill'|'wait'|'assert'|'key'|'text'|'eval', ...}]}` which runs them in one round trip, stops at the first failure and returns a compact trace.
- The app itself: `app_state` (tabs, spaces, layout, popovers and sheets open), `list_controls`, `press_control {label}` (accessibility label, returns what visibly changed), `menu {path}` (e.g. `Tools>Layout`; Quit is refused).

All page tools take `tab` (an id from `list_tabs` / `open_tab`); with an id they never fall back to the current tab. Requests on the socket run in parallel across tabs and in order within one tab, and replies carry the request id. They need Agent Control: it is off by default, and an agent turns it on by calling `enable_agent_control`, which launches the app if needed and opens `flisk-browser://agent-control?enable=1`. That URL only asks: the app shows one sheet (Allow always / Allow this session / Don't allow) and nothing is enabled without the user's click (one sheet at a time; ignored for 30 s after Don't allow). Allow always is saved and the socket then starts at launch; **Tools > Agent Control** shows and revokes it. Every other tool answers with an error that says to call `enable_agent_control` when the socket is missing. It is off by default because a local process that can reach the socket (`~/Library/Application Support/browser/control.sock`, mode 0600) can read and click inside your logged-in pages. It never reaches private windows. `BROWSER_AGENT_CONTROL=1` turns it on for one run (tests) without saving. With it off the tools answer "Agent Control is off: open the browser app, Tools > Agent Control". Smoke test: `./mcp-test.sh` (add `BROWSER_AGENT_CONTROL=1` to the app's environment, or switch it on in the menu, to exercise the page tools). Add to Claude Code: `claude mcp add browser -- bun /path/to/browser/engine/mcp.ts` (or run `claude` in this repo; `.mcp.json` is included).

## Terminal pane (cmd+J)

A shell in a pane at the bottom of the page card. Cmd+J toggles it (the shell stays alive while hidden; drag the top edge to resize, height is remembered). The Quick Panel moved to shift+cmd+J. Also in the cmd+K palette as "Terminal".

How it works: `engine/term.ts` (Bun, native pty via `Bun.spawn` `terminal`) runs your login shell. The app talks to it over the child's stdin/stdout (base64 NDJSON) and relays to xterm.js in a private WKWebView loaded from `engine/vendor/term.html`. Needs Bun with pty support (1.3+). Closing the app (or a crash/kill -9) closes the pipe, and `term.ts` then kills the shell's process group.

Security notes:
- No listening port, no WebSocket, no token. We chose the pipe design over a localhost socket on purpose: a socket is reachable from any web page (CORS does not apply to WebSockets, loopback can be port-scanned, DNS rebinding), a pipe is not.
- The terminal web view has its own configuration: non-persistent data store, no tracker rules, a single script handler (`term`) that only accepts messages from the main frame of the local page. Tab web views never see it.
- It cancels every navigation except its own local page; links printed by the shell open in a normal tab (http/https only). Output goes through `term.write`, never innerHTML; the page has a strict CSP.
- Child env drops `TERM_TOKEN`, `BENCH`, `BROWSER_DEMO`. `term.ts` never logs keystrokes or output. The shell runs as you with your normal permissions: that is the point of a terminal.
- Tests: `bun test engine/term.test.ts` (shell runs, env scrubbed, exits on stdin EOF).

Vendored third-party code: xterm.js and its fit addon in `engine/vendor/xterm/` (MIT, license and SHA256SUMS next to them; copied from a local project that pins @xterm/xterm 6.0.0 and @xterm/addon-fit 0.11.0, not downloaded from a CDN). Re-vendor manually to update.


## Parallel engine (Bun preview + WebKit)
Every http(s) navigation starts WebKit on the real URL (hidden) and, at the same time, asks the local Bun reader (127.0.0.1:7777, no cookies) for a light preview. The preview shows first, then WebKit crossfades in. stats.jsonl rows have `bun_ms`, `webkit_ms`, `ms` (= WebKit), `shown`. The page URL is fetched twice; Ask URLs, localhost, URLs with token/code/key/reset, and hosts in the `readerSkipHosts` default are never sent to the reader. Cmd+E toggles parallel / WebKit only (next navigation). BENCH=1 keeps the single-engine loader.

## Debug hook

`open --env BROWSER_DEMO=<state> mac/build/browser.app` opens a UI state at launch for screenshots: `palette`, `plus`, `tip`, `toast`, `terminal`, `layouts`, `sidechat`, `tools`, `pins`, `ports`, `connections`, `resources`, `updates`, `awake`, `device`, `simulator`, `language`, `welcome`. `BROWSER_LANG=<code>` forces an interface language; `BROWSER_FORCE_MOTION=1` ignores the macOS Reduce Motion setting so the greeting cycle can be screenshotted (with Reduce Motion on, the greeting is static by design). Popovers close when the app loses focus, so capture them within a few seconds of launch. Demo launches never write the saved layout or session. The terminal swaps the shell prompt for a plain one (zsh only; set `FLISK_TERM_FANCY_PROMPT=1` or `FLISK_TERM_RAW=1` to keep yours) because powerline glyphs need a patched font that is not shipped.
