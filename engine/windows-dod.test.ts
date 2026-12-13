import { expect, test } from "bun:test"
import { existsSync, readFileSync } from "node:fs"
import { join } from "node:path"

const file = join(import.meta.dir, "..", "docs", "windows-dod.md")

test("windows-dod.md exists", () => {
  expect(existsSync(file)).toBe(true)
})

for (const name of ["Reader", "MCP", "Control", "Terminal"]) {
  test(`windows-dod.md has a ${name} section stating how it is proven`, () => {
    const text = readFileSync(file, "utf8")
    const m = text.match(new RegExp(`^## ${name}\\s*$([\\s\\S]*?)(?=^## |$(?![\\s\\S]))`, "m"))
    expect(m).not.toBeNull()
    expect(m![1]).toMatch(/Proven by:.*windows-latest/)
  })
}
