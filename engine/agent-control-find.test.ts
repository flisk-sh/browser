import { expect, test } from "bun:test"
import { readFileSync } from "node:fs"

// Loads the page-side Agent Control helpers (mac/AgentControlJS.swift) against a tiny fake DOM and counts innerText reads.
const src = readFileSync(new URL("../mac/AgentControlJS.swift", import.meta.url), "utf8")
const js = src.slice(src.indexOf('#"""\n') + 5, src.lastIndexOf('"""#'))

function load(count: number, matchAt: number) {
  let reads = 0
  const els: any[] = []
  for (let i = 0; i < count; i++) {
    const text = i === matchAt ? "Merge pull request" : "filler " + i
    const attrs: Record<string, string> = {}
    els.push({
      tagName: "DIV", nodeType: 1, textContent: text, title: "", labels: null,
      get innerText() { reads++; return text },
      getAttribute: (k: string) => attrs[k] ?? null,
      hasAttribute: (k: string) => k in attrs,
      getBoundingClientRect: () => ({ x: 0, y: 0, width: 1, height: 1 }),
    })
  }
  const g: any = {
    document: { querySelectorAll: () => els, getElementById: () => null, readyState: "complete" },
    location: { href: "https://x.test/" },
    console: { error() {}, warn() {} },
    addEventListener() {}, MutationObserver: class { observe() {} },
    XMLHttpRequest: { prototype: { open() {}, send() {} } },
  }
  g.window = g
  new Function(...Object.keys(g), js)(...Object.values(g))
  return { fb: g.window.__fb, reads: () => reads, els }
}

test("find by name reads innerText only for elements the textContent prefilter keeps", () => {
  const { fb, reads, els } = load(2000, 1500)
  const out = fb.find({ name: "merge" })
  expect(out).toEqual([els[1500]])
  expect(reads()).toBeLessThanOrEqual(1)
})

test("find by text reads innerText only for matches", () => {
  const { fb, reads, els } = load(2000, 7)
  expect(fb.find({ text: "merge pull" })).toEqual([els[7]])
  expect(reads()).toBeLessThanOrEqual(1)
})
