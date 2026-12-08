// SSRF guard for the MCP tool paths only (fetch_page, search): the app's reader and the browser keep working with localhost.
import { lookup } from "node:dns/promises"

const parse4 = (s: string): number[] | null => {
  const m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(s)
  if (!m) return null
  const b = m.slice(1).map(Number)
  return b.every(x => x <= 255) ? b : null
}

/** 16 bytes of an IPv6 text address (with optional dotted-quad tail), or null. */
function parse6(s: string): number[] | null {
  s = s.replace(/^\[|\]$/g, "").split("%")[0]
  if (!s.includes(":")) return null
  let tail: number[] = []
  const dot = s.lastIndexOf(".")
  if (dot >= 0) {
    const i = s.lastIndexOf(":")
    const v4 = parse4(s.slice(i + 1))
    if (!v4) return null
    tail = v4
    s = s.slice(0, i + 1) + "0:0"
  }
  const halves = s.split("::")
  if (halves.length > 2) return null
  const grp = (p: string) => p === "" ? [] : p.split(":")
  const head = grp(halves[0]), rest = halves.length === 2 ? grp(halves[1]) : []
  const fill = 8 - head.length - rest.length
  if (halves.length === 1 ? head.length !== 8 : fill < 1) return null
  const groups = [...head, ...Array(halves.length === 2 ? fill : 0).fill("0"), ...rest]
  if (groups.some(g => !/^[0-9a-f]{1,4}$/i.test(g))) return null
  const out = groups.flatMap(g => { const n = parseInt(g, 16); return [n >> 8, n & 255] })
  if (tail.length) out.splice(12, 4, ...tail)
  return out
}

function why4(b: number[]): string | null {
  const [a, c] = b
  if (a === 0) return "unspecified or this-network address"
  if (a === 127) return "loopback address"
  if (a === 10 || (a === 172 && c >= 16 && c <= 31) || (a === 192 && c === 168)) return "private (RFC1918) address"
  if (a === 169 && c === 254) return "link-local or cloud metadata address"
  if (a === 100 && c >= 64 && c <= 127) return "carrier-grade NAT address (100.64.0.0/10)"
  if (a >= 224) return "multicast, reserved or broadcast address"
  return null
}

/** Why an IP literal must not be fetched from an agent-chosen URL, or null when it is public. */
export function classify(ip: string): string | null {
  const v4 = parse4(ip)
  if (v4) return why4(v4)
  const b = parse6(ip)
  if (!b) return "not a valid IP address"
  const zero = (n: number) => b.slice(0, n).every(x => x === 0)
  if (zero(15) && b[15] <= 1) return b[15] ? "loopback address" : "unspecified address"
  if (zero(10) && b[10] === 255 && b[11] === 255) { const r = why4(b.slice(12)); return r && "IPv4-mapped " + r }
  if (zero(12)) { const r = why4(b.slice(12)); return r && "IPv4-compatible " + r }
  if (b[0] === 0 && b[1] === 0x64 && b[2] === 0xff && b[3] === 0x9b && b.slice(4, 12).every(x => x === 0)) { const r = why4(b.slice(12)); return r && "NAT64 " + r }
  if ((b[0] & 0xfe) === 0xfc) return "unique-local (ULA) IPv6 address"
  if (b[0] === 0xfe && (b[1] & 0xc0) === 0x80) return "link-local IPv6 address"
  if (b[0] === 0xff) return "multicast address"
  return null
}

export const GUARD_OFF = "BROWSER_ALLOW_PRIVATE_FETCH"
const hint = " Set " + GUARD_OFF + "=1 to turn this check off for a run."
export type Resolver = (host: string) => Promise<string[]>
const dnsAll: Resolver = async h => (await lookup(h, { all: true })).map(a => a.address)

/** Throws a clear error when the URL's host is, or resolves to, a non-public address. Call before every request and on every redirect hop. */
export async function guardUrl(url: URL, resolve: Resolver = dnsAll): Promise<string | undefined> {
  if (process.env[GUARD_OFF] === "1") return undefined
  const host = url.hostname.replace(/^\[|\]$/g, "").toLowerCase().replace(/\.$/, "")
  const refuse = (what: string) => new Error(`refusing to fetch ${url.href}: ${what}.${hint}`)
  if (/(^|\.)(local|internal|localhost)$/.test(host)) throw refuse(`host name ${host} is local or internal`)
  const literal = parse4(host) || host.includes(":")
  let addrs: string[]   // dns lookup of an IP literal returns the literal itself, so one path covers both
  try { addrs = await resolve(host) } catch (e) { throw new Error(`cannot resolve ${host}: ${String(e).slice(0, 120)}`) }
  for (const a of addrs) { const r = classify(a); if (r) throw refuse(literal ? `${a} is a ${r}` : `${host} resolves to ${a}, a ${r}`) }
  return literal ? undefined : addrs[0]   // the checked address: connect to this one, so a second DNS answer (rebinding) cannot swap it
}

/** Request target that connects to the already-checked IP while keeping the real host for Host and TLS name checks. */
export function pinned(url: URL, ip: string | undefined): { url: URL; headers: Record<string, string>; tls?: { serverName: string } } {
  if (!ip) return { url, headers: {} }
  const u = new URL(url.href)
  u.hostname = ip.includes(":") ? `[${ip}]` : ip
  return { url: u, headers: { host: url.host }, tls: url.protocol === "https:" ? { serverName: url.hostname } : undefined }
}
