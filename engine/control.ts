// MCP tools that drive the REAL page in the running Mac app (WKWebView, so JS-rendered pages work), through the app's
// Agent Control socket (mac/AgentControl.swift). The page side is window.__fb (mac/AgentControlJS.swift).
// The socket exists only while the user has turned on Tools > Agent Control in the app.
import { existsSync } from "fs"
import { homedir } from "os"
import { appRunningCommand, controlEndpoint, currentPlatform, launchAppCommand, openUrlCommand } from "./platform"

// Tests set BROWSER_CONTROL_SOCK / BROWSER_CONTROL_NO_OPEN so nothing launches the real app.
const noOpen = () => !!process.env.BROWSER_CONTROL_NO_OPEN || !!process.env.BROWSER_CONTROL_SOCK

export const OFF = "Agent Control is off: call the enable_agent_control tool (the user clicks Allow once in the browser app), or turn on Tools > Agent Control"
export const controlSock = () => controlEndpoint(currentPlatform(), process.env, homedir())
const MAX_OUT = 14000

/** One request over the socket (newline JSON each way). Throws OFF when there is nothing to connect to. */
/** Starts the browser app when it is not running, so the user sees it and can click Allow. Best effort. */
export async function launchApp(): Promise<void> {
  if (noOpen()) return
  try {
    const pf = currentPlatform()
    const chk = appRunningCommand(pf)
    const r = Bun.spawnSync(chk.cmd)
    if (!chk.running(r.exitCode, r.stdout?.toString() ?? "")) await Bun.spawn(launchAppCommand(pf)).exited
  } catch {}
}

let seq = 0
export async function rpc(req: Record<string, unknown>, timeoutMs = 80000): Promise<any> {
  // a full accept queue (many agents at once) refuses connections for a moment: retry briefly while the socket file exists
  for (let n = 0; ; n++) {
    try { return await rpc1(req, timeoutMs) }
    catch (e) { if (String(e).includes(OFF) && existsSync(controlSock()) && n < 10) { await new Promise(r => setTimeout(r, 15 * (n + 1))); continue } throw e }
  }
}
async function rpc1(req: Record<string, unknown>, timeoutMs: number): Promise<any> {
  const path = controlSock()
  const rid = ++seq
  req = { ...req, id: rid }
  if (!existsSync(path)) { await launchApp(); throw new Error(OFF) }
  return new Promise((resolve, reject) => {
    const chunks: Buffer[] = []
    let settled = false
    const end = (f: () => void) => { if (!settled) { settled = true; clearTimeout(timer); f() } }
    const timer = setTimeout(() => end(() => reject(new Error("Agent Control did not answer in time"))), timeoutMs)
    Bun.connect({
      unix: path,
      socket: {
        open(s) { s.write(JSON.stringify(req) + "\n") },
        data(s, d) {
          // each chunk is appended once and only the new chunk is scanned for the newline (linear in the reply size)
          const chunk = Buffer.from(d), i = chunk.indexOf(10)
          if (i < 0) { chunks.push(chunk); return }
          chunks.push(chunk.subarray(0, i))
          end(() => { try { const r = JSON.parse(Buffer.concat(chunks).toString("utf8")); if (r.id !== rid) reject(new Error("reply for another request")); else resolve(r) } catch { reject(new Error("bad reply from Agent Control")) } })
          s.end()
        },
        close() { end(() => reject(new Error("Agent Control closed the connection"))) },
        error(_s, e) { end(() => reject(new Error(String(e)))) },
        connectError() { end(() => reject(new Error(OFF))) },
      },
    }).catch(() => end(() => reject(new Error(OFF))))
  })
}

export const need = (r: any) => { if (!r || r.ok === false) throw new Error(String(r?.error ?? "Agent Control error")); return r }

/** Runs `body` (JS statements, may `return` a value and `await`) in the page with A = args, and returns the JSON value. */
async function page(a: any, body: string, args: unknown = {}): Promise<any> {
  const js = `const A=${JSON.stringify(args)};const __r=await (async()=>{${body}})();return JSON.stringify(__r===undefined?null:__r)`
  const r = need(await rpc({ op: "eval", tab: a.tab, js }))
  return typeof r.result === "string" ? JSON.parse(r.result) : r.result
}

const clip = (s: string) => (s.length > MAX_OUT ? s.slice(0, MAX_OUT) + `\n[truncated at ${MAX_OUT} chars]` : s)
const j = (o: unknown) => clip(JSON.stringify(o))

/** A tool's `url` argument: with a tab it navigates that tab, without one it opens a new tab. Returns the tab id to use. */
async function openFirst(a: any): Promise<void> {
  if (!a.url) return
  if (!/^https?:\/\//.test(String(a.url))) throw new Error("url must start with http(s)://")
  if (a.tab) need(await rpc({ op: "navigate", tab: a.tab, url: a.url }))
  else { const r = need(await rpc({ op: "open", url: a.url })); a.tab = r.tab }
  await page(a, "await __fb.settle(2500);return 1").catch(() => {})
}

export function selectorOrRole(a: any) {
  if (!a.selector && !(a.role && a.name) && !a.text) throw new Error("give selector, or role and name")
  return { selector: a.selector, role: a.role, name: a.name, text: a.text }
}

/** Added and removed lines between two outlines (as sets, capped). */
export function diffLines(before: string[], after: string[], cap = 12) {
  const b = new Set(before), a = new Set(after)
  const added = after.filter(l => !b.has(l)), removed = before.filter(l => !a.has(l))
  return { added: added.slice(0, cap), removed: removed.slice(0, cap), more: Math.max(0, added.length - cap) + Math.max(0, removed.length - cap) }
}

const tabProp = { tab: { type: "string", description: "Tab id from list_tabs; default is the current tab" } }
const selProps = {
  selector: { type: "string", description: "CSS selector" },
  role: { type: "string", description: "ARIA role (button, link, textbox, heading, ...); use with name" },
  name: { type: "string", description: "Accessible name (substring, case-insensitive); use with role" },
  text: { type: "string", description: "Visible text (substring, case-insensitive)" },
}

export const controlTools = [
  { name: "enable_agent_control", description: "Ask the user to let agents drive the browser app: launches the app if needed and opens flisk-browser://agent-control?enable=1, which shows one Allow sheet in the app. Waits up to 60 s for the click and returns 'enabled' or 'waiting for the user to click Allow in the browser app'. Nothing is enabled without that click.",
    inputSchema: { type: "object", properties: {} } },
  { name: "list_tabs", description: "List the tabs of the browser app's main window with the ids the other page tools take as `tab`. Needs Tools > Agent Control turned on in the app.",
    inputSchema: { type: "object", properties: {} } },
  { name: "get_dom_outline", description: "Compact outline of the real page (landmarks, headings, forms, links, buttons, inputs) with stable CSS selectors and visible text. Cheaper than a screenshot. If `url` is given it opens a new tab (or navigates `tab`) first.",
    inputSchema: { type: "object", properties: { url: { type: "string" }, max_depth: { type: "number", description: "Landmark nesting to descend, default 8" }, ...tabProp } } },
  { name: "query_selector", description: "Find elements by CSS selector or by role+name and return text, attributes, bounding box (viewport pixels), visibility and enabled state.",
    inputSchema: { type: "object", properties: { ...selProps, limit: { type: "number", description: "max matches, default 10, max 25" }, ...tabProp } } },
  { name: "click", description: "Click an element (CSS selector or role+name). Returns whether it worked, the new URL and a short diff of what changed on the page.",
    inputSchema: { type: "object", properties: { ...selProps, ...tabProp } } },
  { name: "fill_form", description: "Fill form fields. `fields` maps a CSS selector to a value (text; true/false for checkboxes; option value or label for selects). Set `submit` to true (submits the form of the last field) or to the selector of a submit button. Returns a result per field, validation messages and the resulting URL.",
    inputSchema: { type: "object", properties: { fields: { type: "object", additionalProperties: { type: ["string", "number", "boolean"] } }, submit: { type: ["boolean", "string"] }, ...tabProp }, required: ["fields"] } },
  { name: "wait_for", description: "Wait until a selector is visible, some text appears, or the network is idle (give exactly one). Returns {met, elapsed_ms}.",
    inputSchema: { type: "object", properties: { selector: { type: "string" }, text: { type: "string" }, network_idle: { type: "boolean" }, timeout_ms: { type: "number", description: "default 5000, max 30000" }, ...tabProp } } },
  { name: "get_console_and_network", description: "JSON lines of what the page recorded since Agent Control was on or the page loaded: JS errors, console.error/warn, unhandled rejections, failed (status 0 or >=400) and slow (>=1s) requests. The first line has `now`: pass it as `since` next time.",
    inputSchema: { type: "object", properties: { since: { type: "number", description: "epoch ms; only newer entries" }, filter: { type: "string", description: "errors | console | network | failed | slow | warnings, or any text to match" }, ...tabProp } } },
  { name: "assert_text_or_state", description: "Check page state. Each check is one of {selector, text_contains | text_equals | exists | visible | enabled | checked | value | count | attr}, {url_matches} (regex), {url_contains}, {title_contains}, {page_text_contains}, {page_text_absent}. Returns pass/fail per check with the actual value.",
    inputSchema: { type: "object", properties: { checks: { type: "array", items: { type: "object" } }, ...tabProp }, required: ["checks"] } },
  { name: "accessibility_snapshot", description: "Compact accessibility tree of the real page (roles, names, states such as checked, disabled, expanded). If `url` is given it opens a new tab (or navigates `tab`) first.",
    inputSchema: { type: "object", properties: { url: { type: "string" }, ...tabProp } } },
  { name: "open_tab", description: "Open a background tab for this agent (not in the user's sidebar, never takes focus). `isolated` (default true) gives it its own non-persistent cookie/localStorage store so parallel agents do not share state; isolated:false shares the user's logged-in profile. `html` loads a fixture page (isolated only). Returns the tab id to pass as `tab`. Capped (64 by default) and idle tabs are reaped.",
    inputSchema: { type: "object", properties: { url: { type: "string" }, html: { type: "string" }, isolated: { type: "boolean" } } } },
  { name: "close_tab", description: "Close a tab opened with open_tab.", inputSchema: { type: "object", properties: { tab: { type: "string" } }, required: ["tab"] } },
  { name: "page_text", description: "Visible text of the page or of one element, capped (default 4000 chars).",
    inputSchema: { type: "object", properties: { selector: { type: "string" }, max_chars: { type: "number" }, ...tabProp } } },
  { name: "eval", description: "Run JavaScript in the page as an async function body (use `return`). The result is returned as JSON, capped at 4000 chars.",
    inputSchema: { type: "object", properties: { js: { type: "string" }, ...tabProp }, required: ["js"] } },
  { name: "get_storage", description: "Read cookies (JS-visible), localStorage and sessionStorage of the page, values cut, for state asserts. `key` filters by substring.",
    inputSchema: { type: "object", properties: { key: { type: "string" }, ...tabProp } } },
  { name: "screenshot", description: "PNG screenshot of the page as an image. Costs more than the text tools: use only when the layout matters. `region` is [x,y,w,h] in page pixels, `scale` 0.1-1 (default 0.5).",
    inputSchema: { type: "object", properties: { region: { type: "array", items: { type: "number" } }, scale: { type: "number" }, ...tabProp } } },
  { name: "key", description: "Press keys in the page on the focused element: space separated, e.g. \"Tab Tab Enter\", \"Shift+Tab\", or single characters to type.",
    inputSchema: { type: "object", properties: { keys: { type: "string" }, ...tabProp }, required: ["keys"] } },
  { name: "run_steps", description: "Run several steps on one tab in one call and stop at the first failure; returns a compact trace. Each step is {do:'click'|'fill'|'wait'|'assert'|'key'|'text'|'eval', ...that tool's arguments}, e.g. {do:'fill',fields:{...},submit:true}, {do:'wait',text:'Done'}, {do:'assert',checks:[...]}. Max 40 steps.",
    inputSchema: { type: "object", properties: { steps: { type: "array", items: { type: "object" } }, ...tabProp }, required: ["steps"] } },
  { name: "app_state", description: "State of the browser app itself: tabs, spaces, layout, sidebar, popovers, sheets and pickers that are open.", inputSchema: { type: "object", properties: {} } },
  { name: "list_controls", description: "Labels of the app's visible buttons and controls (the accessibility labels press_control takes). Capped at 150.", inputSchema: { type: "object", properties: {} } },
  { name: "press_control", description: "Press one of the app's own visible controls by accessibility label (exact, else substring) and return what visibly changed in the app.",
    inputSchema: { type: "object", properties: { label: { type: "string" } }, required: ["label"] } },
  { name: "select_pins", description: "Multi-select in the sidebar's pinned grid, same code as the mouse. `from` cmd-clicks tile N, `to` then shift-clicks tile M (selects the range), `toggle` cmd-clicks more tiles, `clear` drops the selection, `delete` closes the selected pinned tabs. Indexes are 0-based grid positions. Returns the selected indexes.",
    inputSchema: { type: "object", properties: { from: { type: "number" }, to: { type: "number" }, toggle: { type: "array", items: { type: "number" } }, clear: { type: "boolean" }, delete: { type: "boolean" }, pin: { type: "number", description: "test setup: pin the first N unpinned tabs first" } } } },
  { name: "click_pin", description: "Real mouse click (NSEvents through the window) on pinned tile `index` (0-based) with `shift` and/or `cmd` held, or `key: \"delete\"` to press Delete. Returns the selected indexes and the first responder. Use it to test shift-select exactly as a user would; plain click (no modifier) opens the tab.",
    inputSchema: { type: "object", properties: { index: { type: "number" }, shift: { type: "boolean" }, cmd: { type: "boolean" }, key: { type: "string" } } } },
  { name: "click_row", description: "Real mouse click on tab row `index` (0-based among the tab rows of the sidebar list, not the pinned grid) with `shift` held (selects a range from the open tab), or `key: \"delete\"` to close the marked rows. A plain click opens the tab. Returns the marked row indexes.",
    inputSchema: { type: "object", properties: { index: { type: "number" }, shift: { type: "boolean" }, key: { type: "string" } } } },
  { name: "context_menu", description: "Right-click `index` of the pinned grid (kind \"pin\", default) or the tab list (kind \"row\"): returns the context menu item titles the user would see, and `press` runs the item with that title. After a shift-select the menu should offer \"Close N Tabs\".",
    inputSchema: { type: "object", properties: { index: { type: "number" }, kind: { type: "string", enum: ["pin", "row"] }, press: { type: "string" } }, required: ["index"] } },
  { name: "menu", description: "Perform a main-menu item by title path, e.g. \"Tools>Layout\" or \"Tab>New Tab\". Quit is refused. Returns what visibly changed.",
    inputSchema: { type: "object", properties: { path: { type: "string" } }, required: ["path"] } },
]

const handlers: Record<string, (a: any) => Promise<any>> = {
  async enable_agent_control() {
    const ready = async () => { if (!existsSync(controlSock())) return false; try { need(await rpc({ op: "tabs" }, 5000)); return true } catch { return false } }
    if (await ready()) return "enabled"
    if (!noOpen()) { await launchApp(); await Bun.spawn(openUrlCommand(currentPlatform(), "flisk-browser://agent-control?enable=1")).exited }
    const deadline = Date.now() + (Number(process.env.BROWSER_CONTROL_POLL_MS) || 60000)
    while (Date.now() < deadline) { await new Promise(r => setTimeout(r, 400)); if (await ready()) return "enabled" }
    return "waiting for the user to click Allow in the browser app"
  },
  async list_tabs() {
    const r = need(await rpc({ op: "tabs" }))
    if (!r.tabs.length) return "No tabs."
    const all = [...r.tabs.filter((t: any) => t.agent || t.current), ...r.tabs.filter((t: any) => !t.agent && !t.current)]
    const shown = all.slice(0, 40)
    return clip(shown.map((t: any) => `${t.current ? "*" : " "} ${t.id}  "${String(t.title).slice(0, 60)}"  ${String(t.url).slice(0, 160)}${t.loading ? "  (loading)" : ""}${t.loaded ? "" : "  (not loaded)"}${t.agent ? "  (agent tab)" : ""}`).join("\n") + (all.length > shown.length ? `\n[truncated: 40 of ${all.length} tabs; agent tabs and the current tab come first]` : ""))
  },

  async get_dom_outline(a) {
    await openFirst(a)
    const o = await page(a, "return __fb.tree({maxDepth:A.d,cap:150})", { d: a.max_depth ?? 8 })
    return clip(`# ${o.title}\n${o.url}\ntab ${a.tab ?? "(current)"}\n` + o.lines.join("\n") + (o.truncated ? `\n[truncated: ${o.lines.length} of ${o.total} nodes shown; use query_selector or a smaller max_depth]` : ""))
  },

  async query_selector(a) {
    const q = selectorOrRole(a)
    const o = await page(a, "return __fb.query(A)", { ...q, limit: Math.min(Number(a.limit) || 10, 25) })
    return j({ total: o.total, shown: o.matches.length, truncated: o.total > o.matches.length, matches: o.matches })
  },

  async click(a) {
    const q = selectorOrRole(a)
    const before = await page(a, "return {url:location.href,lines:__fb.flat()}")
    let res: any
    try { res = await page(a, "return __fb.click(A)", q) }
    catch (e) { if (/invalid selector/i.test(String(e))) throw e; res = { ok: true, note: "the page navigated while clicking" } }
    if (res.ok === false) return j(res)
    await rpc({ op: "settle", tab: a.tab, timeout_ms: 10000 }).catch(() => {})
    let after: any
    try { after = await page(a, "await __fb.settle(1500);return {url:location.href,title:document.title,lines:__fb.flat()}") }
    catch { await new Promise(r => setTimeout(r, 400)); after = await page(a, "await __fb.settle(1500);return {url:location.href,title:document.title,lines:__fb.flat()}") }
    const d = diffLines(before.lines, after.lines)
    return j({ ok: true, clicked: res, url: after.url, navigated: after.url !== before.url, title: after.title, diff: d })
  },

  async fill_form(a) {
    if (!a.fields || typeof a.fields !== "object") throw new Error("fields must map selector to value")
    const fields = await page(a, "return __fb.fill(A.fields)", { fields: a.fields })
    let submitted: any = null
    if (a.submit) {
      try { submitted = await page(a, "return __fb.submit(A.s===true?null:A.s,A.fields)", { s: a.submit, fields: a.fields }) }
      catch (e) { submitted = { ok: true, note: "the page navigated while submitting" } }
      await rpc({ op: "settle", tab: a.tab, timeout_ms: 10000 }).catch(() => {})
      await page(a, "await __fb.settle(1500);return 1").catch(() => {})
    }
    const after = await page(a, "return {url:location.href,title:document.title,problems:__fb.problems(A.fields)}", { fields: a.fields })
    return j({ fields, submitted, validation: after.problems, url: after.url, title: after.title })
  },

  async wait_for(a) {
    const given = ["selector", "text", "network_idle"].filter(k => a[k])
    if (given.length !== 1) throw new Error("give exactly one of selector, text, network_idle")
    const total = Math.min(Math.max(Number(a.timeout_ms) || 5000, 100), 30000)
    const t0 = Date.now()
    const cond = { selector: a.selector, text: a.text, network_idle: !!a.network_idle }
    for (let attempt = 0; ; attempt++) {
      const left = total - (Date.now() - t0)
      try {
        const r = await page(a, "return await __fb.waitFor(A.c,A.t)", { c: cond, t: Math.max(left, 100) })
        return j({ met: r.met, elapsed_ms: Date.now() - t0 })
      } catch (e) {
        if (/invalid selector/i.test(String(e)) || attempt >= 3) throw e
        // the page navigated under the wait: let it load, then keep waiting with the time that is left
        await rpc({ op: "settle", tab: a.tab, timeout_ms: Math.max(left, 500) }).catch(() => {})
        if (Date.now() - t0 >= total) return j({ met: false, elapsed_ms: Date.now() - t0 })
      }
    }
  },

  async get_console_and_network(a) {
    const o = await page(a, "return __fb.logs(A.since,A.filter)", { since: a.since ?? 0, filter: a.filter ?? "" })
    const head = JSON.stringify({ now: o.now, total: o.total, shown: o.entries.length, truncated: o.truncated, note: o.total === 0 ? "nothing recorded" : undefined })
    return clip([head, ...o.entries.map((e: any) => JSON.stringify(e))].join("\n"))
  },

  async assert_text_or_state(a) {
    if (!Array.isArray(a.checks) || !a.checks.length) throw new Error("checks must be a non-empty array")
    if (a.checks.length > 50) throw new Error("at most 50 checks")
    const rs = await page(a, "return A.checks.map(function(c){return __fb.check(c)})", { checks: a.checks })
    const failed = rs.filter((r: any) => !r.pass).length
    return j({ pass: failed === 0, passed: rs.length - failed, failed, results: rs })
  },

  async accessibility_snapshot(a) {
    await openFirst(a)
    const o = await page(a, "return __fb.tree({ax:true,sel:false,cap:250,maxDepth:30})")
    return clip(`# ${o.title}\n${o.url}\n` + o.lines.join("\n") + (o.truncated ? `\n[truncated: ${o.lines.length} of ${o.total} nodes shown]` : ""))
  },

  async open_tab(a) {
    const r = need(await rpc({ op: "open_tab", url: a.url, html: a.html, isolated: a.isolated, timeout_ms: 20000 }))
    return j({ tab: r.tab, url: r.url, title: r.title, isolated: r.isolated, loading: r.loading })
  },
  async close_tab(a) { return j(need(await rpc({ op: "close_tab", tab: a.tab }))) },
  async page_text(a) {
    const o = await page(a, "return __fb.pageText(A.s,A.m)", { s: a.selector ?? "", m: Math.min(Number(a.max_chars) || 4000, 12000) })
    if (o.ok === false) throw new Error(o.error)
    return clip(o.text + (o.truncated ? `\n[truncated: ${o.chars} chars on the page]` : ""))
  },
  async eval(a) {
    if (!a.js) throw new Error("js is required")
    const v = await page(a, a.js)
    const t = JSON.stringify(v)
    return t.length > 4000 ? t.slice(0, 4000) + `\n[truncated at 4000 of ${t.length} chars]` : t ?? "null"
  },
  async get_storage(a) { return j(await page(a, "return __fb.storage(A)", { key: a.key ?? "" })) },
  async screenshot(a) {
    const r = need(await rpc({ op: "screenshot", tab: a.tab, region: a.region, scale: a.scale }))
    return { text: `screenshot ${r.width}x${r.height}`, image: { data: r.png, mimeType: "image/png" } } as any
  },
  async key(a) { return j(await page(a, "return __fb.key(A.k)", { k: String(a.keys ?? "") })) },
  async run_steps(a) {
    if (!Array.isArray(a.steps) || !a.steps.length) throw new Error("steps must be a non-empty array")
    if (a.steps.length > 40) throw new Error("at most 40 steps")
    const trace: any[] = []
    const kinds: Record<string, string> = { click: "click", fill: "fill_form", wait: "wait_for", assert: "assert_text_or_state", key: "key", text: "page_text", eval: "eval" }
    for (let i = 0; i < a.steps.length; i++) {
      const { do: kind, ...rest } = a.steps[i] ?? {}
      const tool = kinds[kind]
      if (!tool) { trace.push({ i, do: kind, ok: false, note: "unknown step; use " + Object.keys(kinds).join(", ") }); return j({ ok: false, failed_at: i, trace }) }
      let out: string
      try { out = await handlers[tool]({ ...rest, tab: a.tab }) }
      catch (e) { trace.push({ i, do: kind, ok: false, note: String(e).replace(/^Error: /, "").slice(0, 200) }); return j({ ok: false, failed_at: i, trace }) }
      let ok = true, note = ""
      try {
        const r = JSON.parse(out)
        if (kind === "click") { ok = r.ok !== false; note = ok ? `${r.url}${r.navigated ? " (navigated)" : ""} +${r.diff?.added.length ?? 0} -${r.diff?.removed.length ?? 0}` : r.error }
        else if (kind === "fill") { ok = r.fields.every((f: any) => f.ok); note = ok ? `${r.fields.length} fields${r.validation?.length ? ", validation: " + r.validation.map((v: any) => v.message).join("; ") : ""}${r.submitted ? ", submitted -> " + r.url : ""}` : r.fields.filter((f: any) => !f.ok).map((f: any) => `${f.selector}: ${f.error}`).join("; ") }
        else if (kind === "wait") { ok = r.met; note = `${r.elapsed_ms} ms` }
        else if (kind === "assert") { ok = r.pass; note = ok ? `${r.passed} passed` : r.results.filter((x: any) => !x.pass).map((x: any) => JSON.stringify(x.check) + " actual " + JSON.stringify(x.actual)).join("; ") }
        else note = out.slice(0, 120)
      } catch { note = out.slice(0, 120) }
      trace.push({ i, do: kind, ok, note })
      if (!ok) return j({ ok: false, failed_at: i, trace })
    }
    return j({ ok: true, steps: trace.length, trace })
  },
  async app_state() { return j(need(await rpc({ op: "app_state" })).state) },
  async list_controls() {
    const r = need(await rpc({ op: "list_controls" }))
    return clip(r.controls.map((c: any) => c.label + (c.enabled ? "" : " (disabled)")).join("\n") + (r.truncated ? `\n[truncated: 150 of ${r.total}]` : ""))
  },
  async press_control(a) { const r = need(await rpc({ op: "press_control", label: a.label })); return j({ pressed: r.pressed, effect: r.effect }) },
  async select_pins(a) { const r = need(await rpc({ op: "select_pins", ...a })); return j({ pins: r.pins, marked: r.marked, closed: r.closed, pins_left: r.pins_left }) },
  async click_pin(a) { const r = need(await rpc({ op: "click_pin", ...a })); return j({ pins: r.pins, marked: r.marked, first_responder: r.first_responder, current: r.current }) },
  async click_row(a) { const r = need(await rpc({ op: "click_row", ...a })); return j({ rows: r.rows, marked: r.marked, tabs: r.tabs }) },
  async context_menu(a) { const r = need(await rpc({ op: "context_menu", ...a })); return j({ menu: r.menu, hit: r.hit, tabs: r.tabs }) },
  async menu(a) { const r = need(await rpc({ op: "menu", path: a.path })); return j({ performed: r.performed, effect: r.effect }) },
}

export const isControlTool = (n: string) => n in handlers
export const callControl = (n: string, a: any): Promise<any> => handlers[n](a ?? {})
