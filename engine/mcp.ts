// MCP server (stdio, newline-delimited JSON-RPC, zero dependencies) for the browser.
// Tools: fetch_page, search, open_in_browser, browser_stats, plus list_tabs, get_dom_outline, query_selector, click, fill_form,
// wait_for, get_console_and_network, assert_text_or_state, accessibility_snapshot (control.ts: drive the real page in the app).
import { MAX_BODY, readPage, readRendered, renderReachable, RenderUnavailable, toMarkdown, type Read } from "./reader"
import { guardUrl } from "./netguard"
import { controlTools, isControlTool, callControl } from "./control"
import { version } from "../package.json"
import { homedir } from "os"
import { readFileSync } from "fs"

const SEARCH = "https://search.flisk.si/?q="
const STATS = homedir() + "/Library/Application Support/browser/stats.jsonl"
const MAX = 20000

const JS_PROP = { enum: ["auto", true, false], description: "auto (default): render with JavaScript in the browser app only when the static text is short and Agent Control is on. true: always render. false: never." }
const tools: any[] = [
  { name: "fetch_page", description: "Fetch a web page with the browser's Bun reader and return it as markdown. The fetch itself runs no JavaScript; with js \"auto\" (default) a page with little text is re-read after rendering it with JavaScript in the browser app (sandboxed WKWebView, isolated tab, needs Agent Control: call enable_agent_control). js true always renders, js false never does.",
    inputSchema: { type: "object", properties: { url: { type: "string", description: "http(s) URL" }, js: JS_PROP }, required: ["url"] } },
  { name: "search", description: "Search the web and map with search.flisk.si (the browser's default search) and return the results as markdown. js works as in fetch_page.",
    inputSchema: { type: "object", properties: { query: { type: "string" }, js: JS_PROP }, required: ["query"] } },
  { name: "open_in_browser", description: "Open a URL or search in a new tab of the user's running browser app on their Mac.",
    inputSchema: { type: "object", properties: { url: { type: "string" }, query: { type: "string", description: "Search text, used if url is empty" } } } },
  { name: "browser_stats", description: "Local load-time stats per engine (webkit / bun) from the browser's stats file. Nothing is sent anywhere.",
    inputSchema: { type: "object", properties: {} } },
]

tools.push(...controlTools)

const NO_JS = "call enable_agent_control (the user must allow Agent Control in the browser app), then retry with js:true"

async function fetchMd(u: string | undefined, js: unknown = "auto") {
  if (!u) throw new Error("url is missing. Pass the page address, for example {\"url\": \"https://example.com\"}")
  const read = { page: readPage, rendered: readRendered, reachable: renderReachable }
  const mode = js === true || js === "true" ? true : js === false || js === "false" ? false : "auto"
  let url: URL
  try { url = new URL(u) } catch { throw new Error("url must start with http(s)://") }
  if (!/^https?:$/.test(url.protocol)) throw new Error("url must start with http(s)://")
  await guardUrl(url)   // agent-chosen URL: no localhost, private or metadata hosts (BROWSER_ALLOW_PRIVATE_FETCH=1 turns it off)
  let r: Read, note = ""
  if (mode === true) {
    try { r = await read.rendered(url, { guard: true }) } catch (e) { if (e instanceof RenderUnavailable) throw new Error("js:true needs Agent Control, which is not available: " + NO_JS); throw e }
  } else {
    r = await read.page(url, { rewriteLinks: false, guard: true })
    if (mode === "auto" && r.textLen < 800 && read.reachable()) {
      try { r = await read.rendered(url, { guard: true }) }
      catch (e) { if (!(e instanceof RenderUnavailable)) note = "> Note: rendering with JavaScript failed (" + String(e).slice(0, 120) + "); showing the static result.\n\n" }
    }
  }
  let md = toMarkdown(r.html)
  if (md.length > MAX) md = md.slice(0, MAX) + "\n\n[truncated at " + MAX + " chars]"
  if (r.truncated) md += "\n\n[page body truncated at " + MAX_BODY / 1048576 + " MB]"
  const head = r.rendered ? "(rendered with JavaScript in the browser app)\n\n" : ""
  const warn = !r.rendered && r.textLen < 800 && mode !== false
    ? "> Note: very little text found; this page probably needs JavaScript, so the content may be incomplete. To render it: " + NO_JS + ". Or use open_in_browser to see it in WebKit.\n\n"
    : !r.rendered && r.textLen < 800 ? "> Note: very little text found; this page probably needs JavaScript (js:false, so it was not rendered). Retry with js:true or js:\"auto\" (needs Agent Control: call enable_agent_control), or use open_in_browser.\n\n" : ""
  return `# ${r.finalUrl.href}\n\n${head}${note}${warn}${md}`
}

async function call(name: string, a: any): Promise<string | { text: string; image: { data: string; mimeType: string } }> {
  if (isControlTool(name)) return callControl(name, a)
  if (name === "fetch_page") return fetchMd(a.url == null ? undefined : String(a.url), a.js)
  if (name === "search") { if (!a.query) throw new Error("query is missing. Pass the words to search for, for example {\"query\": \"reader mode\"}"); return fetchMd(SEARCH + encodeURIComponent(String(a.query)), a.js) }
  if (name === "open_in_browser") {
    const u = a.url ? String(a.url) : SEARCH + encodeURIComponent(String(a.query ?? ""))
    if (!/^https?:\/\//.test(u)) throw new Error("url must start with http(s)://")
    const p = Bun.spawn(["open", "flisk-browser://open?url=" + encodeURIComponent(u)])
    const code = await p.exited
    if (code !== 0) throw new Error("`open` failed (exit " + code + "). Is the browser app built? Run mac/build.sh and open it once.")
    return "Opened in the browser app: " + u
  }
  if (name === "browser_stats") {
    let text = ""
    try { text = readFileSync(STATS, "utf8") } catch { return "No stats yet." }
    const g: Record<string, { n: number; ms: number; err: number }> = {}
    for (const l of text.split("\n").filter(Boolean)) {
      try { const o = JSON.parse(l); const e = (g[o.engine] ??= { n: 0, ms: 0, err: 0 }); e.n++; e.ms += o.ms; if (o.error || o.status >= 400) e.err++ } catch {}
    }
    return Object.entries(g).map(([k, v]) => `${k}: ${v.n} loads, avg ${Math.round(v.ms / v.n)} ms, ${v.err} errors`).join("\n") || "No stats yet."
  }
  throw new Error("unknown tool " + name)
}

const send = (o: unknown) => process.stdout.write(JSON.stringify(o) + "\n")
async function handle(m: any) {
  const { id, method, params } = m
  if (id === undefined) return // notification
  try {
    if (method === "initialize") return send({ jsonrpc: "2.0", id, result: { protocolVersion: params?.protocolVersion ?? "2024-11-05", capabilities: { tools: {} }, serverInfo: { name: "browser", version } } })
    if (method === "ping") return send({ jsonrpc: "2.0", id, result: {} })
    if (method === "tools/list") return send({ jsonrpc: "2.0", id, result: { tools } })
    if (method === "tools/call") {
      try { const out = await call(params.name, params.arguments ?? {}); const content = typeof out === "string" ? [{ type: "text", text: out }] : [{ type: "text", text: out.text }, { type: "image", data: out.image.data, mimeType: out.image.mimeType }]; return send({ jsonrpc: "2.0", id, result: { content } }) }
      catch (e) { return send({ jsonrpc: "2.0", id, result: { isError: true, content: [{ type: "text", text: String(e) }] } }) }
    }
    send({ jsonrpc: "2.0", id, error: { code: -32601, message: "method not found: " + method } })
  } catch (e) { send({ jsonrpc: "2.0", id, error: { code: -32603, message: String(e) } }) }
}
let buf = ""
process.stdin.setEncoding("utf8")
process.stdin.on("data", c => { buf += c; let i; while ((i = buf.indexOf("\n")) >= 0) { const line = buf.slice(0, i).trim(); buf = buf.slice(i + 1); if (line) try { handle(JSON.parse(line)) } catch {} } })
