import { test, expect, beforeAll, afterAll } from "bun:test"
import { readPage } from "./reader"
// The stripped page is shown by the app and must carry no script-capable markup or javascript: URLs.
const BAD = `<html><body><frameset><frame src="javascript:alert(1)"></frameset><base href="http://evil/">
<map><area href="javascript:alert(2)"></map><portal src="http://evil/"></portal>
<a href="java&#9;script:alert(3)">t</a><a href=" JaVaScRiPt:alert(4)">u</a><a href="data:text/html,x">v</a><a href="vbscript:x">w</a>
<a href="/ok">ok</a><a href="#f">frag</a><a href="mailto:a@b.c">mail</a><img src="data:image/png;base64,AA"><img src="javascript:alert(5)">
<p>${"word ".repeat(10)}</p></body></html>`
let web: any
beforeAll(() => { web = Bun.serve({ port: 0, hostname: "127.0.0.1", fetch: req => new Response(new URL(req.url).pathname === "/big" ? "<p>" + "a".repeat(6 * 1024 * 1024) : BAD, { headers: { "content-type": "text/html" } }) }) })
afterAll(() => web.stop(true))
for (const rewriteLinks of [true, false]) {
  test("reader strips script-capable markup (rewriteLinks=" + rewriteLinks + ")", async () => {
    const { html } = await readPage(new URL(`http://127.0.0.1:${web.port}/`), { rewriteLinks })
    expect(html).not.toMatch(/<(frame|frameset|base|area|portal|embed|object)\b/i)
    expect(html).not.toMatch(/javascript:|vbscript:|data:text|evil/i)
    expect(html).not.toMatch(/script\s*:/i)
    expect(html).toContain(rewriteLinks ? "mailto%3Aa%40b.c" : "mailto:a@b.c")
    expect(html).toContain("data:image/png")   // images may use data: URLs
  })
}
test("reader caps the upstream body", async () => {
  const r = await readPage(new URL(`http://127.0.0.1:${web.port}/big`), { rewriteLinks: false })
  expect(r.truncated).toBe(true)
  expect(r.html.length).toBeLessThan(5.5 * 1024 * 1024)
})
