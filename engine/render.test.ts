import { test, expect, beforeAll, afterAll, beforeEach } from "bun:test"
import { mkdtempSync, rmSync } from "fs"
import { tmpdir } from "os"
// mcp.ts runs as a child over stdio. Pages come from a local HTTP server; the "app" is a fake unix-socket Agent Control
// server that answers open_tab / eval / close_tab, so no real browser and no JavaScript engine is involved.
const dir = mkdtempSync(tmpdir() + "/rnd-")
const sock = dir + "/control.sock"
const LONG = "<html><body>" + "<p>" + "static words ".repeat(80) + "</p></body></html>"
const SHORT = "<html><body><div id=app></div><script>x</script></body></html>"
const RENDERED = "<html><body><p>" + "rendered words ".repeat(60) + "</p></body></html>"
let web: any, app: any, seen: any[] = [], open = 0, peak = 0, failEval = false, delay = 0
beforeAll(() => {
  web = Bun.serve({ port: 0, hostname: "127.0.0.1", fetch: req => new Response(new URL(req.url).pathname === "/long" ? LONG : SHORT, { headers: { "content-type": "text/html" } }) })
  app = Bun.listen({ unix: sock, socket: { async data(s, d) {
    for (const line of Buffer.from(d).toString().split("\n").filter(Boolean)) {
      const q = JSON.parse(line); seen.push(q)
      let r: any = { ok: true }
      if (q.op === "open_tab") { open++; peak = Math.max(peak, open); r = { ok: true, tab: "t" + seen.length, url: q.url, isolated: q.isolated } }
      if (q.op === "close_tab") open--
      if (q.op === "eval") {
        if (q.js.includes("outerHTML")) { await Bun.sleep(delay); r = failEval ? { ok: false, error: "eval boom" } : { ok: true, result: JSON.stringify(JSON.stringify({ html: RENDERED, url: "http://final.test/x" })) } }
        else r = { ok: true, result: JSON.stringify({ met: true, elapsed_ms: 1 }) }
      }
      s.write(JSON.stringify({ ...r, id: q.id }) + "\n")
    }
  } } })
})
afterAll(() => { web.stop(true); app.stop(true); rmSync(dir, { recursive: true, force: true }) })
beforeEach(() => { seen = []; open = 0; peak = 0; failEval = false; delay = 0 })

async function fetchPage(args: any, env: Record<string, string> = {}, sockPath = sock): Promise<{ text: string; isError?: boolean }[]> {
  const p = Bun.spawn([process.execPath, import.meta.dir + "/mcp.ts"], { stdin: "pipe", stdout: "pipe", stderr: "ignore", env: { ...process.env, BROWSER_CONTROL_SOCK: sockPath, BROWSER_ALLOW_PRIVATE_FETCH: "1", ...env } })
  const calls = Array.isArray(args) ? args : [args]
  calls.forEach((a, i) => p.stdin.write(JSON.stringify({ jsonrpc: "2.0", id: i + 1, method: "tools/call", params: { name: "fetch_page", arguments: a } }) + "\n"))
  p.stdin.flush()
  const rd = p.stdout.getReader(); let buf = ""
  while ((buf.match(/\n/g) ?? []).length < calls.length) { const { value, done } = await rd.read(); if (done) break; buf += new TextDecoder().decode(value) }
  p.kill()
  const out = buf.trim().split("\n").map(l => JSON.parse(l)).sort((a, b) => a.id - b.id)
  return out.map(o => ({ text: o.result.content[0].text, isError: o.result.isError }))
}
const url = (p: string) => `http://127.0.0.1:${web.port}${p}`

test("auto renders when the static text is short", async () => {
  const [r] = await fetchPage({ url: url("/short") })
  expect(r.text).toContain("(rendered with JavaScript in the browser app)")
  expect(r.text).toContain("rendered words"); expect(r.text).toContain("http://final.test/x")
  expect(seen.find(x => x.op === "open_tab")).toMatchObject({ url: url("/short"), isolated: true })
})

test("auto stays static when the text is long", async () => {
  const [r] = await fetchPage({ url: url("/long"), js: "auto" })
  expect(r.text).toContain("static words"); expect(r.text).not.toContain("rendered with JavaScript"); expect(seen.length).toBe(0)
})

test("js:false never connects and says how to turn JS on", async () => {
  const [r] = await fetchPage({ url: url("/short"), js: false })
  expect(seen.length).toBe(0); expect(r.text).toContain("js:false"); expect(r.text).toContain("enable_agent_control")
})

test("auto without the app keeps the static result and names enable_agent_control and js:true", async () => {
  const [r] = await fetchPage({ url: url("/short") }, {}, dir + "/none.sock")
  expect(r.isError).toBeUndefined(); expect(r.text).toContain("call enable_agent_control"); expect(r.text).toContain("js:true")
})

test("js:true without the socket is a clear error", async () => {
  const [r] = await fetchPage({ url: url("/long"), js: true }, {}, dir + "/none.sock")
  expect(r.isError).toBe(true); expect(r.text).toContain("js:true needs Agent Control"); expect(r.text).toContain("enable_agent_control")
})

test("only http(s) urls", async () => {
  const [r] = await fetchPage({ url: "file:///etc/passwd", js: true })
  expect(r.isError).toBe(true); expect(r.text).toContain("http(s)"); expect(seen.length).toBe(0)
})

test("the tab is closed even when eval fails", async () => {
  failEval = true
  const [r] = await fetchPage({ url: url("/long"), js: true })
  expect(r.isError).toBe(true); expect(r.text).toContain("eval boom")
  expect(seen.filter(x => x.op === "open_tab").length).toBe(1); expect(seen.filter(x => x.op === "close_tab").length).toBe(1); expect(open).toBe(0)
})

test("at most N renders at once, the rest queue and all finish", async () => {
  delay = 150
  const rs = await fetchPage(Array.from({ length: 6 }, () => ({ url: url("/long"), js: true })), { BROWSER_RENDER_MAX: "2" })
  expect(rs.every(r => r.text.includes("rendered words"))).toBe(true)
  expect(peak).toBe(2); expect(open).toBe(0)
})

import { readRendered } from "./reader"
test("guarded render refuses a page that ended on a private host", async () => {
  const prev = { s: process.env.BROWSER_CONTROL_SOCK, g: process.env.BROWSER_ALLOW_PRIVATE_FETCH }
  process.env.BROWSER_CONTROL_SOCK = sock; delete process.env.BROWSER_ALLOW_PRIVATE_FETCH
  try {
    // fake app reports final url http://final.test/x; resolver maps it to the metadata address
    await expect(readRendered(new URL("http://a.test/"), { guard: true, resolve: async () => ["169.254.169.254"] })).rejects.toThrow(/redirect blocked/)
    const ok = await readRendered(new URL("http://a.test/"), { guard: true, resolve: async () => ["93.184.216.34"] })
    expect(ok.rendered).toBe(true)
  } finally {
    if (prev.s === undefined) delete process.env.BROWSER_CONTROL_SOCK; else process.env.BROWSER_CONTROL_SOCK = prev.s
    if (prev.g !== undefined) process.env.BROWSER_ALLOW_PRIVATE_FETCH = prev.g
  }
})
