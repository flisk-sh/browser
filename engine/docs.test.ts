import { test, expect } from "bun:test"
import { readFileSync } from "fs"
import { join } from "path"

// Hard-coded test counts in prose go stale on every new test. Docs must say `bun test` instead.
const root = join(import.meta.dir, "..")
const docs = ["README.md", "ROADMAP.md", "ARCHITECTURE.md", "CONTRIBUTING.md", "AGENTS.md", "SECURITY.md", "mac/i18n/README.md"]
const countPattern = /\b\d+\s+(?:engine\s+|unit\s+|Bun\s+|smoke\s+)?tests?\b/gi

// Tool and catalog counts drift the same way: the tools are listed by tools/list, the catalogs by mac/i18n/.
const drifting = [
  countPattern,
  /\b\d+\s+(?:MCP\s+)?tools?\b/gi,
  /\b\d+\s+(?:interface\s+)?(?:catalogs?|languages)\b/gi,
  /\b\d+\s+(?:keys|entries|greetings|other)\b/gi,
]

test("docs state no hard-coded test, tool or catalog counts", () => {
  const hits: string[] = []
  for (const f of docs) {
    const text = readFileSync(join(root, f), "utf8")
    for (const pattern of drifting) {
      for (const m of text.matchAll(pattern)) {
        const line = text.slice(0, m.index).split("\n").length
        hits.push(`${f}:${line}: ${m[0]}`)
      }
    }
  }
  expect([...new Set(hits)]).toEqual([])
})
