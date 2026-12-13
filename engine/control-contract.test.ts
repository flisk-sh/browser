import { test, expect, afterEach } from "bun:test"
import { mkdtempSync, readFileSync, readdirSync, rmSync } from "fs"
import { tmpdir } from "os"
import { join } from "path"
// Pins the Agent Control wire protocol (docs/control-protocol.md): a fake server on BROWSER_CONTROL_SOCK answers every op control.ts sends.
const dir = mkdtempSync(join(tmpdir(), "ctlc-"))
let n = 0
process.env.BROWSER_CONTROL_SOCK = join(dir, "c0.sock")
const { callControl, rpc, OFF } = await import("./control")

type Handler = (q: any, s: any, conn: number) => void
let server: any
let conns = 0
const requests: any[] = []
function serve(h: Handler) {
  process.env.BROWSER_CONTROL_SOCK = join(dir, `c${++n}.sock`)
  server = Bun.listen({
    unix: process.env.BROWSER_CONTROL_SOCK,
    socket: {
      open(s: any) { s.data = { id: ++conns, buf: "" } },
      data(s: any, d: any) {
        s.data.buf += Buffer.from(d).toString()
        let i
        while ((i = s.data.buf.indexOf("\n")) >= 0) {
          const line = s.data.buf.slice(0, i); s.data.buf = s.data.buf.slice(i + 1)
          const q = JSON.parse(line); requests.push(q); h(q, s, s.data.id)
        }
      },
    },
  })
}
const reply = (s: any, q: any, r: any) => s.write(JSON.stringify({ ...r, id: q.id }) + "\n")
afterEach(() => { server?.stop(true); server = null })

const evalResult = JSON.stringify({ ok: true, url: "https://x.test/", title: "X", lines: [], total: 0, truncated: false, problems: [], fields: [], entries: [], met: true })
const canned: Record<string, any> = {
  tabs: { ok: true, tabs: [{ id: "ab12cd34", index: 0, current: true, url: "https://x.test/", title: "X", loading: false, pinned: false, loaded: true }] },
  open: { ok: true, tab: "ffff0000", url: "https://x.test/", title: "X", loading: false },
  navigate: { ok: true },
  settle: { ok: true },
  eval: { ok: true, result: evalResult },
  open_tab: { ok: true, tab: "iso00001", url: "", title: "", loading: false, isolated: true },
  close_tab: { ok: true },
  screenshot: { ok: true, png: "AAAA", width: 10, height: 5 },
  app_state: { ok: true, state: { tabs: 1 } },
  list_controls: { ok: true, controls: [{ label: "Back", enabled: true }], total: 1, truncated: false },
  press_control: { ok: true, pressed: "Back", effect: [] },
  select_pins: { ok: true, pins: [], marked: [], closed: 0, pins_left: 0 },
  click_pin: { ok: true, pins: [], marked: [], first_responder: "x", current: 0 },
  click_row: { ok: true, rows: 1, marked: [], tabs: 1 },
  context_menu: { ok: true, menu: ["Close Tab"], hit: 0, tabs: 1 },
  menu: { ok: true, performed: "Tab>New Tab", effect: [] },
}
// The contract: every op control.ts sends.
const OPS = Object.keys(canned)

test("every op control.ts sends has the documented request shape", async () => {
  requests.length = 0
  serve((q, s) => reply(s, q, canned[q.op] ?? { ok: false, error: "unknown op " + q.op }))
  await callControl("list_tabs", {})
  await callControl("get_dom_outline", { url: "https://x.test/" })                  // open + eval
  await callControl("get_dom_outline", { url: "https://x.test/", tab: "ab12cd34" })  // navigate + eval
  await callControl("click", { selector: "#go", tab: "ab12cd34" })                   // eval, settle, eval
  await callControl("open_tab", { url: "https://x.test/", isolated: true })
  await callControl("close_tab", { tab: "iso00001" })
  await callControl("screenshot", { tab: "ab12cd34", region: [0, 0, 5, 5], scale: 0.5 })
  await callControl("app_state", {})
  await callControl("list_controls", {})
  await callControl("press_control", { label: "Back" })
  await callControl("select_pins", { from: 0, to: 2, toggle: [3], clear: false })
  await callControl("click_pin", { index: 1, shift: true, cmd: false })
  await callControl("click_row", { index: 1, shift: true })
  await callControl("context_menu", { index: 0, kind: "row", press: "Close Tab" })
  await callControl("menu", { path: "Tab>New Tab" })

  expect([...new Set(requests.map(r => r.op))].sort()).toEqual([...OPS].sort())
  const by = (op: string) => requests.filter(r => r.op === op)
  for (const r of requests) { expect(typeof r.op).toBe("string"); expect(typeof r.id).toBe("number") }
  const ids = requests.map(r => r.id)
  expect(new Set(ids).size).toBe(ids.length)
  expect(ids).toEqual([...ids].sort((a, b) => a - b))

  expect(by("tabs")[0]).toMatchObject({ op: "tabs" })
  expect(by("open")[0]).toMatchObject({ url: "https://x.test/" })
  expect(by("navigate")[0]).toMatchObject({ tab: "ab12cd34", url: "https://x.test/" })
  expect(by("settle")[0]).toMatchObject({ tab: "ab12cd34", timeout_ms: 10000 })
  expect(typeof by("eval")[0].js).toBe("string")
  expect(by("eval")[0].js).toContain("__fb")
  expect(by("open_tab")[0]).toMatchObject({ url: "https://x.test/", isolated: true, timeout_ms: 20000 })
  expect(by("close_tab")[0]).toMatchObject({ tab: "iso00001" })
  expect(by("screenshot")[0]).toMatchObject({ tab: "ab12cd34", region: [0, 0, 5, 5], scale: 0.5 })
  expect(by("press_control")[0]).toMatchObject({ label: "Back" })
  expect(by("select_pins")[0]).toMatchObject({ from: 0, to: 2, toggle: [3], clear: false })
  expect(by("click_pin")[0]).toMatchObject({ index: 1, shift: true, cmd: false })
  expect(by("click_row")[0]).toMatchObject({ index: 1, shift: true })
  expect(by("context_menu")[0]).toMatchObject({ index: 0, kind: "row", press: "Close Tab" })
  expect(by("menu")[0]).toMatchObject({ path: "Tab>New Tab" })
})

test("one request per connection: the client closes after the first reply", async () => {
  conns = 0
  const seenConns: number[] = []
  serve((q, s, c) => { seenConns.push(c); reply(s, q, { ok: true }) })
  await rpc({ op: "tabs" }); await rpc({ op: "tabs" }); await rpc({ op: "tabs" })
  expect(seenConns.length).toBe(3)
  expect(new Set(seenConns).size).toBe(3)
})

test("a reply with a different id is rejected", async () => {
  serve((q, s) => s.write(JSON.stringify({ ok: true, id: q.id + 1000 }) + "\n"))
  await expect(rpc({ op: "tabs" })).rejects.toThrow("reply for another request")
})

test("a reply without an id is rejected", async () => {
  serve((_q, s) => s.write(JSON.stringify({ ok: false, error: "bad request" }) + "\n"))
  await expect(rpc({ op: "tabs" })).rejects.toThrow("reply for another request")
})

test("a reply that is not JSON is rejected", async () => {
  serve((_q, s) => s.write("this is not json\n"))
  await expect(rpc({ op: "tabs" })).rejects.toThrow("bad reply from Agent Control")
})

test("closing before a full reply line is rejected", async () => {
  serve((_q, s) => { s.write('{"ok":true'); s.end() })
  await expect(rpc({ op: "tabs" })).rejects.toThrow("closed the connection")
  serve((_q, s) => s.end())
  await expect(rpc({ op: "tabs" })).rejects.toThrow("closed the connection")
})

test("a reply split across many chunks is reassembled", async () => {
  const tabs = Array.from({ length: 30 }, (_, i) => ({ id: "t" + i, index: i, current: i === 0, url: "https://x.test/é/" + i, title: "Tab ü " + i, loading: false, pinned: false, loaded: true }))
  serve((q, s) => {
    const bytes = Buffer.from(JSON.stringify({ ok: true, tabs, id: q.id }) + "\n")
    ;(async () => {
      for (let i = 0; i < bytes.length; i += 7) { s.write(bytes.subarray(i, i + 7)); s.flush?.(); await new Promise(r => setTimeout(r, 1)) }
    })()
  })
  const r = await rpc({ op: "tabs" })
  expect(r.ok).toBe(true)
  expect(r.tabs).toEqual(tabs)
})

test("error shapes: ok:false replies become Error(error) through the tools", async () => {
  serve((q, s) => reply(s, q, { ok: false, error: "Agent Control is off" }))
  const r = await rpc({ op: "tabs" })
  expect(r).toMatchObject({ ok: false, error: "Agent Control is off" })
  await expect(callControl("app_state", {})).rejects.toThrow("Agent Control is off")
  serve((q, s) => reply(s, q, { ok: false }))
  await expect(callControl("app_state", {})).rejects.toThrow("Agent Control error")
})

test("a missing socket gives the OFF message without launching anything", async () => {
  process.env.BROWSER_CONTROL_SOCK = join(dir, "does-not-exist.sock")
  await expect(rpc({ op: "tabs" })).rejects.toThrow(OFF)
})

test("every op in the contract appears as a string in the Swift app", () => {
  const macDir = join(import.meta.dir, "..", "mac")
  // ops are dispatched in AgentControl.swift and, for close_tab and screenshot, in its part 2 (AgentControlOps.swift)
  const files = readdirSync(macDir).filter(f => /^AgentControl.*\.swift$/.test(f))
  expect(files).toContain("AgentControl.swift")
  const swift = files.map(f => readFileSync(join(macDir, f), "utf8")).join("\n")
  for (const op of OPS) expect(swift).toContain(`"${op}"`)
})

test("cleanup", () => { rmSync(dir, { recursive: true, force: true }) })
