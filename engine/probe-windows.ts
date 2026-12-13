// Prints which Bun/OS capabilities the engine needs work on this platform. Never fails: it only reports.
import { mkdtempSync, rmSync } from "fs"
import { tmpdir } from "os"
import { join } from "path"

const results: Record<string, string> = {}
async function probe(name: string, fn: () => Promise<string | void> | string | void) {
  try { await fn(); results[name] = "ok" }
  catch (e: any) { results[name] = "FAIL: " + String(e?.message ?? e).split("\n")[0] }
}

await probe("unix-socket listen/connect", async () => {
  const dir = mkdtempSync(join(tmpdir(), "probe-"))
  const sock = join(dir, "p.sock")
  let server: any, client: any
  try {
    const got = new Promise<string>((resolve, reject) => {
      setTimeout(() => reject(new Error("timeout")), 5000)
      server = Bun.listen({ unix: sock, socket: { data(s, d) { s.write("pong"); resolve(Buffer.from(d).toString()) }, open() {}, close() {}, error() {} } })
    })
    const reply = new Promise<string>((resolve, reject) => {
      setTimeout(() => reject(new Error("timeout")), 5000)
      Bun.connect({ unix: sock, socket: { open(s) { s.write("ping") }, data(s, d) { resolve(Buffer.from(d).toString()) }, close() {}, error(_s, e) { reject(e) } } }).then(c => { client = c }, reject)
    })
    await Promise.all([got, reply]) // both observed: a lone rejection cannot interrupt the report
  } finally {
    try { client?.end() } catch {}
    try { server?.stop(true) } catch {}
    try { rmSync(dir, { recursive: true, force: true }) } catch {}
  }
})

await probe("Bun.spawn terminal pty", async () => {
  const cmd = process.platform === "win32" ? ["cmd", "/c", "echo hi"] : ["echo", "hi"]
  const T = (Bun as any).Terminal
  if (!T) throw new Error("Bun.Terminal unavailable in Bun " + Bun.version)
  let out = ""
  const proc = (Bun as any).spawn(cmd, { terminal: { cols: 80, rows: 24, data(_t: any, d: any) { out += Buffer.from(d).toString() } } })
  await proc.exited
  if (!out.includes("hi")) throw new Error("no pty output")
})

await probe("process.ppid", () => {
  if (!(process.ppid > 0)) throw new Error("ppid=" + process.ppid)
})

if (process.platform !== "win32") results.taskkill = "n/a (Windows only)"
else await probe("taskkill", async () => {
  const sleeper = Bun.spawn(["ping", "-n", "30", "127.0.0.1"], { stdout: "ignore" })
  const kill = Bun.spawn(["taskkill", "/PID", String(sleeper.pid), "/T", "/F"], { stdout: "ignore", stderr: "ignore" })
  const code = await kill.exited
  await Promise.race([sleeper.exited, new Promise((_, r) => setTimeout(() => r(new Error("process survived")), 5000))])
  if (code !== 0) throw new Error("exit " + code)
})

console.log("platform:", process.platform, "bun:", Bun.version)
for (const [k, v] of Object.entries(results)) console.log(`${k}: ${v}`)
process.exit(0)
