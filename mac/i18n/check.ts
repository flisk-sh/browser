// Validates the interface catalogs. Run: bun mac/i18n/check.ts   (build.sh runs it; errors fail the build, gaps only warn)
import { readdirSync, readFileSync } from "fs"
import { dirname, join } from "path"
import { fileURLToPath } from "url"

const dir = dirname(fileURLToPath(import.meta.url))
const ph = (s: string) => [...s.matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort((a, b) => a.localeCompare(b)).join(",")
const read = (f: string) => JSON.parse(readFileSync(join(dir, f), "utf8"))
const en = read("en.json")
const enKeys = Object.keys(en).filter((k) => k !== "_meta")
const dialogKeys = enKeys.filter((k) => /^(import|profile|passwords|flisk)\./.test(k)
  || ["menu.import", "dlg.new_profile", "dlg.new_profile_info"].includes(k))
const missingDialogKeys = new Map<string, string[]>()
const skipped: string[] = []
let errors = 0, n = 0, dups = 0
const report: string[] = []
for (const f of readdirSync(dir).filter((f) => f.endsWith(".json") && !f.startsWith("greetings") && f !== "fallbacks.json" && f !== "en.json")) {
  let d: any
  try { d = read(f) } catch (e) { console.error(`${f}: invalid JSON`); errors++; continue }
  const m = d._meta
  if (!m || !m.code) { skipped.push(f); continue }   // a draft without _meta.code: the app ignores it, so it is reported, not shipped as a language
  const missingMeta = ["code", "name", "native", "rtl", "tier"].filter((k) => m[k] === undefined || m[k] === "")
  if (missingMeta.length) { console.error(`${f}: _meta missing ${missingMeta.join(", ")}`); errors++ }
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
  const missing = dialogKeys.filter((k) => !Object.hasOwn(d, k)).join(", ")
  if (missing) {
    const codes = missingDialogKeys.get(missing) ?? []
    codes.push(m.code)
    missingDialogKeys.set(missing, codes)
  }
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
for (const [missing, codes] of missingDialogKeys) {
  console.warn(`${codes.join(", ")}: missing import/profile strings (English fallback): ${missing}`)
}
report.forEach((r) => console.log("  " + r))
process.exit(errors ? 1 : 0)
