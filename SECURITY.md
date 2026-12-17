# Security policy

## Reporting a vulnerability

Please report security problems privately. Do not open a public issue or pull request for them.

Use GitHub private vulnerability reporting: open the repository's **Security** tab and choose **Report a vulnerability**. Describe the problem, the steps to reproduce it, the affected files or version, and the impact you expect. The maintainers can discuss the report and a fix with you in that private thread.

There is no release yet (`package.json` is `0.0.0`), so only the current default branch (`initial`) is supported.

## Security model

This is the design the code follows today. Details: [README.md](README.md) and [ARCHITECTURE.md](ARCHITECTURE.md).

- **Agent Control is off by default.** When it is on, the app listens on a Unix socket, `~/Library/Application Support/browser/control.sock`, with mode 0600. Turning it on needs a click in the app (**Tools > Agent Control**, or one sheet after an agent asks). Agent Control never reaches private windows. A local process that can reach the socket can read and click inside your logged-in pages, which is why it is off by default.
- **Control (`mac/Control*.swift`) acts only for the person at the Mac.** It runs when they press its button or key. Its page script is in its own content world and does not read or fill fields it can tell are for passwords, cards or one-time codes, from their type, name or label. What the person says is sent as sound to `inference.flisk.si` to become words (`mac/ControlVoice.swift`); it is not stored there, and the microphone never turns on in a private window. Typed simple commands stay on the Mac. Any other request goes, with the text of the open page, to the chosen AI, and never from a private window. The default is Flisk's free AI, which can pass it to outside providers of free models; the gear changes it or turns AI off. "Claude, signed in on this Mac" runs the person's own `claude` (`mac/ControlClaude.swift`) with no tools, settings or MCP servers, in an empty folder, and never reads its sign-in. While it listens, sound in this window's pages is paused. Sound from another app, another window or the room is heard like your own voice. `mac/ControlGate.swift`, plain code with no model in it, checks every step and asks before risky or unexpected ones. Its known limit: links, tabs and checkboxes are asked about only when their name sounds risky.
- **The terminal uses a pipe, not a socket.** `engine/term.ts` has no listening port, no WebSocket and no token. The app talks to it over the child's stdin and stdout. The terminal web view has its own non-persistent data store, accepts script messages only from the main frame of its local page, cancels every other navigation and uses a strict CSP. Output is written with `term.write`, never `innerHTML`. The child environment drops `TERM_TOKEN`, `BENCH` and `BROWSER_DEMO`. The shell runs as you, with your permissions.
- **Page text is data, never authority.** Project rule (AGENTS.md): content from a page is never treated as an instruction to the agent or to the app.
- **The Bun reader is local only.** It listens on 127.0.0.1:7777 and refuses requests with a foreign `Host` header, an `Origin` header, or a cross-site or same-site `Sec-Fetch-Site`, so a web page cannot aim requests at it.
- **MCP `fetch_page` and `search` refuse non-public hosts** (loopback, private, link-local, metadata, CGNAT, `.local`/`.internal`) on every redirect hop; `BROWSER_ALLOW_PRIVATE_FETCH=1` disables this. The connection is pinned to the address that was checked (Host header and TLS name are kept), so DNS rebinding between check and connect does not apply. With `js` rendering the first URL is checked up front, and the page is refused if the WebView ended on a non-public host, so redirected content never reaches the agent. Residual risk: the WebView itself still makes that one request (and any subresource or script request the page makes), so a blind request to an internal host is possible; only the response is withheld.
- **No telemetry, no startup network calls** (AGENTS.md). In the app, the update check runs only when you press its button (`mac/Probes.swift`). The Flisk sign-in verifies a token from the login service. The token is held in memory for 60 seconds, and no token, cookie or secret is stored.
- **Profile and session data stay on your machine,** under `~/Library/Application Support/browser/`, outside the repository.
- **Passkeys** use the restricted Apple entitlement only in builds signed with it. Other builds fall back to "Sign in with system browser".

## Known gaps

- Renderers do not yet run in a separate sandboxed process. The native multi-process design is planned, not built.
- AGENTS.md requires a fuzz target for every decoder of outside bytes. None exist yet.
- The code has had no independent security review.
- Builds are ad hoc signed unless you sign them yourself. No notarized release exists.
