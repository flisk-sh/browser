import { test, expect } from "bun:test"
import { readFileSync } from "fs"
import { join } from "path"

// The Windows workflow is delivered as a patch (it stays out of .github/). The patch must keep the pieces that make it meaningful.
const patch = readFileSync(join(import.meta.dir, "..", "docs", "windows-ci.patch"), "utf8")

test("patch creates the windows workflow", () => {
  expect(patch).toContain(".github/workflows/windows.yml")
})
test("runs on windows-latest with setup-bun", () => {
  expect(patch).toContain("windows-latest")
  expect(patch).toContain("oven-sh/setup-bun")
})
test("runs the probe and bun test", () => {
  expect(patch).toContain("bun engine/probe-windows.ts")
  expect(patch).toContain("bun test")
})
test("triggers on the repo's default branch and keeps read-only permissions", () => {
  expect(patch).toContain("branches: [initial]")
  expect(patch).not.toContain("branches: [main]")
  expect(patch).toContain("contents: read")
})
test("the probe is run before the tests", () => {
  expect(patch.indexOf("bun engine/probe-windows.ts")).toBeLessThan(patch.indexOf("run: bun test"))
})
test("the probe reports taskkill only where it can run it", () => {
  const out = Bun.spawnSync([process.execPath, join(import.meta.dir, "probe-windows.ts")]).stdout.toString()
  if (process.platform === "win32") expect(out).toMatch(/^taskkill: (ok|FAIL)/m)
  else expect(out).toContain("taskkill: n/a (Windows only)")
})
