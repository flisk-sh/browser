import { expect, test } from "bun:test"
import { readdirSync, readFileSync } from "node:fs"

// The reader engine and the update check must find Bun like the terminal pane does (Harness.searchDirs), not at one fixed path.
const dir = new URL(".", import.meta.url).pathname
const swift = readdirSync(dir).filter(f => f.endsWith(".swift"))

test("no Swift file launches Bun from a hardcoded ~/.bun/bin/bun", () => {
  const bad = swift.filter(f => /NSHomeDirectory\(\)\s*\+\s*"\/\.bun\/bin\/bun"/.test(readFileSync(dir + f, "utf8")))
  expect(bad).toEqual([])
})

test("startEngine resolves Bun with TerminalPane.bunPath and turns bunMode off without it", () => {
  const src = readFileSync(dir + "Browser.swift", "utf8")
  const body = src.slice(src.indexOf("func startEngine()"), src.indexOf("@objc func toggleEngine"))
  expect(body).toContain("TerminalPane.bunPath()")
  expect(body).toContain("bunMode = false")
  expect(body).not.toContain("try? p.run()")
})
