<div align="center"><a name="readme-top"></a>

[![browser: read the web, not its scripts. The Bun reader's view of a page next to the MCP guard refusing private addresses](docs/images/banner.png)](https://github.com/flisk-sh/browser)

# browser

**A lightweight browser for simple pages and AI agents**

[![Download for Mac](https://img.shields.io/badge/Mac-Download-555555?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/flisk-sh/browser/releases/latest/download/Flisk-Browser-macOS.dmg)

**[⬇ Get the app](#get-the-app)**

browser is a macOS app plus a Bun reader and a stdio MCP server, with an escape hatch to the system webview.<br/>
The native engine described under Roadmap is still planned, not built.

```sh
git clone https://github.com/flisk-sh/browser && cd browser && claude mcp add browser -- bun "$PWD/engine/mcp.ts"
```

To check the reader on your machine, run `bun engine/engine.ts`. A good run prints this, and that address then answers:

```text
bun engine on http://127.0.0.1:7777
```

**English** · [Quick start](#quick-start) · [Architecture](ARCHITECTURE.md) · [Roadmap](ROADMAP.md) · [Feedback](https://github.com/flisk-sh/browser/issues) · [Discord](https://discord.gg/qMu5Xn8Kaq) · [Sponsor](https://github.com/sponsors/flisk-sh)

<!-- SHIELD GROUP -->

[![Discord](https://img.shields.io/badge/discord-join-5865F2?labelColor=black&logo=discord&logoColor=white&style=flat-square)](https://discord.gg/qMu5Xn8Kaq)
[![Sponsor](https://img.shields.io/badge/sponsor-flisk--sh-ea4aaa?labelColor=black&logo=githubsponsors&logoColor=white&style=flat-square)](https://github.com/sponsors/flisk-sh)
[![Last commit](https://img.shields.io/github/last-commit/flisk-sh/browser?color=ff7a3d&labelColor=black&style=flat-square)](https://github.com/flisk-sh/browser/commits)
[![Stars](https://img.shields.io/github/stars/flisk-sh/browser?color=ffcb47&labelColor=black&style=flat-square)](https://github.com/flisk-sh/browser/stargazers)
[![Forks](https://img.shields.io/github/forks/flisk-sh/browser?color=8ae8ff&labelColor=black&style=flat-square)](https://github.com/flisk-sh/browser/network/members)
[![Issues](https://img.shields.io/github/issues/flisk-sh/browser?color=ff80eb&labelColor=black&style=flat-square)](https://github.com/flisk-sh/browser/issues)
[![License](https://img.shields.io/github/license/flisk-sh/browser?color=white&labelColor=black&style=flat-square)](LICENSE)

**Share browser**

[![][share-x-shield]][share-x-link]
[![][share-telegram-shield]][share-telegram-link]
[![][share-reddit-shield]][share-reddit-link]
[![][share-linkedin-shield]][share-linkedin-link]

</div>

<details>
<summary><kbd>Table of contents</kbd></summary>

- [👋🏻 Getting Started](#-getting-started)
  - [What is browser?](#what-is-browser)
  - [Prerequisites](#prerequisites)
  - [Quick start](#quick-start)
  - [Usage](#usage)
  - [Configuration](#configuration)
  - [Examples](#examples)
- [✨ Features](#-features)
  - [`Step 1` Read a page without its scripts](#step-1-read-a-page-without-its-scripts)
  - [`Step 2` Give an agent the MCP tools](#step-2-give-an-agent-the-mcp-tools)
  - [`Step 3` Keep the agent on the public web](#step-3-keep-the-agent-on-the-public-web)
- [🔐 Security model](#-security-model)
- [🔧 How it works](#-how-it-works)
- [📖 Documentation](#-documentation)
- [🛠 Troubleshooting](#-troubleshooting)
- [🗺 Roadmap](#-roadmap)
- [🤝 Contributing](#-contributing)
- [❤️ Sponsor](#️-sponsor)
- [📝 License](#-license)

<br/>

</details>

<br/>

## Get the app

| Platform | Download | Notes |
|---|---|---|
| macOS | [.dmg](https://github.com/flisk-sh/browser/releases/latest/download/Flisk-Browser-macOS.dmg) | Drag Flisk Browser into Applications, then follow First run on a Mac below. Or, with no warning: `brew tap flisk-sh/browser https://github.com/flisk-sh/browser && brew trust flisk-sh/browser && brew install --cask flisk-browser` |

The app needs macOS 14 or newer. Its light reader and agent tools also need [Bun](https://bun.sh) 1.3 or newer. This download does not update itself: download it again for a newer version.

**First run on a Mac.** The app is not signed by Apple, because we pay no fee, so the Mac stops it the first time. You do this once:

1. Open the `.dmg` and drag **Flisk Browser** into **Applications**.
2. Open Flisk Browser from Applications. The Mac says it could not verify the app. Press **Done**, not Move to Bin.
3. Open the Apple menu, **System Settings**, **Privacy & Security**, and scroll down. Press **Open Anyway** next to Flisk Browser.
4. When the warning comes back, press **Open Anyway** again, and use your password or Touch ID if asked.

No **Open Anyway** button? Open the app once more, then look again. Or skip all of this with one line in Terminal after step 1:

```sh
xattr -dr com.apple.quarantine "/Applications/Flisk Browser.app" && open "/Applications/Flisk Browser.app"
```

The Homebrew command in the table shows no warning at all.

Only download Flisk Browser from this page or GitHub Releases.

## 👋🏻 Getting Started

### What is browser?

browser is a lightweight browser for simple pages and AI agents, with an escape hatch to the system webview. Today it is a macOS app (`mac/`, Swift and WKWebView) plus a Bun reader and a stdio MCP server (`engine/`). The native engine described below is still planned. The details and limits are in Status below.

**Shipped today**

- **Mac app:** vertical sidebar tabs, command bar and palette, pinned tabs, spaces, profiles, split-view layouts, terminal pane, Control (say it or type it, and the page does it), Agent Control (opt-in).
- **Bun reader:** static fetch, strip and restyle on 127.0.0.1:7777, as the light preview.
- **MCP server:** the tools that `tools/list` returns in `engine/mcp.ts`, including page tools that drive the Mac app when Agent Control is on.
- **Interface languages:** one catalog per language in `mac/i18n/` (see `mac/i18n/README.md`).

**Status.** Checked in the source and by running `bun test`:

- **Mac app** (`mac/`): tabs, spaces, profiles, terminal pane, passkey fallback, Agent Control (opt-in) and many interface languages (most machine-translated and unreviewed, see `mac/i18n/README.md`). Released as a download, and built from source with `mac/build.sh`. The build and the Swift self-tests need macOS (`mac/build.sh`, `mac/selftest.sh`).
- **Bun reader** (`engine/engine.ts`, `engine/reader.ts`): static fetch, strip and restyle on 127.0.0.1:7777. It is the light preview in the parallel engine, and it never runs page JavaScript.
- **MCP server** (`engine/mcp.ts`): `fetch_page`, `search`, `open_in_browser`, `browser_stats`, and the page tools when Agent Control is on.
- **Terminal pane** (`engine/term.ts`, vendored xterm.js in `engine/vendor/`).
- **Tests:** `bun test` runs every engine test and passes (checked on Bun 1.4.4, Linux). Run it for the current count. The Swift self-tests need macOS (`mac/selftest.sh`). `sh mac/voice-test.sh --replay` speaks a request and checks what Control does with it, on a fake page; it needs macOS and the internet.

**Planned, not built:** the multi-process native engine (Rust core, html5ever, QuickJS-ng, own layout and PDF writer), the `browser fetch --dump html|md|png|pdf` CLI, the networking process, the OS sandbox and the CI size and startup budgets. See [ROADMAP.md](ROADMAP.md) and [ARCHITECTURE.md](ARCHITECTURE.md). `src/` holds only a stub entry point (`src/index.ts`, which prints a version).

**Vision.** Goal, not built: one small static binary (the native engine) that can fetch a page, run its JavaScript, and dump it as HTML, Markdown, PNG or PDF. The Mac app already has tabs; a tabbed UI for the native engine comes after that. It is not a Chrome replacement.

### Prerequisites

- **macOS** for the app. The build uses `swiftc` from the Xcode Command Line Tools, plus `codesign` and `PlistBuddy`, which ship with macOS.
- **Bun 1.3 or newer.** The Mac app starts the reader engine only from `~/.bun/bin/bun`. The terminal pane looks for `bun` on your `PATH` and in several other directories (`searchDirs` in `mac/Agent.swift`), and it needs Bun's pty support. Tested with Bun 1.4.4.
- **Git** is optional. `build.sh` stamps the short commit SHA into the app version and writes `local` without it.

The reader and the MCP server run on Bun alone, so they work on Linux too. Only the app needs macOS.

### Quick start

```sh
git clone https://github.com/flisk-sh/browser
cd browser
bun test                     # engine tests (Bun only)
cd mac && sh build.sh        # build the app (macOS)
open build/browser.app
```

To build from a checkout, run `cd mac`, then `sh build.sh`.

To check the reader, run `bun engine/engine.ts`. A good run prints `bun engine on http://127.0.0.1:7777`, and opening `http://127.0.0.1:7777/?url=https://example.com` shows the stripped page.

To give an AI agent the MCP tools, add the server to Claude Code with an absolute path (or run `claude` in this repo, which reads `.mcp.json`):

```sh
claude mcp add browser -- bun /absolute/path/to/browser/engine/mcp.ts
```

Page tools need Agent Control, which is off by default. Turn it on in **Tools > Agent Control**, or let the agent call `enable_agent_control`. Smoke test: `./mcp-test.sh`.

**What `build.sh` does:**

- compiles every `mac/*.swift` file with `swiftc -O` into `mac/build/browser.app/Contents/MacOS/browser`, weak-linking the Translation framework;
- runs `~/.bun/bin/bun i18n/check.ts` if Bun is installed there, to validate the language catalogs;
- copies `mac/i18n/*.json` into the bundle's `Resources/i18n`;
- writes `Info.plist` (version from `package.json`, build number from the git SHA, bundle id `si.flisk.browser`, URL schemes `flisk-browser`, `http` and `https`);
- ad hoc code-signs the app with no entitlements. Signing with a Developer ID and the passkey entitlement is covered in [Passkeys and profiles](#passkeys-and-profiles-mac-app).

A build left in `mac/build/` runs `engine/` from the checkout; a copy moved elsewhere, such as to `/Applications`, runs the one `build.sh` put in its Resources.

| [![Discord](https://img.shields.io/badge/discord-join-5865F2?labelColor=black&logo=discord&logoColor=white&style=for-the-badge)](https://discord.gg/qMu5Xn8Kaq) | Join the Flisk Discord to ask a question, get help picking a task, or talk to other people running Flisk. |
| :--- | :--- |
| [![Sponsor](https://img.shields.io/badge/sponsor-flisk--sh-ea4aaa?labelColor=black&logo=githubsponsors&logoColor=white&style=for-the-badge)](https://github.com/sponsors/flisk-sh) | Sponsors pay for the work behind Flisk: releases, the demo that must always run, and answers to your issues. |

> [!IMPORTANT]
>
> **Star us** to follow the work as it lands ⭐️

[![Star browser on GitHub](docs/images/star.png)](https://github.com/flisk-sh/browser/stargazers)

<sub>The reader and terminal panels in the images above and below are real captures of this repo's engine reading a local test page on 127.0.0.1:7801. The headline text, cursor badges and the Fork and Star buttons are illustration, not live GitHub buttons.</sub>

<details>
  <summary><kbd>Star History</kbd></summary>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=flisk-sh%2Fbrowser&theme=dark&type=Date">
    <img width="100%" src="https://api.star-history.com/svg?repos=flisk-sh%2Fbrowser&type=Date">
  </picture>
</details>

### Usage

**MCP server.** `engine/mcp.ts` is a zero-dependency MCP server (stdio). Tools: `fetch_page` (`url`, optional `js`: `"auto"` default, `true`, `false`) and `search` (search.flisk.si, same `js`), `open_in_browser` (opens a tab in the Mac app via the `flisk-browser://` URL scheme), `browser_stats`, plus tools that drive the real app (WKWebView, so JS-rendered pages work, and far cheaper than screenshots). Every output is capped and says when it is truncated.

Send one JSON-RPC 2.0 request per line. The server returns `-32700` for malformed JSON, `-32600` for invalid requests or unsupported batches and `-32602` for missing `tools/call` params, unknown tools or invalid argument names, types or enum values. For `js` on `fetch_page` and `search`, use the string `"auto"` or a JSON boolean. A request `id` must be a string or number. Tool failures such as Agent Control being off still return `result.isError`.

<details>
<summary><kbd>Page and app tools</kbd></summary>

- Tabs: `list_tabs`, `open_tab {url | html, isolated?}` (a background tab for this agent: not in the sidebar, never takes focus; `isolated` defaults to true and gives it its own non-persistent cookie/localStorage store so parallel agents share nothing; `isolated:false` shares the logged-in profile; capped at 64, `BROWSER_AGENT_MAX_TABS`; idle tabs are reaped after 10 min, `BROWSER_AGENT_IDLE_SEC`), `close_tab`.
- Read a page: `get_dom_outline`, `accessibility_snapshot` (both take `url`: new tab, or navigate `tab`), `query_selector`, `page_text`, `get_storage` (cookies, localStorage, sessionStorage), `get_console_and_network`, `eval` (JSON, capped), `screenshot` (PNG image, only when asked).
- Act and check: `click`, `click_pin {index, shift?, cmd?, key?}` (a real mouse click on pinned tile `index`, 0-based, with shift or cmd held, or Delete; a plain click opens the tab), `fill_form`, `key`, `wait_for`, `assert_text_or_state`, and `run_steps {tab, steps:[{do:'click'|'fill'|'wait'|'assert'|'key'|'text'|'eval', ...}]}` which runs them in one round trip, stops at the first failure and returns a compact trace.
- The app itself: `app_state` (tabs, spaces, layout, popovers and sheets open), `list_controls`, `select_pins {from,to,delete}` (pinned grid shift-select), `press_control {label}` (accessibility label, returns what visibly changed), `menu {path}` (e.g. `Tools>Layout`; Quit is refused).

#### MCP tool reference

| Tool | Purpose |
| --- | --- |
| `fetch_page` | Read a web page as Markdown, preserving ordered list numbering, nesting and descriptive image alt text, and omitting decorative images. |
| `search` | Search the web and return Markdown results. |
| `open_in_browser` | Open a URL or a search in the Mac app. |
| `browser_stats` | Read local page-load statistics. |
| `enable_agent_control` | Ask the user to enable app control. |
| `list_tabs` | List open tabs. |
| `get_dom_outline` | Read the page's DOM outline. |
| `query_selector` | Find page elements by selector. |
| `click` | Click an element on the page. |
| `fill_form` | Fill fields on the page. |
| `wait_for` | Wait for a page condition. |
| `get_console_and_network` | Read captured console and network events. |
| `assert_text_or_state` | Check a text or page state expectation. |
| `accessibility_snapshot` | Read a page's accessibility information. |
| `open_tab` | Open a webpage or HTML in an app tab. |
| `close_tab` | Close a tab by ID. |
| `page_text` | Read page text. |
| `eval` | Evaluate JavaScript in a tab. |
| `get_storage` | Inspect storage for a page. |
| `screenshot` | Capture the current page as a PNG. |
| `key` | Send a key to a tab. |
| `run_steps` | Run a series of page actions and checks. |
| `app_state` | Read app layout and visible UI state. |
| `list_controls` | List app controls. |
| `press_control` | Activate an app control by label. |
| `select_pins` | Select pinned tabs in the grid. |
| `click_pin` | Click a tile in the pinned grid. |
| `click_row` | Click a zero-based sidebar tab row with `index`. Set `shift: true` to select a range, or `key: "delete"` to close the marked rows. Returns the marked row indices. |
| `context_menu` | Return menu item titles for a zero-based `index`. Set `kind` to `"pin"` (default) or `"row"`. Supply `press` with an item title to activate it. |
| `menu` | Choose an app menu item by path. |

</details>

All page tools take `tab` (an id from `list_tabs` / `open_tab`); with an id they never fall back to the current tab. Requests on the socket run in parallel across tabs and in order within one tab, and replies carry the request id.

**Agent Control.** The page tools need it. It is off by default, and an agent turns it on by calling `enable_agent_control`, which launches the app if needed and opens `flisk-browser://agent-control?enable=1`. That URL only asks: the app shows one sheet (Allow always / Allow this session / Don't allow) and nothing is enabled without the user's click (one sheet at a time; ignored for 30 s after Don't allow). Allow always is saved and the socket then starts at launch; **Tools > Agent Control** shows and revokes it. Every other tool answers with an error that says to call `enable_agent_control` when the socket is missing. It is off by default because a local process that can reach the socket (`~/Library/Application Support/browser/control.sock`, mode 0600) can read and click inside your logged-in pages. It never reaches private windows. `BROWSER_AGENT_CONTROL=1` turns it on for one run (tests) without saving. With it off the tools answer "Agent Control is off: open the browser app, Tools > Agent Control". Smoke test: `./mcp-test.sh` (add `BROWSER_AGENT_CONTROL=1` to the app's environment, or switch it on in the menu, to exercise the page tools).

**JS mode.** The Bun reader never runs page JavaScript (Bun can read your files and network, so it is not a place for untrusted code). With `js: "auto"` a page with under 800 characters of text is re-read by rendering it in the app's sandboxed WKWebView through Agent Control (isolated, non-persistent tab, closed afterwards). The text count only includes text inside `p`, `li`, `h1` to `h4`, `td`, `pre`, `blockquote` and `a` elements, so text in `div` or `span` counts as 0. Opening the tab can take up to 20 s. After the page loads, the settle and network-idle waits share `BROWSER_RENDER_TIMEOUT_MS` (8 s default). At most 4 renders run at once (`BROWSER_RENDER_MAX`), the rest queue, and the output says `(rendered with JavaScript in the browser app)`. `js: true` forces that and fails clearly if Agent Control is off; `js: false` never renders. If Agent Control is off the static result is kept and the warning says to call `enable_agent_control`, then retry with `js:true`. The reader server on 127.0.0.1:7777 stays static: the app already falls back to WebKit for JS pages.

**Terminal pane (cmd+J).** A shell in a pane at the bottom of the page card. Cmd+J toggles it (the shell stays alive while hidden; drag the top edge to resize, height is remembered). The Quick Panel moved to shift+cmd+J. Also in the cmd+K palette as "Terminal".

How it works: `engine/term.ts` (Bun, native pty via `Bun.spawn` `terminal`) runs your login shell. The app talks to it over the child's stdin/stdout (base64 NDJSON) and relays to xterm.js in a private WKWebView loaded from `engine/vendor/term.html`. Needs Bun with pty support (1.3+). Closing the app (or a crash/kill -9) closes the pipe, and `term.ts` then kills the shell's process group.

**Parallel engine (Bun preview + WebKit).** Every http(s) navigation starts WebKit on the real URL (hidden) and, at the same time, asks the local Bun reader (127.0.0.1:7777, no cookies) for a light preview. The preview shows first, then WebKit crossfades in. stats.jsonl rows have `bun_ms`, `webkit_ms`, `ms` (= WebKit), `shown`. The page URL is fetched twice. Ask URLs, localhost and `.local` hosts, and URLs with a `token`, `code`, `key` or `reset` parameter or path are never sent to the reader. Hosts in the `readerSkipHosts` user default are skipped too; that default is empty unless set, and the app has no built-in list. The menu item is "Toggle Auto (Bun reader) / WebKit only" (Cmd+E). It switches parallel / WebKit only from the next navigation; stats.jsonl and the toast call the parallel mode "parallel". `BENCH=1` keeps the single-engine loader.

**Debug hook.** `open --env BROWSER_DEMO=<state> mac/build/browser.app` opens a UI state at launch for screenshots: `palette`, `plus`, `tip`, `toast`, `terminal`, `layouts`, `sidechat`, `tools`, `pins`, `ports`, `connections`, `resources`, `updates`, `awake`, `device`, `simulator`, `language`, `welcome`. Popovers close when the app loses focus, so capture them within a few seconds of launch. Demo launches never write the saved layout or session. The terminal swaps the shell prompt for a plain one (zsh only) because powerline glyphs need a patched font that is not shipped.

#### Fix in Flisk Code

Select text on a page and a small box offers **Fix in Flisk Code**, **Ask agent to fix** and **Copy**. The Annotate bar has the Fix in Flisk Code button too. It opens `flisk-code://new?q=...` with the page address (no query or fragment), the highlighted text, the text around it, the element and the page title. Page text is quoted and labelled as data, and Flisk Code only puts it in the message box, so you read it and send it. The box does not appear in text fields. Without a Flisk Code that opens these links, the prompt is copied instead.

#### Control: say it or type it

Press the sound wave button in the toolbar, or press `Control+Option+Space` once (add `Command` if your Mac switches keyboard language with those keys), and talk. Nothing to hold: it starts when you pause, and listens on, also while it works or asks, until you press again, press Esc, say "stop", type, or leave the window. Say something new and it does that instead. After "open Google Chrome" it goes on in Chrome: it keeps listening there for requests, and addresses open there. In any other app the microphone is off. It remembers the last few requests while the panel is open. It works on the page you have open, with no extension, no second app and no Accessibility permission.

- **Simple commands need no AI to plan them, and typed ones send nothing:** "scroll down", "click Archive", "open pull requests" (a link on the page, an open tab, or a search), "open github.com", "go back", "new tab", "type hello", "press escape", "left" or "down" (arrow keys, which move a game).
- **Anything else uses Flisk's free AI**, with no key and no sign-in, up to a daily limit for each person and for everybody. The gear in the panel changes it: a free Flisk key for more requests, the Claude Code you are signed in to on this Mac (no key, your own plan), Claude with an API key, a model in Ollama on this Mac, or no AI at all. Your words, the page's visible controls and a little of its text are sent to that AI. Flisk's free AI can pass them to outside providers of free models, so for private pages type, and use Ollama.
- **It asks first** before it sends, posts, buys, deletes, submits a form, or presses a button you did not name. `Escape` stops it.
- **It never reads or types into** fields it can tell are for passwords, cards or one-time codes, from their type or their name. A site can label one in a way it misses. In a private window it never listens and never uses an AI.
- **This Mac hears first**, with no key and no macOS Dictation. A small speech model ([tinyasr](https://github.com/dkaraush/tinyasr)) turns your voice into words on the Mac; it downloads from Flisk when you first open Control (about 35 MB), and building it needs [Rust](https://rustup.rs). Until it is there, and for languages it does not have, this Mac sends only the speech to Flisk, which turns it into words and does not keep the sound ([ADR 0005](docs/adr/0005-ai-through-flisk-inference-and-this-mac-hears-first.md)). Choose your language under "I speak" in the gear menu. The microphone icon is red while it listens. Words take about one to three seconds after you stop talking, sometimes more. There is a daily limit for each person and for everybody. Typing always works and sends no sound.

It cannot see inside frames from other sites, or things drawn on a canvas. The same idea for every other Mac app is [Flisk Control](https://github.com/flisk-sh/control).

### Configuration

| Setting | Default | What it changes |
| --- | --- | --- |
| `PORT` | `7777` | Port of the Bun reader (`engine/engine.ts`), bound to 127.0.0.1. |
| `BROWSER_ALLOW_PRIVATE_FETCH=1` | off | Turns off the private-address check of `fetch_page` and `search` for one run. |
| `BROWSER_RENDER_TIMEOUT_MS` | `8000` | Shared limit for the settle and network-idle waits of a JS render. |
| `BROWSER_RENDER_MAX` | `4` | Renders that run at once. The rest queue. |
| `BROWSER_AGENT_MAX_TABS` | `64` | Cap on background tabs opened by agents. |
| `BROWSER_AGENT_IDLE_SEC` | `600` | Idle agent tabs are reaped after this many seconds (10 min). |
| `BROWSER_CONTROL_OLLAMA_PORT` | `11434` | Port of the Ollama on this Mac that Control uses when you chose Ollama. |
| `BROWSER_AGENT_CONTROL=1` | off | Turns Agent Control on for one run (tests) without saving. |
| `BROWSER_DEMO=<state>` | unset | Opens a UI state at launch for screenshots (see Debug hook). |
| `BROWSER_LANG=<code>` | system language | Forces an interface language. |
| `BROWSER_FORCE_MOTION=1` | off | Ignores the macOS Reduce Motion setting so the greeting cycle can be screenshotted. With Reduce Motion on, the greeting is static by design. |
| `FLISK_TERM_FANCY_PROMPT=1` or `FLISK_TERM_RAW=1` | off | Keeps your own zsh prompt in the terminal pane instead of a plain one. |
| `BENCH=1` | off | Keeps the single-engine loader instead of the parallel engine. |
| `readerSkipHosts` | empty | User default: hosts that are never sent to the Bun reader. |
| `SIGN_ID`, `PROFILE`, `TEAM_ID` | unset | Build-time: all three together make `build.sh` add the passkey entitlement. |
| `MCP_TEST_URL`, `MCP_TEST_GAP`, `MCP_TEST_WAIT` | `https://example.com`, `4`, `25` | `mcp-test.sh`: page to open, and the pauses in seconds. |

#### Passkeys and profiles (mac app)

Passkeys on every site need an Apple entitlement this build does not have yet; until then a failed passkey prompt offers "Sign in with system browser". Profiles (Option+Cmd+P) isolate cookies and logins, and "Sign in with Flisk" makes one from your account.flisk.si identity. Details and limits are in [ARCHITECTURE.md](ARCHITECTURE.md).

Signing for passkeys: `build.sh` adds the restricted entitlement only when `SIGN_ID` (a Developer ID Application identity), `PROFILE` (a `.provisionprofile` that carries the entitlement) and `TEAM_ID` are all set. Template: `mac/browser.entitlements`.

#### Import from another browser

In a regular macOS window, choose **Import from Another Browser…** from the **Tab** menu or the profile menu. Bookmarks and tabs are added as sidebar folders. An imported tab loads when you first select it.

| Browser | Bookmarks and tabs | Optional imports |
| --- | --- | --- |
| Arc | Favorites and pinned sidebar tabs | Sign-ins and saved passwords |
| Chrome | Bookmarks | Sign-ins, saved passwords, and compatible extensions |
| Dia | Bookmarks, plus open and pinned tabs when Dia is running | Sign-ins, saved passwords, and compatible extensions |
| Safari | Bookmarks | None |

Sign-ins, saved passwords, and extensions are copied only when you select their options. Sign-ins always go into a new profile. Imported passwords are protected by the macOS Keychain and offered on the matching HTTPS site, including in private windows. Autofill is unavailable while Agent Control is on. Extension import requires macOS 15.4 or later. Browsing history is excluded.

macOS may ask for file or Keychain access, or for permission to get tabs from Dia. Each bookmark or tab input is limited to 20 MB and 5,000 links before inputs are combined. Nested bookmark and sidebar folders are read up to 32 levels deep.

### Examples

Read a page as Markdown, through the MCP server (`js` is optional):

```json
{"method":"tools/call","params":{"name":"fetch_page","arguments":{"url":"https://example.com","js":"auto"}}}
```

Add the server to Claude Code, then ask for a page in the chat:

```sh
claude mcp add browser -- bun /absolute/path/to/browser/engine/mcp.ts
```

Start the reader alone and open a page through it:

```sh
bun engine/engine.ts
# then open http://127.0.0.1:7777/?url=https://example.com
```

## ✨ Features

<div align="center">

### Small enough to read, strict enough to trust

Pages are fetched as text, and the agent only reaches what you let it reach.

</div>

<table>
  <tr>
    <td width="50%" valign="top">
      <b>📄 Reader</b><br/>
      Fetches a page, strips it and restyles it on 127.0.0.1. It never runs page JavaScript.
    </td>
    <td width="50%" valign="top">
      <b>🔌 MCP server</b><br/>
      The MCP tools over stdio. Every output is capped and says when it is truncated.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <b>🖥 Mac app</b><br/>
      Sidebar tabs, spaces, profiles, split views, a terminal pane and many interface languages.
    </td>
    <td width="50%" valign="top">
      <b>🔒 Agent Control is opt-in</b><br/>
      Page tools stay off until you click Allow in the app.
    </td>
  </tr>
</table>

### `Step 1` Read a page without its scripts

Start the reader and give it a URL. It drops scripts, styles, navigation and forms, and keeps headings, paragraphs, lists and links. Here it reads a plain local test page, served on 127.0.0.1:7801, through `bun engine/engine.ts`. The image shows the reader's own output for that page, captured from a running reader and cropped into the card.

![feature-1: The Bun reader's output for a local test page, with headings, paragraphs, a list, a numbered list and a link, and none of the page's navigation, footer or scripts](docs/images/feature-1.png)

<div align="right">

[![][back-to-top]](#readme-top)

</div>

### `Step 2` Give an agent the MCP tools

<a href="https://mcps.flisk.si/#flisk-browser"><img width="380" height="200" src="https://mcps.flisk.si/card/flisk-browser.svg" alt="Flisk Browser MCP server"></a>

Add `engine/mcp.ts` as an MCP server. `fetch_page` returns the page as Markdown, capped in size. The server lists its tools, then `fetch_page` returns the page. The test page is on 127.0.0.1, so this run sets `BROWSER_ALLOW_PRIVATE_FETCH=1`, as the first line of the capture shows. Without it you get the refusal in Step 3. A public page needs no flag. Output for the same page as Step 1:

![feature-2: Terminal output: the MCP server lists its tools and, with the private-fetch flag set fetch_page returns the local page as Markdown](docs/images/feature-2.png)

For pages that need JavaScript, `js: "auto"` re-reads thin pages in the app's sandboxed WKWebView. See Usage for the details.

<div align="right">

[![][back-to-top]](#readme-top)

</div>

### `Step 3` Keep the agent on the public web

`fetch_page` and `search` refuse addresses an agent should not reach, and the reader refuses requests that did not come from the app.

![feature-3: Terminal output: without the flag, fetch_page refuses the loopback and cloud metadata addresses, and the reader answers 403 to a request with a foreign Origin or Host](docs/images/feature-3.png)

<div align="right">

[![][back-to-top]](#readme-top)

</div>

## 🔐 Security model

- **Private addresses are refused.** `fetch_page` and `search` refuse URLs an agent should not reach: hosts that are or resolve to loopback, private (RFC1918), link-local or cloud metadata (169.254.169.254), CGNAT, multicast or unspecified addresses (IPv4, IPv6 and IPv4-mapped), and names ending `.local`, `.internal` or `.localhost`. The check runs before the request and on each of up to 5 redirect hops, and the error names `BROWSER_ALLOW_PRIVATE_FETCH=1`, which turns it off for one run. The app's own reader and the browser are not affected.
- **Reader answers only the app.** The reader on 127.0.0.1:7777 refuses foreign Host headers, Origin-carrying requests and cross-site fetches. Its output is inert markup: no script, no framing, no outside connections except images.
- **Control treats the page as data.** Page text can reach the AI you chose, but a plain-code check (`mac/ControlGate.swift`) judges every step it plans, and risky or unexpected steps wait for your yes. Control does not use the Agent Control socket, and its page script runs where the page cannot see it. Keys are kept in `~/.flisk-control/` (mode 0600), shared with the Flisk Control app. With a Flisk key, a key of another service moves to Flisk, which keeps it and passes the requests on.
- **Agent Control is opt-in.** A local process that can reach `~/Library/Application Support/browser/control.sock` (mode 0600) can read and click inside your logged-in pages, so it is off by default, needs one click in the app, and never reaches private windows.
- **JS rendering is isolated.** The Bun reader never runs page JavaScript. Thin pages are rendered in an isolated, non-persistent WKWebView tab that is closed afterwards.
- **Terminal pane.**
  - No listening port, no WebSocket, no token. We chose the pipe design over a localhost socket on purpose: a socket is reachable from any web page (CORS does not apply to WebSockets, loopback can be port-scanned, DNS rebinding), a pipe is not.
  - The terminal web view has its own configuration: non-persistent data store, no tracker rules, a single script handler (`term`) that only accepts messages from the main frame of the local page. Tab web views never see it.
  - It cancels every navigation except its own local page; links printed by the shell open in a normal tab (http/https only). Output goes through `term.write`, never innerHTML; the page has a strict CSP.
  - Child env drops `TERM_TOKEN`, `BENCH`, `BROWSER_DEMO`. `term.ts` never logs keystrokes or output. The shell runs as you with your normal permissions: that is the point of a terminal.
  - Tests: `bun test engine/term.test.ts` (shell runs, env scrubbed, exits on stdin EOF).
- **Vendored code.** xterm.js and its fit addon in `engine/vendor/xterm/` (MIT, license and SHA256SUMS next to them; pinned at @xterm/xterm 6.0.0 and @xterm/addon-fit 0.11.0, checked in and verified by SHA256SUMS, never loaded from a CDN). One local patch: in `xterm.js` the escape-sequence `PAYLOAD_LIMIT` is `2e5` instead of the upstream `1e7`, which caps the size of a single control-string payload the terminal pane will buffer; `xterm.css` and `addon-fit.js` are byte-identical to upstream. `xterm.css` also carries code derived from VS Code (MIT, Copyright (c) Microsoft Corporation). Re-vendor manually to update, and re-apply the patch.
- **Reporting.** How to report a vulnerability, and the full security model, are in [SECURITY.md](SECURITY.md).

<div align="right">

[![][back-to-top]](#readme-top)

</div>

## 🔧 How it works

**Why lightweight**

- JS engine: QuickJS-ng (MIT, about 1 MB, ES2023) instead of V8 (20-40 MB or more, heavy build, unstable embedding API). Sizes are from memory, unverified; see [RESEARCH.md](RESEARCH.md).
- Rendering: reuse html5ever and a CSS parser, with a small own block/inline/flex layout. No from-scratch full engine.
- Compatibility: an optional "full compat" mode hands the page to the OS webview (WKWebView, WebKitGTK).
- Discipline borrowed from vercel-labs/fx: planned CI budgets for startup time and binary size (see [ROADMAP.md](ROADMAP.md)), MCP server, single binary.

**Honest limits**

- vercel-labs/fx is a Zig terminal coding agent, not a browser. It is the methodology model (layout, docs, tests, size budget, scope discipline), not code: no fx code is used. See [PLAYBOOK.md](PLAYBOOK.md).
- QuickJS has no JIT, so it is roughly 20-50x slower than V8 on hot loops (estimate, not measured), and it has no WebAssembly. A separate runtime (wasmi or wasm3) is needed, and Wasm is interpreted.
- Not realistic soon: full CSS grid fidelity, JIT-class JS speed, video/DRM, WebGL/WebGPU, a real extension store, Chrome-level compatibility.
- The unkernel Wasm sandbox is a stretch goal. unkernel is GPL-2.0, so keep it a separate add-on.

## Passkeys and profiles (mac app)
Passkeys work on every site: the app is the local passkey provider (Touch ID or login password per sign-in; keys stay in the Keychain, one store per profile), and a build signed with Apple's browser entitlement hands the same calls to WebKit's platform authenticator instead. A passkey must be created in this browser before it can sign in — passkeys that live in iCloud Keychain are not visible to it. Profiles (Option+Cmd+P) isolate cookies and logins, and "Sign in with Flisk" makes one from your account.flisk.si identity. Details and limits: ARCHITECTURE.md.

<div align="right">

[![][back-to-top]](#readme-top)

</div>

## 📖 Documentation

- [PLAYBOOK.md](PLAYBOOK.md): what fx teaches us about starting.
- [AGENTS.md](AGENTS.md): rules for agents.
- [ARCHITECTURE.md](ARCHITECTURE.md): the planned native engine and the shipped parts.
- [ICE.md](ICE.md): prioritised features.
- [ROADMAP.md](ROADMAP.md): phases and budgets.
- [UI.md](UI.md): UI direction.
- [BENCH.md](BENCH.md): load-time benchmark.
- [RESEARCH.md](RESEARCH.md): sources and what was not verified.
- [CONTRIBUTING.md](CONTRIBUTING.md): how to change the code.
- [SECURITY.md](SECURITY.md): how to report a vulnerability, and the security model.

## 🛠 Troubleshooting

| What you see | Why, and what to do |
| --- | --- |
| `Agent Control is off: open the browser app, Tools > Agent Control` | Page tools need Agent Control. Turn it on in **Tools > Agent Control**, or call `enable_agent_control` and click Allow in the app. |
| `refusing to fetch <url>: <host> is a loopback address. Set BROWSER_ALLOW_PRIVATE_FETCH=1 ...` | `fetch_page` and `search` refuse private addresses. Set `BROWSER_ALLOW_PRIVATE_FETCH=1` for one run if you mean it. |
| The reader answers `403` with `Refused: this reader only answers the browser app on this computer.` | The request had a foreign Host header, an Origin header or a cross-site fetch. Use the reader from the app, or with plain `curl` on 127.0.0.1. |
| `That is not a web address. Give the whole address, starting with https://` | Pass the full URL: `/?url=https://example.com`. |
| `The reader only opens http:// and https:// addresses` | Other schemes such as `ftp://` are not read. |
| `This is the browser reader. Ask it for a page with ?url=` | The reader needs a `url` query parameter. |
| A page comes back nearly empty | It needs JavaScript. Use `js: "auto"` or `js: true` with Agent Control on. |

- Tabs: `list_tabs`, `open_tab {url | html, isolated?}` (a background tab for this agent: not in the sidebar, never takes focus; `isolated` defaults to true and gives it its own non-persistent cookie/localStorage store so parallel agents share nothing; `isolated:false` shares the logged-in profile; capped at 64, `BROWSER_AGENT_MAX_TABS`; idle tabs are reaped after 10 min, `BROWSER_AGENT_IDLE_SEC`), `close_tab`.
- Read a page: `get_dom_outline`, `accessibility_snapshot` (both take `url`: new tab, or navigate `tab`), `query_selector`, `page_text`, `get_storage` (cookies, localStorage, sessionStorage), `get_console_and_network`, `eval` (JSON, capped), `screenshot` (PNG image, only when asked).
- Act and check: `click`, `fill_form`, `key`, `wait_for`, `assert_text_or_state`, and `run_steps {tab, steps:[{do:'click'|'fill'|'wait'|'assert'|'key'|'text'|'eval', ...}]}` which runs them in one round trip, stops at the first failure and returns a compact trace.
- The app itself: `app_state` (tabs, spaces, layout, popovers and sheets open), `list_controls`, `select_pins {from,to,delete}` (pinned grid shift-select), `press_control {label}` (accessibility label, returns what visibly changed), `menu {path}` (e.g. `Tools>Layout`; Quit is refused).

<div align="right">

[![][back-to-top]](#readme-top)

</div>

## 🗺 Roadmap

The native engine is planned: a Rust core, a headless fetch CLI with `--dump html|md|png|pdf`, a networking process, an OS sandbox and CI size and startup budgets. Phases and priorities are in [ROADMAP.md](ROADMAP.md) and [ICE.md](ICE.md). Open issues are on [GitHub](https://github.com/flisk-sh/browser/issues).

## 🤝 Contributing

Run the tests with `bun test`. Contributor rules and the bug-fix-with-failing-test rule are in [CONTRIBUTING.md](CONTRIBUTING.md).

<a href="https://github.com/flisk-sh/browser/graphs/contributors">
  <img src="https://contrib.rocks/image?repo=flisk-sh/browser">
</a>

<div align="right">

[![][back-to-top]](#readme-top)

</div>

## ❤️ Sponsor

Sponsors pay for the work behind Flisk: releases, the demo that must always run, and answers to your issues. Sponsoring goes to the flisk-sh organization, and this repository shows the same Sponsor button on GitHub.

[![Sponsor flisk-sh on GitHub](https://img.shields.io/badge/sponsor-flisk--sh%20on%20GitHub-ea4aaa?labelColor=black&logo=githubsponsors&logoColor=white&style=for-the-badge)](https://github.com/sponsors/flisk-sh) [![Join the Flisk Discord](https://img.shields.io/badge/discord-join-5865F2?labelColor=black&logo=discord&logoColor=white&style=for-the-badge)](https://discord.gg/qMu5Xn8Kaq)

<div align="right">

[![][back-to-top]](#readme-top)

</div>

## 📝 License

MIT, see [LICENSE](LICENSE). Vendored xterm.js keeps its own MIT licence in `engine/vendor/xterm/LICENSE`.

<!-- LINK GROUP -->

[back-to-top]: https://img.shields.io/badge/-BACK_TO_TOP-151515?style=flat-square
[share-linkedin-link]: https://linkedin.com/feed?shareActive=true&text=browser%3A%20a%20lightweight%20browser%20for%20simple%20pages%20and%20AI%20agents%20https%3A%2F%2Fgithub.com%2Fflisk-sh%2Fbrowser
[share-linkedin-shield]: https://img.shields.io/badge/-share%20on%20linkedin-black?labelColor=black&logo=linkedin&logoColor=white&style=flat-square
[share-reddit-link]: https://www.reddit.com/submit?title=browser%3A%20a%20lightweight%20browser%20for%20simple%20pages%20and%20AI%20agents&url=https%3A%2F%2Fgithub.com%2Fflisk-sh%2Fbrowser
[share-reddit-shield]: https://img.shields.io/badge/-share%20on%20reddit-black?labelColor=black&logo=reddit&logoColor=white&style=flat-square
[share-telegram-link]: https://t.me/share/url?text=browser%3A%20a%20lightweight%20browser%20for%20simple%20pages%20and%20AI%20agents&url=https%3A%2F%2Fgithub.com%2Fflisk-sh%2Fbrowser
[share-telegram-shield]: https://img.shields.io/badge/-share%20on%20telegram-black?labelColor=black&logo=telegram&logoColor=white&style=flat-square
[share-x-link]: https://x.com/intent/tweet?text=browser%3A%20a%20lightweight%20browser%20for%20simple%20pages%20and%20AI%20agents&url=https%3A%2F%2Fgithub.com%2Fflisk-sh%2Fbrowser
[share-x-shield]: https://img.shields.io/badge/-share%20on%20x-black?labelColor=black&logo=x&logoColor=white&style=flat-square
