// "Bun engine": fetch + strip + restyle. No JS, no CSS from the page. Runs on JavaScriptCore via Bun.
// Not a real browser engine (no layout/paint); a reader-style renderer. Tells the browser to fall back to WebKit when a page needs JS.
import { MAX_BODY, readPage, STYLE, TooManyRedirects } from "./reader"
const port = Number(process.env.PORT ?? 7777)
const esc = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#39;")
// The reader output is inert markup: no script, no framing, no outside connections except images.
const SEC = { "content-security-policy": "default-src 'none'; img-src * data:; style-src 'unsafe-inline'", "x-content-type-options": "nosniff" }
const R = (body: string, init: ResponseInit = {}) => new Response(body, { ...init, headers: { ...SEC, ...(init.headers as Record<string, string>) } })
// Only the app itself may use this port. A web page in any browser can aim a request at 127.0.0.1 (CSRF, DNS rebinding),
// and this server fetches whatever URL it is given, so refuse foreign Host headers, Origin-carrying requests and cross-site fetches.
const LOOPBACK_HOST = /^(127\.0\.0\.1|localhost|\[::1\])(:\d+)?$/i
const foreign = (req: Request) => !LOOPBACK_HOST.test(req.headers.get("host") ?? "") || req.headers.has("origin") || /^(cross-site|same-site)$/.test(req.headers.get("sec-fetch-site") ?? "")
// Started by the app with EXIT_WITH_PARENT=1: quit when the app dies (even by SIGKILL) instead of lingering on the port.
if (process.env.EXIT_WITH_PARENT === "1") {
  const p0 = process.ppid
  const pollMs = Number(process.env.BROWSER_PARENT_POLL_MS)
  setInterval(() => { if (process.ppid !== p0) process.exit(0) }, pollMs > 0 && Number.isFinite(pollMs) ? pollMs : 2000)
}

Bun.serve({
  port,
  hostname: "127.0.0.1",
  // The reader's upstream budget is 15 s (reader.ts AbortSignal.timeout). Bun's
  // 10 s default idle timeout would close a slow-request client before the 502
  // page built at 15 s can be delivered, so keep the connection a bit longer.
  idleTimeout: 20,
  async fetch(req) {
    if (foreign(req)) return R("Refused: this reader only answers the browser app on this computer. Requests from another site or host are not served.", { status: 403 })
    const t0 = performance.now()
    const target = new URL(req.url).searchParams.get("url")
    if (!target) return R("This is the browser reader. Ask it for a page with ?url=, for example /?url=https://example.com", { status: 400 })
    const page = (msg: string, status: number, href?: string) => R(`<!doctype html><meta charset=utf-8>${STYLE}<h1>Cannot open page</h1><p>${esc(msg)}</p>${href ? `<p><a href="${esc(href)}">${esc(href)}</a></p>` : ""}`,
      { status, headers: { "content-type": "text/html; charset=utf-8", "x-engine-fallback": "error" } })
    let base: URL
    try { base = new URL(target) } catch { return page("That is not a web address. Give the whole address, starting with https://, for example /?url=https://example.com", 400) }
    if (!/^https?:$/.test(base.protocol)) return page(`The reader only opens http:// and https:// addresses, not ${base.protocol.replace(/:$/, "")}://. Use a web address instead.`, 400)
    const fail = (msg: string, status: number) => page(msg, status, base.href)
    try {
      const r = await readPage(base, { rewriteLinks: true })
      if (r.truncated) return fail(`The page is larger than ${MAX_BODY / 1048576} MB, so it was not read. Open it in the browser instead.`, 413)
      const headers: Record<string, string> = { "content-type": "text/html; charset=utf-8", "x-engine-ms": (performance.now() - t0).toFixed(0), "x-text-len": String(r.textLen), "x-scripts": String(r.scripts) }
      if (r.textLen < 800) headers["x-engine-fallback"] = "js-needed"
      return R(r.html, { headers })
    } catch (e) {
      if (e instanceof TooManyRedirects) return fail("This page redirected too many times, so it was not read. Open it in the browser instead.", 508)
      console.error("read failed:", base.href, String(e)); return fail(String(e).replace(/^.*?: /, ""), 502)
    }
  },
})
console.log("bun engine on http://127.0.0.1:" + port)
