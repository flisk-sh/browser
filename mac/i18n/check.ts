// Validates the interface catalogs. Run: bun mac/i18n/check.ts   (build.sh runs it; errors fail the build, gaps only warn)
import { readdirSync, readFileSync } from "fs"
import { dirname, join } from "path"
import { fileURLToPath } from "url"

const dir = dirname(fileURLToPath(import.meta.url))
const ph = (s: string) => [...s.matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort().join(",")
const read = (f: string) => JSON.parse(readFileSync(join(dir, f), "utf8"))
const en = read("en.json")
const enKeys = Object.keys(en).filter((k) => k !== "_meta")
const skipped: string[] = []
let errors = 0, n = 0, dups = 0
const report: string[] = []
for (const f of readdirSync(dir).filter((f) => f.endsWith(".json") && !f.startsWith("greetings") && f !== "fallbacks.json" && f !== "en.json")) {
  let d: any
  try { d = read(f) } catch (e) { console.error(`${f}: invalid JSON`); errors++; continue }
  const m = d._meta
  if (!m || !m.code) { skipped.push(f); continue }   // a draft without _meta.code: the app ignores it, so it is reported, not shipped as a language
  if (!m || !m.code || !m.native || m.rtl === undefined || !m.tier) { console.error(`${f}: _meta needs code, name, native, rtl, tier`); errors++ }
  if (m && m.code + ".json" !== f) { console.error(`${f}: _meta.code is ${m.code}`); errors++ }
  let have = 0
  for (const [k, v] of Object.entries(d)) {
    if (k === "_meta") continue
    if (!(k in en)) { console.error(`${f}: key not in en.json: ${k}`); errors++; continue }
    if (ph(v as string) !== ph(en[k])) { console.error(`${f}: placeholders differ for ${k}: ${v}`); errors++ }
    have++
  }
  n++
  report.push(`${m?.code}: ${have}/${enKeys.length} keys (${Math.round((100 * have) / enKeys.length)}%), tier ${m?.tier}; missing keys fall back to English`)
}
const g: any[] = []
for (const f of readdirSync(dir).filter((f) => f.startsWith("greetings") && f.endsWith(".json")).sort()) {
  try { const d = read(f); g.push(...(Array.isArray(d) ? d : d.entries)) } catch { console.error(`${f}: invalid JSON`); errors++ }
}
const seen = new Set<string>()
for (const e of g) {
  for (const k of ["code", "name", "native", "greeting", "rtl"]) if (e[k] === undefined) { console.error(`greetings: ${e.code ?? "?"} lacks ${k}`); errors++ }
  if (seen.has(String(e.code).toLowerCase())) { dups++; continue }   // merged and deduped at load time; the first entry wins
  seen.add(String(e.code).toLowerCase())
  const rtlScript = /[֐-ࣿ]/.test(e.greeting)
  if (rtlScript !== !!e.rtl) { console.error(`greetings: ${e.code} rtl flag disagrees with its script`); errors++ }
}
console.log(`i18n: ${enKeys.length} keys in en.json, ${n} other catalogs, ${seen.size} greetings (${dups} duplicates merged)`)
if (skipped.length) console.warn(`i18n: ${skipped.length} draft catalogs without _meta.code are ignored: ${skipped.join(", ")}`)
report.forEach((r) => console.log("  " + r))
process.exit(errors ? 1 : 0)
