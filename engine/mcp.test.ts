import { expect, test } from "bun:test"
import { join } from "path"
import { version } from "../package.json"

test("initialize reports the package version", async () => {
  const request = JSON.stringify({ jsonrpc: "2.0", id: 1, method: "initialize" }) + "\n"
  const child = Bun.spawn([process.execPath, join(import.meta.dir, "mcp.ts")], {
    stdin: new Blob([request]),
    stdout: "pipe",
    stderr: "pipe",
  })
  const [code, stdout, stderr] = await Promise.all([child.exited, child.stdout.text(), child.stderr.text()])

  expect(code).toBe(0)
  expect(stderr).toBe("")
  expect(JSON.parse(stdout)).toMatchObject({ id: 1, result: { serverInfo: { version } } })
})
