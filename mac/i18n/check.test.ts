import { expect, test } from "bun:test"
import { copyFileSync, mkdtempSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"

test("validates catalogs from a directory with spaces", () => {
  const dir = mkdtempSync(join(tmpdir(), "browser catalog check-"))
  try {
    const script = join(dir, "check.ts")
    copyFileSync(join(import.meta.dir, "check.ts"), script)
    writeFileSync(join(dir, "en.json"), JSON.stringify({ greeting: "Hello {name}" }))
    const catalog = join(dir, "fr.json")
    const metadata = { code: "fr", name: "French", native: "Français", rtl: false, tier: "test" }
    writeFileSync(catalog, JSON.stringify({ _meta: metadata, greeting: "Bonjour {name}" }))

    const valid = Bun.spawnSync([process.execPath, script])
    expect(valid.stderr.toString()).toBe("")
    expect(valid.exitCode).toBe(0)
    expect(valid.stdout.toString()).toContain("fr: 1/1 keys")

    writeFileSync(catalog, JSON.stringify({ _meta: metadata, greeting: "Bonjour" }))
    const invalid = Bun.spawnSync([process.execPath, script])
    expect(invalid.exitCode).toBe(1)
    expect(invalid.stderr.toString()).toContain("fr.json: placeholders differ for greeting")
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test("reports untranslated import and profile keys without rejecting English fallback", () => {
  const dir = mkdtempSync(join(tmpdir(), "browser dialog catalogs-"))
  try {
    const script = join(dir, "check.ts")
    copyFileSync(join(import.meta.dir, "check.ts"), script)
    writeFileSync(join(dir, "en.json"), JSON.stringify({
      "import.source": "Source browser",
      "profile.name": "Name",
      "passwords.forget": "Delete Saved Passwords",
      "flisk.failed": "Sign-in did not finish",
    }))
    const catalog = join(dir, "fr.json")
    const metadata = { code: "fr", name: "French", native: "Français", rtl: false, tier: "test" }
    writeFileSync(catalog, JSON.stringify({ _meta: metadata, "profile.name": "Nom" }))

    const checked = Bun.spawnSync([process.execPath, script])
    expect(checked.exitCode).toBe(0)
    const warnings = checked.stderr.toString()
    expect(warnings).toContain("fr: missing import/profile strings (English fallback)")
    expect(warnings).toContain("import.source")
    expect(warnings).toContain("passwords.forget")
    expect(warnings).toContain("flisk.failed")
    expect(warnings).not.toContain("profile.name")
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
