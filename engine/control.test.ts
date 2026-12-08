import { test, expect, beforeAll, afterAll } from "bun:test"
import { mkdtempSync, rmSync } from "fs"
import { tmpdir } from "os"
// The page tools talk to the app over a Unix socket. Here a fake app listens on one and answers canned page results.
const dir = mkdtempSync(tmpdir() + "/ctl-")
const sock = dir + "/control.sock"
process.env.BROWSER_CONTROL_SOCK = sock
process.env.BROWSER_CONTROL_POLL_MS = "900"
const { controlTools, callControl, diffLines, OFF } = await import("./control")

const seen: any[] = []
let outline = { url: "https://x.test/", title: "X", lines: ["main", "  button \"Go\" [#go]"], total: 2, truncated: false }
let server: any
beforeAll(() => {
  server = Bun.listen({
    unix: sock,
    socket: {
      data(s, d) {
        for (const line of Buffer.from(d).toString().split("\n").filter(Boolean)) {
          const q = JSON.parse(line); seen.push(q)
          let r: any = { ok: true }
          if (q.op === "tabs") r = { ok: true, tabs: [{ id: "ab12cd34", index: 0, current: true, url: "https://x.test/", title: "X", loading: false, loaded: true }] }
          if (q.op === "open_tab") r = { ok: true, tab: "iso00001", url: "", title: "", loading: false, isolated: q.isolated ?? true }
          if (q.op === "screenshot") r = { ok: true, png: "AAAA", width: 10, height: 5 }
          if (q.op === "app_state") r = { ok: true, state: { tabs: 2, layout: "A" } }
          if (q.op === "press_control") r = { ok: true, pressed: q.label, effect: ["popovers:  -> tools"] }
          if (q.op === "open") r = { ok: true, tab: "ffff0000", url: q.url, title: "T", loading: false }
          if (q.op === "eval") {
            const js: string = q.js
            let v: any = null
            if (js.includes("__fb.tree(")) v = outline
            else if (js.includes("__fb.query(")) v = { total: 1, matches: [{ selector: q.tab ?? "#go", role: "button", name: "Go", visible: true }] }
            else if (js.includes("__fb.flat()")) v = { url: "https://x.test/" + (seen.filter(x => x.op === "eval" && x.js.includes("__fb.click(")).length ? "next" : ""), title: "X", lines: seen.filter(x => x.op === "eval" && x.js.includes("__fb.click(")).length ? ["main", "p \"Done\""] : ["main", "p \"Todo\""] }
            else if (js.includes("__fb.click(")) v = { ok: true, selector: "#go", role: "button", name: "Go", matches: 1 }
            else if (js.includes("__fb.fill(")) v = [{ selector: "#a", ok: true, value: "x" }]
            else if (js.includes("__fb.problems(")) v = { url: "https://x.test/", title: "X", problems: [{ selector: "#a", message: "Required" }] }
            else if (js.includes("__fb.waitFor(")) v = { met: true, elapsed_ms: 12 }
            else if (js.includes("__fb.pageText(")) v = { ok: true, chars: 5, truncated: false, text: "hello" }
            else if (js.includes("__fb.storage(")) v = { localStorage: { total: 1, items: { who: q.tab } } }
            else if (js.includes("__fb.key(")) v = [{ key: "Enter", target: "#a" }]
            else if (js.includes("__fb.logs(")) v = { now: 99, total: 1, truncated: false, entries: [{ t: 98, type: "console.error", msg: "boom" }] }
            else if (js.includes("__fb.check(")) v = [{ check: { url_matches: "x" }, pass: true, actual: "https://x.test/" }, { check: { selector: "#q" }, pass: false, actual: "no element matches" }]
            r = { ok: true, result: JSON.stringify(v) }
          }
          s.write(JSON.stringify({ ...r, id: q.id }) + "\n")
        }
      },
    },
  })
})
afterAll(() => { server.stop(true); rmSync(dir, { recursive: true, force: true }) })

test("page and app tools are declared, the page ones take tab", () => {
  expect(controlTools.map(t => t.name)).toEqual(["enable_agent_control", "list_tabs", "get_dom_outline", "query_selector", "click", "fill_form", "wait_for", "get_console_and_network", "assert_text_or_state", "accessibility_snapshot", "open_tab", "close_tab", "page_text", "eval", "get_storage", "screenshot", "key", "run_steps", "app_state", "list_controls", "press_control", "select_pins", "click_pin", "click_row", "context_menu", "menu"])
  for (const t of controlTools.filter(t => !["enable_agent_control", "list_tabs", "open_tab", "app_state", "list_controls", "press_control", "select_pins", "click_pin", "click_row", "context_menu", "menu"].includes(t.name))) expect((t.inputSchema.properties as any).tab).toBeDefined()
})

test("enable_agent_control says enabled when the socket answers", async () => {
  expect(await callControl("enable_agent_control", {})).toBe("enabled")
})

test("list_tabs shows ids", async () => {
  const out = await callControl("list_tabs", {})
  expect(out).toContain("ab12cd34"); expect(out.startsWith("*")).toBe(true)
})

test("get_dom_outline with url opens a new tab, then reads the outline of that tab", async () => {
  seen.length = 0
  const out = await callControl("get_dom_outline", { url: "https://x.test/" })
  expect(seen[0].op).toBe("open")
  expect(seen.filter(x => x.op === "eval").every(x => x.tab === "ffff0000")).toBe(true)
  expect(out).toContain("button \"Go\"")
})

test("get_dom_outline with a tab navigates that tab and reports truncation", async () => {
  seen.length = 0
  outline = { ...outline, truncated: true, total: 400 }
  const out = await callControl("get_dom_outline", { url: "https://x.test/a", tab: "ab12cd34" })
  expect(seen[0]).toMatchObject({ op: "navigate", tab: "ab12cd34" })
  expect(out).toContain("[truncated: 2 of 400 nodes shown")
})

test("query_selector needs a selector or role+name", async () => {
  await expect(callControl("query_selector", {})).rejects.toThrow("selector")
  const o = JSON.parse(await callControl("query_selector", { role: "button", name: "Go" }))
  expect(o.matches[0].selector).toBe("#go"); expect(o.truncated).toBe(false)
})

test("click returns url and a diff of what changed", async () => {
  seen.length = 0
  const o = JSON.parse(await callControl("click", { selector: "#go" }))
  expect(o.ok).toBe(true); expect(o.navigated).toBe(true); expect(o.url).toBe("https://x.test/next")
  expect(o.diff.added).toEqual(['p "Done"']); expect(o.diff.removed).toEqual(['p "Todo"'])
  expect(seen.some(x => x.op === "settle")).toBe(true)
})

test("fill_form returns per-field results and validation", async () => {
  const o = JSON.parse(await callControl("fill_form", { fields: { "#a": "x" }, submit: true }))
  expect(o.fields[0].ok).toBe(true); expect(o.validation[0].message).toBe("Required"); expect(o.url).toBe("https://x.test/")
})

test("wait_for wants exactly one condition", async () => {
  await expect(callControl("wait_for", { selector: "#a", text: "b" })).rejects.toThrow("exactly one")
  expect(JSON.parse(await callControl("wait_for", { text: "hi", timeout_ms: 500 }))).toMatchObject({ met: true })
})

test("get_console_and_network is JSON lines with a header", async () => {
  const lines = (await callControl("get_console_and_network", { since: 5 })).split("\n").map(l => JSON.parse(l))
  expect(lines[0].now).toBe(99); expect(lines[1].msg).toBe("boom")
})

test("assert_text_or_state reports pass and fail per check", async () => {
  const o = JSON.parse(await callControl("assert_text_or_state", { checks: [{ url_matches: "x" }, { selector: "#q" }] }))
  expect(o).toMatchObject({ pass: false, passed: 1, failed: 1 })
  await expect(callControl("assert_text_or_state", { checks: [] })).rejects.toThrow()
})

test("accessibility_snapshot returns the tree", async () => {
  expect(await callControl("accessibility_snapshot", {})).toContain("main")
})

test("diffLines caps and counts the rest", () => {
  const d = diffLines([], Array.from({ length: 20 }, (_, i) => "l" + i), 5)
  expect(d.added.length).toBe(5); expect(d.more).toBe(15)
})

test("open_tab, page_text, eval, storage, key, screenshot, app tools", async () => {
  expect(JSON.parse(await callControl("open_tab", { html: "<p>x</p>" }))).toMatchObject({ tab: "iso00001", isolated: true })
  expect(await callControl("page_text", { tab: "iso00001" })).toBe("hello")
  expect(JSON.parse(await callControl("get_storage", { tab: "iso00001" })).localStorage.items.who).toBe("iso00001")
  expect(JSON.parse(await callControl("key", { keys: "Enter" }))[0].key).toBe("Enter")
  const shot: any = await callControl("screenshot", { tab: "t" })
  expect(shot.image.mimeType).toBe("image/png")
  expect(JSON.parse(await callControl("app_state", {})).tabs).toBe(2)
  expect(JSON.parse(await callControl("press_control", { label: "Tools" })).effect[0]).toContain("tools")
})

test("run_steps stops at the first failure with a compact trace", async () => {
  const ok = JSON.parse(await callControl("run_steps", { tab: "t1", steps: [{ do: "click", selector: "#go" }, { do: "wait", text: "x" }] }))
  expect(ok.ok).toBe(true); expect(ok.trace.length).toBe(2)
  const bad = JSON.parse(await callControl("run_steps", { tab: "t1", steps: [{ do: "assert", checks: [{ selector: "#q" }] }, { do: "click", selector: "#go" }] }))
  expect(bad).toMatchObject({ ok: false, failed_at: 0 }); expect(bad.trace.length).toBe(1)
  expect(JSON.parse(await callControl("run_steps", { steps: [{ do: "nope" }] })).ok).toBe(false)
})

test("200 concurrent clients on one socket: every reply belongs to its own tab, with throughput", async () => {
  const N = 200, t0 = performance.now()
  const rs = await Promise.all(Array.from({ length: N }, (_, i) => callControl("query_selector", { tab: "tab" + i, selector: "#x" }).then(o => ({ i, sel: JSON.parse(o).matches[0].selector }))))
  const ms = performance.now() - t0
  expect(rs.every(r => r.sel === "tab" + r.i)).toBe(true)   // no reply crossed to another client
  console.log(`throughput: ${N} requests in ${Math.round(ms)} ms = ${Math.round((N * 1000) / ms)} requests/s, 0 cross-tab replies`)
})

test("without the socket the tools say how to turn Agent Control on", async () => {
  server.stop(true)
  await expect(callControl("list_tabs", {})).rejects.toThrow(OFF)
  expect(OFF).toContain("enable_agent_control")
  expect(await callControl("enable_agent_control", {})).toBe("waiting for the user to click Allow in the browser app")
})

test("mcp.ts over stdio: tools/list has 30 tools and a page tool without the app answers isError", async () => {
  const p = Bun.spawn([process.execPath, import.meta.dir + "/mcp.ts"], { stdin: "pipe", stdout: "pipe", stderr: "ignore", env: { ...process.env, BROWSER_CONTROL_SOCK: dir + "/none.sock" } })
  p.stdin.write(JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/list" }) + "\n")
  p.stdin.write(JSON.stringify({ jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: "list_tabs", arguments: {} } }) + "\n")
  p.stdin.flush()
  const rd = p.stdout.getReader(); let buf = ""
  while ((buf.match(/\n/g) ?? []).length < 2) { const { value, done } = await rd.read(); if (done) break; buf += new TextDecoder().decode(value) }
  p.kill()
  const [a, b] = buf.trim().split("\n").map(l => JSON.parse(l))
  expect(a.result.tools.length).toBe(30)
  expect(b.result.isError).toBe(true); expect(b.result.content[0].text).toContain(OFF)
})

test("fetch_page and search with a missing argument say which argument is missing", async () => {
  const p = Bun.spawn([process.execPath, import.meta.dir + "/mcp.ts"], { stdin: "pipe", stdout: "pipe", stderr: "ignore", env: { ...process.env, BROWSER_CONTROL_SOCK: dir + "/none.sock" } })
  p.stdin.write(JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "fetch_page", arguments: {} } }) + "\n")
  p.stdin.write(JSON.stringify({ jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: "search", arguments: {} } }) + "\n")
  p.stdin.flush()
  const rd = p.stdout.getReader(); let buf = ""
  while ((buf.match(/\n/g) ?? []).length < 2) { const { value, done } = await rd.read(); if (done) break; buf += new TextDecoder().decode(value) }
  p.kill()
  const byId = new Map(buf.trim().split("\n").map(l => JSON.parse(l)).map(m => [m.id, m]))   // replies may arrive in any order
  const a = byId.get(1), b = byId.get(2)
  expect(a.result.isError).toBe(true)
  expect(a.result.content[0].text).toContain("url is missing")
  expect(a.result.content[0].text).not.toContain("undefined")
  expect(b.result.isError).toBe(true)
  expect(b.result.content[0].text).toContain("query is missing")
})
