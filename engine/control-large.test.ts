import { test, expect, afterAll } from "bun:test"
import { mkdtempSync, rmSync } from "fs"
import { tmpdir } from "os"
// A multi-megabyte reply arriving in 64 KB chunks must be read in linear time and parsed intact.
const dir = mkdtempSync(tmpdir() + "/ctl-large-")
const sock = dir + "/control.sock"
process.env.BROWSER_CONTROL_SOCK = sock
const { rpc } = await import("./control")

const payload = "abcdefghij".repeat(1_000_000) // 10 MB
const CHUNK = 64 * 1024

// write() may accept only part of the data: keep the rest and continue on drain, 64 KB per write call.
const pending = new WeakMap<object, Buffer>()
const pump = (s: any) => {
  let buf = pending.get(s) ?? Buffer.alloc(0)
  while (buf.length) {
    const piece = buf.subarray(0, CHUNK)
    const n = s.write(piece)
    buf = buf.subarray(Math.max(n, 0))
    if (n < piece.length) break
  }
  pending.set(s, buf)
}
const server = Bun.listen({
  unix: sock,
  socket: {
    data(s, d) {
      const q = JSON.parse(Buffer.from(d).toString().split("\n")[0])
      pending.set(s, Buffer.from(JSON.stringify({ ok: true, id: q.id, blob: payload }) + "\n"))
      pump(s)
    },
    drain(s) { pump(s) },
  },
})
afterAll(() => { server.stop(true); rmSync(dir, { recursive: true, force: true }) })

test("multi-megabyte reply in 64 KB chunks finishes quickly and intact", async () => {
  const t0 = performance.now()
  const r = await rpc({ op: "big" }, 30000)
  const ms = performance.now() - t0
  expect(r.ok).toBe(true)
  expect(r.blob.length).toBe(payload.length)
  expect(r.blob === payload).toBe(true)
  expect(ms).toBeLessThan(15000)
}, 40000)
