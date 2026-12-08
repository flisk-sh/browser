import { test, expect, beforeAll, afterAll, describe } from "bun:test"
import { classify, guardUrl } from "./netguard"
import { readPage } from "./reader"

const blocked = ["127.0.0.1", "127.255.255.254", "10.0.0.1", "172.16.0.1", "172.31.255.255", "192.168.1.1", "169.254.169.254", "100.64.0.1", "100.127.255.255", "0.0.0.0", "224.0.0.1", "255.255.255.255",
  "::1", "::", "fc00::1", "fd12:3456::1", "fe80::1", "ff02::1", "::ffff:127.0.0.1", "::ffff:7f00:1", "::ffff:10.0.0.1", "::ffff:169.254.169.254", "64:ff9b::7f00:1", "::127.0.0.1"]
const pub = ["8.8.8.8", "172.32.0.1", "172.15.255.255", "100.128.0.1", "100.63.255.255", "11.0.0.1", "169.253.0.1", "2606:4700:4700::1111", "::ffff:8.8.8.8", "2001:4860:4860::8888"]
for (const ip of blocked) test("classify blocks " + ip, () => expect(classify(ip)).toBeTruthy())
for (const ip of pub) test("classify allows " + ip, () => expect(classify(ip)).toBeNull())
test("classify rejects unparsable input", () => expect(classify("not-an-ip")).toBeTruthy())

const names = ["localhost", "foo.localhost", "printer.local", "db.internal", "FOO.Internal."]
for (const h of names) test("guardUrl refuses name " + h, async () => { await expect(guardUrl(new URL("http://" + h + "/"))).rejects.toThrow(/BROWSER_ALLOW_PRIVATE_FETCH=1/) })
test("guardUrl refuses bare IPs and bracketed IPv6", async () => {
  for (const u of ["http://127.0.0.1/", "http://2130706433/", "http://[::1]/", "http://[fe80::1]/", "http://169.254.169.254/latest/meta-data/"]) await expect(guardUrl(new URL(u))).rejects.toThrow(/refusing/)
})
test("guardUrl refuses a name when any resolved address is private", async () => {
  await expect(guardUrl(new URL("http://mixed.example/"), async () => ["8.8.8.8", "10.0.0.5"])).rejects.toThrow(/10\.0\.0\.5/)
})
test("guardUrl allows a public name", async () => { await guardUrl(new URL("http://ok.example/"), async () => ["8.8.8.8", "2606:4700:4700::1111"]) })
test("env override turns the guard off", async () => {
  process.env.BROWSER_ALLOW_PRIVATE_FETCH = "1"
  try { await guardUrl(new URL("http://127.0.0.1/")) } finally { delete process.env.BROWSER_ALLOW_PRIVATE_FETCH }
})

let web: any
beforeAll(() => {
  web = Bun.serve({ port: 0, hostname: "127.0.0.1", fetch: req => {
    const p = new URL(req.url).pathname
    if (p === "/redir") return new Response(null, { status: 302, headers: { location: `http://127.0.0.1:${web.port}/target` } })
    if (p === "/loop") return new Response(null, { status: 302, headers: { location: "/loop" } })
    return new Response("<p>" + "word ".repeat(10) + "</p>", { headers: { "content-type": "text/html" } })
  } })
})
afterAll(() => web.stop(true))
const at = (p: string) => new URL(`http://127.0.0.1:${web.port}${p}`)

test("guarded readPage refuses a loopback target up front", async () => {
  await expect(readPage(at("/target"), { rewriteLinks: false, guard: true })).rejects.toThrow(/BROWSER_ALLOW_PRIVATE_FETCH=1/)
})
test("guarded readPage refuses a redirect hop to loopback", async () => {
  // The first hop passes the check (stub resolver says public); the redirect target 127.0.0.1 is then checked for real.
  let n = 0
  const resolve = async (h: string) => (n++ === 0 ? ["8.8.8.8"] : [h])
  await expect(readPage(at("/redir"), { rewriteLinks: false, guard: true, resolve })).rejects.toThrow(/redirect.*BROWSER_ALLOW_PRIVATE_FETCH=1/s)
})
test("env override lets a guarded readPage follow the redirect", async () => {
  process.env.BROWSER_ALLOW_PRIVATE_FETCH = "1"
  try { expect((await readPage(at("/redir"), { rewriteLinks: false, guard: true })).textLen).toBeGreaterThan(0) } finally { delete process.env.BROWSER_ALLOW_PRIVATE_FETCH }
})
test("guarded readPage stops after 5 redirects", async () => {
  process.env.BROWSER_ALLOW_PRIVATE_FETCH = "1"
  try { await expect(readPage(at("/loop"), { rewriteLinks: false, guard: true })).rejects.toThrow(/too many redirects/) } finally { delete process.env.BROWSER_ALLOW_PRIVATE_FETCH }
})
test("unguarded readPage still reads localhost (the app's own reader)", async () => {
  const r = await readPage(at("/redir"), { rewriteLinks: false })
  expect(r.textLen).toBeGreaterThan(0)
})

test("MCP fetch_page refuses localhost end to end and names the override", async () => {
  const p = Bun.spawn([process.execPath, import.meta.dir + "/mcp.ts"], { stdin: "pipe", stdout: "pipe", stderr: "ignore", env: { ...process.env, BROWSER_ALLOW_PRIVATE_FETCH: "" } })
  p.stdin.write(JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "fetch_page", arguments: { url: `http://127.0.0.1:${web.port}/`, js: false } } }) + "\n"); p.stdin.flush()
  const line = (await p.stdout.getReader().read()).value
  p.kill()
  const r = JSON.parse(new TextDecoder().decode(line))
  expect(r.result.isError).toBe(true)
  expect(r.result.content[0].text).toContain("BROWSER_ALLOW_PRIVATE_FETCH=1")
})

import { pinned } from "./netguard"
describe("pinned", () => {
  test("rewrites host to the checked IP and keeps Host + TLS name", () => {
    const p = pinned(new URL("https://example.com:8443/a?b=1"), "93.184.216.34")
    expect(p.url.href).toBe("https://93.184.216.34:8443/a?b=1")
    expect(p.headers.host).toBe("example.com:8443")
    expect(p.tls?.serverName).toBe("example.com")
  })
  test("brackets IPv6, no pin for literals", () => {
    expect(pinned(new URL("http://a.test/"), "2606:4700::1").url.hostname).toBe("[2606:4700::1]")
    expect(pinned(new URL("http://1.2.3.4/"), undefined).headers).toEqual({})
  })
  test("guardUrl returns the first checked address", async () => {
    expect(await guardUrl(new URL("http://a.test/"), async () => ["93.184.216.34"])).toBe("93.184.216.34")
  })
})
