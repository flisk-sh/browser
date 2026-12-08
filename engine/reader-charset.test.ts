import { test, expect, beforeAll, afterAll } from "bun:test"
import { readPage } from "./reader"
// A page that declares a non-UTF-8 charset must come out readable, not as replacement characters.
let web: ReturnType<typeof Bun.serve>
beforeAll(() => {
  web = Bun.serve({ port: 0, hostname: "127.0.0.1", fetch: req => {
    const p = new URL(req.url).pathname
    if (p === "/header") return new Response(Buffer.from("<html><head><title>Caf\xe9</title></head><body><p>Caf\xe9 cr\xe8me</p></body></html>", "latin1"), { headers: { "content-type": "text/html; charset=windows-1252" } })
    if (p === "/meta") return new Response(Buffer.from('<html><head><meta charset="iso-8859-1"><title>Caf\xe9</title></head><body><p>Caf\xe9 cr\xe8me</p></body></html>', "latin1"), { headers: { "content-type": "text/html" } })
    return new Response("<html><body><p>Café €</p></body></html>", { headers: { "content-type": "text/html; charset=utf-8" } })
  } })
})
afterAll(() => web.stop(true))
const base = () => `http://127.0.0.1:${web.port}`
test("a page with a windows-1252 charset header is decoded, not mangled", async () => {
  const r = await readPage(new URL(base() + "/header"), { rewriteLinks: false })
  expect(r.html).toContain("Café crème")
  expect(r.html).not.toContain("�")
})
test("a page with a charset meta tag and no header is decoded", async () => {
  const r = await readPage(new URL(base() + "/meta"), { rewriteLinks: false })
  expect(r.html).toContain("Café crème")
  expect(r.html).not.toContain("�")
})
test("utf-8 pages are unchanged", async () => {
  const r = await readPage(new URL(base() + "/utf8"), { rewriteLinks: false })
  expect(r.html).toContain("Café €")
})
