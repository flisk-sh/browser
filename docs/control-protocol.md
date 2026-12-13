# Agent Control wire protocol

The MCP server (`engine/control.ts`) drives the running browser app through the app's Agent Control socket
(`mac/AgentControl.swift` for the server loop and the core ops, `mac/AgentControlOps.swift` for the agent-tab, screenshot and app ops).
The contract is pinned by `engine/control-contract.test.ts`; change both together.

## Transport

- A Unix domain socket. Path: `$BROWSER_CONTROL_SOCK`, else `~/Library/Application Support/browser/control.sock`.
  The socket exists only while the user has Tools > Agent Control turned on. Setting `BROWSER_CONTROL_SOCK` also stops the engine from launching the app.
- The app accepts only peers with the same uid.
- Newline-delimited JSON (one JSON value per line, UTF-8, terminated by `\n`) in both directions.
- **One request per connection** (client side): the client connects, writes one request line, reads the first reply line, and closes.
  The server tolerates several lines on one connection and answers them in order, but the engine never sends more than one.
- A request line may not exceed 8,000,000 bytes (the server drops the connection beyond that).

## Request

A JSON object with an `op` string and op-specific fields. The client adds `id`, a number that increases by one per request (per process).

```json
{"op":"eval","tab":"ab12cd34","js":"...","id":7}
```

## Reply

A JSON object. The server copies the request's `id` into the reply.

- Success: `{"ok":true, ...fields, "id":7}`
- Failure: `{"ok":false,"error":"message", "id":7}` (a few failures add fields, e.g. `navigated` on `eval`)
- Malformed request line: `{"ok":false,"error":"bad request"}` (no `id`, because none could be read)
- The server gives up on an op after 75 s: `{"ok":false,"error":"timed out waiting for the page","id":...}`
- Agent Control switched off: `{"ok":false,"error":"Agent Control is off"}`

The reply may arrive split across any number of socket reads; the client buffers until the first `\n`.

## Client behaviour (`rpc` in `engine/control.ts`)

| Situation | Client result |
|---|---|
| Socket file missing | throws `OFF` message (the "Agent Control is off: call enable_agent_control ..." text); tries to launch the app unless `BROWSER_CONTROL_NO_OPEN` or `BROWSER_CONTROL_SOCK` is set |
| Connection refused while the socket file exists | retried up to 10 times (15 ms, 30 ms, ...), then throws `OFF` |
| Reply `id` differs from the request `id` | throws `reply for another request` |
| Reply line is not JSON | throws `bad reply from Agent Control` |
| Server closes before a full line | throws `Agent Control closed the connection` |
| No reply within the timeout (default 80 s) | throws `Agent Control did not answer in time` |
| Reply has `ok:false` | returned by `rpc`; `need()` turns it into `Error(reply.error)` |

## Ops sent by `engine/control.ts`

| op | Request fields | Success reply fields |
|---|---|---|
| `tabs` | | `tabs[]`: `id, index, current, url, title, loading, pinned, loaded`, plus `agent, isolated` for agent tabs |
| `open` | `url` (http/https), optional `timeout_ms` | `tab, url, title, loading` |
| `navigate` | `tab, url` | `ok` |
| `settle` | `tab, timeout_ms` | `ok` |
| `eval` | `tab`, `js` (async function body returning a JSON string) | `result` (string or JSON value) |
| `open_tab` | `url`, `html`, `isolated`, `timeout_ms` | `tab, url, title, isolated, loading` |
| `close_tab` | `tab` | `ok` |
| `screenshot` | `tab`, `region` `[x,y,w,h]`, `scale` | `png` (base64), `width`, `height` |
| `app_state` | | `state` (object) |
| `list_controls` | | `controls[]` (`label`, `enabled`), `total`, `truncated` |
| `press_control` | `label` | `pressed, effect` |
| `select_pins` | `from, to, toggle, clear, delete, pin` (any subset) | `pins, marked, closed, pins_left` |
| `click_pin` | `index, shift, cmd, key` | `pins, marked, first_responder, current` |
| `click_row` | `index, shift, key` | `rows, marked, tabs` |
| `context_menu` | `index, kind, press` | `menu, hit, tabs` |
| `menu` | `path` | `performed, effect` |

`tab` is a tab id from `tabs` (an 8-hex id, or an agent tab id from `open_tab`); omitted means the current tab.

## Op naming in the Swift app

Ops are plain string literals in the Swift sources: `op == "tabs"`, `case "navigate":`, and so on. `tabs`, `open`, `settle`, `eval`, `navigate`,
`app_state`, `list_controls`, `press_control`, `select_pins`, `click_pin`, `click_row`, `context_menu`, `menu` and `open_tab` are in `mac/AgentControl.swift`;
`close_tab` and `screenshot` are dispatched in `mac/AgentControlOps.swift`. The contract test therefore checks every op against the
`mac/AgentControl*.swift` files together.
