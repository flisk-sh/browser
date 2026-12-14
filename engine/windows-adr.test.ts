import { expect, test } from "bun:test"
import { readFileSync } from "node:fs"
import { join } from "node:path"

const text = readFileSync(join(import.meta.dir, "..", "docs", "adr", "0003-windows-engine-stack.md"), "utf8")

test("ADR 0003 starts with its title", () => {
  expect(text).toMatch(/^# ADR 0003: /)
})

test("ADR 0003 has a Status line", () => {
  expect(text).toMatch(/^Status: \S+/m)
})

for (const name of ["Context", "Decision", "Consequences"]) {
  test(`ADR 0003 has a ${name} section`, () => {
    expect(text).toMatch(new RegExp(`^## ${name}\\s*$`, "m"))
  })
}

const areas: Record<string, RegExp[]> = {
  "control endpoint": [/AF_UNIX/, /%LOCALAPPDATA%\\browser/, /named pipe/i],
  "open-URL and app-running detection": [/\bstart\b/, /\btasklist\b/, /\bopen\b/, /\bpgrep\b/],
  "stats path": [/stats\.jsonl/, /%LOCALAPPDATA%/],
  "terminal": [/COMSPEC/, /pwsh/, /taskkill \/T \/F/, /ZDOTDIR/, /no Bun pty/i],
}
for (const [area, pats] of Object.entries(areas)) {
  test(`ADR 0003 names the ${area} decision`, () => {
    for (const p of pats) expect(text).toMatch(p)
  })
}
