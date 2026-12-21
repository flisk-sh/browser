// Measures how many characters each MCP tool returns for the same page (outline, accessibility tree, page text, screenshot as base64).
// Needs the browser app running with Agent Control allowed. Run: bun docs/bench/agent-evidence.ts
import { spawn } from "bun"
const p = spawn([process.execPath, new URL("../../engine/mcp.ts", import.meta.url).pathname], { stdin: "pipe", stdout: "pipe" })
let id = 0; const pend = new Map<number, (r: any) => void>(); let buf = ""
;(async () => { for await (const c of p.stdout) { buf += new TextDecoder().decode(c); let i; while ((i = buf.indexOf("\n")) >= 0) { const l = buf.slice(0, i); buf = buf.slice(i + 1); if (l.trim()) { const m = JSON.parse(l); pend.get(m.id)?.(m) } } } })().catch(e => { console.error(e); process.exit(1) })
const rpc = (method: string, params: any = {}) => new Promise<any>(r => { const i = ++id; pend.set(i, r); p.stdin.write(JSON.stringify({ jsonrpc: "2.0", id: i, method, params }) + "\n"); p.stdin.flush() })
await rpc("initialize", { protocolVersion: "2024-11-05", capabilities: {}, clientInfo: { name: "t", version: "0" } })
const call = async (name: string, args: any = {}) => { const t0 = performance.now(); const r = await rpc("tools/call", { name, arguments: args }); return { ms: Math.round(performance.now() - t0), r } }
const size = (r: any) => (r.result?.content ?? []).reduce((n: number, c: any) => n + (c.text?.length ?? c.data?.length ?? 0), 0)
const out: any[] = []
for (const url of ["https://example.com/", "https://news.ycombinator.com/", "https://en.wikipedia.org/wiki/WebKit"]) {
  const o = await call("open_tab", { url }); const txt = o.r.result?.content?.[0]?.text ?? ""
  let tab = ""; try { tab = JSON.parse(txt).tab } catch { out.push({ url, error: txt.slice(0, 200) }); continue }
  await call("wait_for", { tab, network_idle: true, timeout_ms: 8000 })
  const row: any = { url }
  for (const [n, a] of [["get_dom_outline", { tab }], ["accessibility_snapshot", { tab }], ["page_text", { tab }], ["screenshot", { tab }]] as any) { const c = await call(n, a); row[n] = { chars: size(c.r), ms: c.ms, err: c.r.result?.isError ?? false } }
  await call("close_tab", { tab }); out.push(row)
}
console.log(JSON.stringify(out, null, 1)); p.kill()
