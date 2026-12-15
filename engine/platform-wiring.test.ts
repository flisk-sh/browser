import { afterEach, expect, test } from "bun:test"
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "fs"
import { homedir, tmpdir } from "os"
import { dirname, join } from "path"
import { controlSock } from "./control"
import { statsPath } from "./platform"

const saved = { ...process.env }
afterEach(() => { for (const k of Object.keys(process.env)) if (!(k in saved)) delete process.env[k]; Object.assign(process.env, saved) })

function stub(platform: string, env: Record<string, string> = {}) {
  delete process.env.BROWSER_CONTROL_SOCK
  process.env.BROWSER_PLATFORM = platform
  Object.assign(process.env, env)
}

test("control endpoint is the Windows one on win32", () => {
  stub("win32", { LOCALAPPDATA: "C:\\Users\\a\\AppData\\Local" })
  expect(controlSock()).toBe("C:\\Users\\a\\AppData\\Local\\browser\\control.sock")
})

test("control endpoint is unchanged on darwin", () => {
  stub("darwin")
  expect(controlSock()).toBe(homedir() + "/Library/Application Support/browser/control.sock")
})

test("BROWSER_CONTROL_SOCK still overrides on every platform", () => {
  stub("win32")
  process.env.BROWSER_CONTROL_SOCK = "/tmp/x.sock"
  expect(controlSock()).toBe("/tmp/x.sock")
})

// mcp.ts is a stdio script, so run it as a child with the platform stubbed and a recording `cmd` / `open` on PATH.
async function mcp(platform: string, env: Record<string, string>, tool: string, args: object) {
  const bin = mkdtempSync(join(tmpdir(), "wiring-bin-"))
  const log = join(bin, "argv.txt")
  for (const name of ["cmd", "open"]) {
    writeFileSync(join(bin, name), `#!/bin/sh\nprintf '%s\\n' "$0" "$@" > "${log}"\n`)
    chmodSync(join(bin, name), 0o755)
  }
  const req = { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: tool, arguments: args } }
  const child = Bun.spawn([process.execPath, join(import.meta.dir, "mcp.ts")], {
    stdin: new Blob([JSON.stringify(req) + "\n"]), stdout: "pipe", stderr: "pipe",
    env: { ...process.env, BROWSER_PLATFORM: platform, BROWSER_CONTROL_SOCK: "", PATH: bin + ":" + process.env.PATH, ...env },
  })
  const out = await new Response(child.stdout).text()
  await child.exited
  let argv: string[] = []
  try { argv = readFileSync(log, "utf8").trim().split("\n").slice(1) } catch {}
  return { reply: JSON.parse(out.trim().split("\n")[0]), argv }
}

const posix = process.platform !== "win32"

test.skipIf(!posix)("open_in_browser spawns cmd /c start on win32", async () => {
  const { reply, argv } = await mcp("win32", {}, "open_in_browser", { url: "https://example.com/" })
  expect(reply.result.isError).toBeUndefined()
  expect(argv).toEqual(["/c", "start", "", "flisk-browser://open?url=" + encodeURIComponent("https://example.com/")])
})

test.skipIf(!posix)("open_in_browser spawns open on darwin", async () => {
  const { reply, argv } = await mcp("darwin", {}, "open_in_browser", { url: "https://example.com/" })
  expect(reply.result.isError).toBeUndefined()
  expect(argv).toEqual(["flisk-browser://open?url=" + encodeURIComponent("https://example.com/")])
})

test.skipIf(!posix)("browser_stats reads the Windows stats path on win32", async () => {
  const dir = mkdtempSync(join(tmpdir(), "wiring-local-"))
  const p = statsPath("win32", { LOCALAPPDATA: dir }, homedir())
  mkdirSync(dirname(p), { recursive: true })
  writeFileSync(p, JSON.stringify({ engine: "bun", ms: 100, status: 200 }) + "\n")
  try {
    const { reply } = await mcp("win32", { LOCALAPPDATA: dir }, "browser_stats", {})
    expect(reply.result.content[0].text).toBe("bun: 1 loads, avg 100 ms, 0 errors")
  } finally { rmSync(p, { force: true }); rmSync(dir, { recursive: true, force: true }) }  // on posix the backslash path is a stray file next to dir
})

test("stats path is unchanged on darwin", () => {
  expect(statsPath("darwin", {}, "/Users/a")).toBe("/Users/a/Library/Application Support/browser/stats.jsonl")
})
