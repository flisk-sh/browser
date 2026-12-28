import { test, expect, beforeAll, afterAll, spyOn } from "bun:test"
import { MAX_REDIRECTS, readPage, TooManyRedirects } from "./reader"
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
for (const contentType of ["Text/HTML; charset=UTF-8", "Application/XHTML+XML"]) {
  test("reader accepts an HTML media type regardless of case: " + contentType, async () => {
    const origin = Bun.serve({ hostname: "127.0.0.1", port: 0, fetch: () => new Response("<p>fixture</p>", { headers: { "content-type": contentType } }) })
    try { expect((await readPage(new URL(origin.url), { rewriteLinks: false })).html).toContain("fixture") }
    finally { origin.stop(true) }
  })
}
for (const contentType of ["application/json; profile=html", "text/not-html"]) {
  test("reader refuses a non-HTML media type containing html: " + contentType, async () => {
    const origin = Bun.serve({ hostname: "127.0.0.1", port: 0, fetch: () => new Response("fixture", { headers: { "content-type": contentType } }) })
    try { await expect(readPage(new URL(origin.url), { rewriteLinks: false })).rejects.toThrow("Not an HTML page") }
    finally { origin.stop(true) }
  })
}
test("reader caps the upstream body", async () => {
  const r = await readPage(new URL(`http://127.0.0.1:${web.port}/big`), { rewriteLinks: false })
  expect(r.truncated).toBe(true)
  expect(r.html.length).toBeLessThan(5.5 * 1024 * 1024)
})

for (const redirect of [false, true]) {
  test(redirect ? "reader cancels the final redirect body at the hop limit" : "reader cancels a non-HTML body", async () => {
    const { promise: cancelled, resolve: cancel } = Promise.withResolvers<number>()
    const origin = Bun.serve({
      hostname: "127.0.0.1",
      port: 0,
      fetch(req) {
        const hop = Number(new URL(req.url).pathname.slice(1))
        if (redirect && hop < MAX_REDIRECTS) {
          return new Response(null, { status: 302, headers: { location: "/" + (hop + 1) } })
        }
        const body = new ReadableStream({
          start(controller) { controller.enqueue(new TextEncoder().encode("fixture")) },
          cancel() { cancel(performance.now()) },
        })
        return redirect
          ? new Response(body, { status: 302, headers: { location: "/unexpected" } })
          : new Response(body, { headers: { "content-type": "application/octet-stream" } })
      },
    })
    // Keep the final response reachable so collection cannot close the body for the reader.
    const fetchResponse = globalThis.fetch
    let response: Response | undefined
    const fetchSpy = spyOn(globalThis, "fetch").mockImplementation(async (...args: Parameters<typeof fetch>) => {
      response = await fetchResponse(...args)
      return response
    })
    let timer: ReturnType<typeof setTimeout> | undefined
    try {
      const start = performance.now()
      await expect(readPage(new URL("/0", origin.url), { rewriteLinks: false }))
        .rejects.toThrow(redirect ? TooManyRedirects : "Not an HTML page (application/octet-stream)")
      const end = await Promise.race([
        cancelled,
        new Promise<never>((_, reject) => { timer = setTimeout(() => reject(new Error("origin body stayed open for 1 s")), 1000) }),
      ])
      expect(end - start).toBeLessThan(1000)
      expect(response?.bodyUsed).toBe(true)
    } finally {
      fetchSpy.mockRestore()
      clearTimeout(timer)
      origin.stop(true)
    }
  })
}
