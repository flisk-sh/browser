import { existsSync } from "fs"
import { guardUrl, pinned, type Resolver } from "./netguard"
import { controlSock, OFF, rpc, need, callControl } from "./control"
// Shared by engine.ts (browser) and mcp.ts: fetch a page, strip it down, count readable text.
export const KEEP = new Set(["href", "src", "alt"])
export const STYLE = `<style>body{font:16px/1.6 system-ui;max-width:760px;margin:2rem auto;padding:0 1rem;color:#1f2328}
a{color:#1a4fd6}img{max-width:100%;max-height:320px;object-fit:contain}pre,code{background:#f4f4f5;overflow:auto}</style>`

export type Read = { html: string; textLen: number; scripts: number; finalUrl: URL; status: number; rendered?: boolean; truncated?: boolean }

export const MAX_BODY = 5 * 1024 * 1024
const MAX_ATTRS = 256
const decode = (v: string) => v.replace(/&#x([0-9a-f]+);?/gi, (_, h) => String.fromCodePoint(Math.min(parseInt(h, 16), 0x10ffff))).replace(/&#(\d+);?/g, (_, d) => String.fromCodePoint(Math.min(+d, 0x10ffff))).replace(/&(tab|newline|colon);?/gi, (_, n) => ({ tab: "\t", newline: "\n", colon: ":" })[n.toLowerCase() as "tab"])
/** A URL attribute is kept only when it is relative/fragment or http, https, mailto. Control chars and whitespace are ignored by browsers inside the scheme, so strip them first. */
export const safeUrl = (v: string) => { const m = decode(v).replace(/[\u0000-\u0020\u007f-\u009f]/g, "").toLowerCase().match(/^([a-z][a-z0-9+.-]*):/); return !m || /^(https?|mailto)$/.test(m[1]) }
const isImgData = (v: string) => /^data:image\/(png|jpe?g|gif|webp);/i.test(v.replace(/^[\u0000-\u0020]+/, ""))
/** Read at most MAX_BODY bytes of the upstream body, then stop the download. */
async function capped(body: ReadableStream<Uint8Array> | null): Promise<{ bytes: Blob; truncated: boolean }> {
  if (!body) return { bytes: new Blob([]), truncated: false }
  const rd = body.getReader(), parts: Uint8Array[] = []
  let n = 0, truncated = false
  while (true) {
    const { done, value } = await rd.read()
    if (done) break
    if (n + value.length > MAX_BODY) { parts.push(value.slice(0, MAX_BODY - n)); truncated = true; await rd.cancel().catch(() => {}); break }
    parts.push(value); n += value.length
  }
  return { bytes: new Blob(parts), truncated }
}

/** The one stripping pipeline, shared by the static fetch and the rendered path. `body` is a stream or the HTML text. */
async function strip(body: ReadableStream | string | null, finalUrl: URL, opts: { rewriteLinks: boolean }): Promise<Pick<Read, "html" | "textLen" | "scripts">> {
  const abs = (v: string) => { try { return new URL(v, finalUrl).href } catch { return "" } }
  let textLen = 0, scripts = 0
  const rw = new HTMLRewriter()
    .on("script", { element: () => { scripts++ } })
    .on("p,li,h1,h2,h3,h4,td,pre,blockquote,a", { text: t => { textLen += t.text.trim().length } })
    .on("script,style,svg,noscript,iframe,frame,frameset,base,area,portal,link,meta,object,embed,form,input,button,video,audio" + (opts.rewriteLinks ? ",nav,header,footer,aside,dialog" : ""), { element: e => e.remove() })
    .on("*", { element: e => {
      if (e.removed) return
      const drop: string[] = []
      let count = 0
      for (const [n, v] of e.attributes) {
        // No real tag has this many attributes, and dropping them one by one is slow. Keep only what the tag holds.
        if (++count > MAX_ATTRS) { e.removeAndKeepContent(); return }
        if (!KEEP.has(n) || ((n === "href" || n === "src") && !safeUrl(v) && !(n === "src" && e.tagName === "img" && isImgData(v)))) drop.push(n)
      }
      for (const n of drop) e.removeAttribute(n)
    } })
    .on("a", { element: e => { const h = e.getAttribute("href"); if (h) e.setAttribute("href", opts.rewriteLinks ? "/?url=" + encodeURIComponent(abs(h)) : abs(h)) } })
    .on("img", { element: e => { const s = e.getAttribute("src"); if (s && !isImgData(s)) e.setAttribute("src", abs(s)) } })
    .on("head", { element: e => { if (opts.rewriteLinks) e.append(STYLE, { html: true }) } })
  const html = await rw.transform(new Response(body, { headers: { "content-type": "text/html; charset=utf-8" } })).text()
  return { html, textLen, scripts }
}

// Decode the bytes with the page's charset: the Content-Type header first, then a <meta charset> in the first 2 KB, else UTF-8.
export function decodeHtml(buf: ArrayBuffer, contentType: string): string {
  let cs = /charset=["']?\s*([\w-]+)/i.exec(contentType)?.[1]
  if (!cs) cs = /<meta[^>]+charset=["']?\s*([\w-]+)/i.exec(new TextDecoder("latin1").decode(buf.slice(0, 2048)))?.[1]
  try { return new TextDecoder(cs ?? "utf-8").decode(buf) } catch { return new TextDecoder("utf-8").decode(buf) }   // unknown label: read as UTF-8
}

/** Redirect hops followed before giving up. Shared by the engine and the MCP path. */
export const MAX_REDIRECTS = 5
/** The redirect chain did not end within MAX_REDIRECTS hops. */
export class TooManyRedirects extends Error {
  constructor() { super("too many redirects (max " + MAX_REDIRECTS + ")"); this.name = "TooManyRedirects" }
}

export async function readPage(base: URL, opts: { rewriteLinks: boolean; guard?: boolean; resolve?: Resolver; signal?: AbortSignal }): Promise<Read> {
  const timeout = AbortSignal.timeout(15000)
  const signal = opts.signal ? AbortSignal.any([opts.signal, timeout]) : timeout
  const init = { headers: { "user-agent": "browser-bun-engine/0.1", accept: "text/html" }, signal }
  // Redirects are followed by hand (never fetch's own "follow", which has no cap of its own), one hop at a time.
  // Guarded (MCP) path: check the host before each request and connect to the checked address. Engine path: no host check, as before.
  let up: Response
  let u = base
  for (let hop = 0; ; hop++) {
    let ip: string | undefined
    if (opts.guard) {
      try { ip = await guardUrl(u, opts.resolve) } catch (e) { throw hop ? new Error("redirect blocked: " + (e as Error).message) : e }
    }
    const p = pinned(u, ip)   // connect to the address that was just checked (no second DNS lookup)
    up = await fetch(p.url, { ...init, headers: { ...init.headers, ...p.headers }, tls: p.tls, redirect: "manual" } as RequestInit)
    const loc = up.status >= 300 && up.status < 400 ? up.headers.get("location") : null
    if (!loc) break
    await up.body?.cancel().catch(() => {})
    if (hop >= MAX_REDIRECTS) throw new TooManyRedirects()
    u = new URL(loc, u)
    if (!/^https?:$/.test(u.protocol)) throw new Error("redirect to a non-http(s) URL refused")
  }
  const ct = up.headers.get("content-type") ?? ""
  const mime = ct.split(";", 1)[0].trim().toLowerCase()
  if (mime !== "text/html" && mime !== "application/xhtml+xml") {
    await up.body?.cancel().catch(() => {})
    throw new Error("Not an HTML page (" + (ct || "unknown type") + ")")
  }
  const finalUrl = u
  const { bytes, truncated } = await capped(up.body)
  const html = decodeHtml(await bytes.arrayBuffer(), ct)
  return { ...(await strip(html, finalUrl, opts)), finalUrl, status: up.status, truncated }
}

// JS mode. Page JavaScript never runs in this process: the page is rendered by the browser app's WKWebView through Agent
// Control (isolated, non-persistent tab) and only its serialized DOM comes back, which then goes through the same strip().
export class RenderUnavailable extends Error {
  constructor(why: string) { super(why); this.name = "RenderUnavailable" }
}
export const renderReachable = () => existsSync(controlSock())

let active = 0
const queue: (() => void)[] = []
async function slot<T>(f: () => Promise<T>): Promise<T> {
  const max = Math.max(1, Number(process.env.BROWSER_RENDER_MAX) || 4)
  if (active >= max) await new Promise<void>(r => queue.push(r))   // a finishing render hands its slot straight to the next in line
  else active++
  try { return await f() } finally { const next = queue.shift(); if (next) next(); else active-- }
}

export async function readRendered(base: URL, opts: { rewriteLinks?: boolean; timeoutMs?: number; guard?: boolean; resolve?: Resolver } = {}): Promise<Read> {
  if (!/^https?:$/.test(base.protocol)) throw new Error("url must start with http(s)://")
  if (!renderReachable()) throw new RenderUnavailable(OFF)   // never launch the app from here: the user has not asked for JS mode yet
  const timeoutMs = opts.timeoutMs ?? (Number(process.env.BROWSER_RENDER_TIMEOUT_MS) || 8000)
  return slot(async () => {
    let tab = ""
    try {
      let r: any
      try { r = need(await rpc({ op: "open_tab", url: base.href, isolated: true, timeout_ms: 20000 })) }
      catch (e) { if (String(e).includes(OFF)) throw new RenderUnavailable(OFF); throw e }
      tab = r.tab
      const t0 = Date.now()
      await rpc({ op: "settle", tab, timeout_ms: timeoutMs }).catch(() => {})
      await callControl("wait_for", { tab, network_idle: true, timeout_ms: Math.max(500, timeoutMs - (Date.now() - t0)) }).catch(() => {})
      const e = need(await rpc({ op: "eval", tab, js: "return JSON.stringify({html:'<!doctype html>'+document.documentElement.outerHTML,url:location.href})" }))
      const v = typeof e.result === "string" ? JSON.parse(e.result) : e.result
      const o = typeof v === "string" ? JSON.parse(v) : v
      let finalUrl = base
      try { finalUrl = new URL(o.url) } catch {}
      // The WebView follows redirects itself, so the engine cannot stop the hop. It can refuse to hand the page back when it ended on a non-public host.
      if (opts.guard) {
        if (!/^https?:$/.test(finalUrl.protocol)) throw new Error("redirect blocked: page ended on a non-http(s) URL")
        try { await guardUrl(finalUrl, opts.resolve) } catch (e) { throw new Error("redirect blocked: " + (e as Error).message) }
      }
      return { ...(await strip(String(o.html), finalUrl, { rewriteLinks: !!opts.rewriteLinks })), finalUrl, status: 200, rendered: true }
    } finally {
      if (tab) await rpc({ op: "close_tab", tab }, 5000).catch(() => {})
    }
  })
}

// Decode text references only after removing HTML markup. Keep this single-pass:
// decoded ampersands must not turn into a second reference.
const markdownEntities: Record<string, string> = {
  amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ",
  ndash: "–", mdash: "—", hellip: "…", lsquo: "‘", rsquo: "’", ldquo: "“", rdquo: "”", laquo: "«", raquo: "»",
  euro: "€", pound: "£", yen: "¥", cent: "¢", copy: "©", reg: "®", trade: "™", deg: "°",
  middot: "·", bull: "•", times: "×", divide: "÷", plusmn: "±", larr: "←", rarr: "→",
  agrave: "à", aacute: "á", acirc: "â", atilde: "ã", auml: "ä", aring: "å", aelig: "æ", ccedil: "ç",
  egrave: "è", eacute: "é", ecirc: "ê", euml: "ë", igrave: "ì", iacute: "í", icirc: "î", iuml: "ï",
  ntilde: "ñ", ograve: "ò", oacute: "ó", ocirc: "ô", otilde: "õ", ouml: "ö", oslash: "ø",
  ugrave: "ù", uacute: "ú", ucirc: "û", uuml: "ü", yacute: "ý", yuml: "ÿ", szlig: "ß",
  Agrave: "À", Aacute: "Á", Acirc: "Â", Atilde: "Ã", Auml: "Ä", Aring: "Å", AElig: "Æ", Ccedil: "Ç",
  Egrave: "È", Eacute: "É", Ecirc: "Ê", Euml: "Ë", Igrave: "Ì", Iacute: "Í", Icirc: "Î", Iuml: "Ï",
  Ntilde: "Ñ", Ograve: "Ò", Oacute: "Ó", Ocirc: "Ô", Otilde: "Õ", Ouml: "Ö", Oslash: "Ø",
  Ugrave: "Ù", Uacute: "Ú", Ucirc: "Û", Uuml: "Ü", Yacute: "Ý", Yuml: "Ÿ",
}
const decodeMarkdown = (text: string) => text.replace(/&(?:#([xX][0-9a-fA-F]+|[0-9]+)|([a-zA-Z][a-zA-Z0-9]*));/g, (ref, number, name) => {
  if (name) return Object.hasOwn(markdownEntities, name) ? markdownEntities[name] : ref
  const point = /^[xX]/.test(number) ? parseInt(number.slice(1), 16) : Number(number)
  return point > 0 && point <= 0x10FFFF && !(point >= 0xD800 && point <= 0xDFFF) ? String.fromCodePoint(point) : ref
})

// The helpers below only move forward through the page, so the time grows with its size and not with the square of it.
/** Where the tag that is open at `from` ends, or -1. A > inside a quoted attribute does not end it. */
function tagEnd(s: string, from: number): number {
  const next = />|=\s*(["'])/g
  next.lastIndex = from
  for (let m; (m = next.exec(s));) {
    if (!m[1]) return next.lastIndex
    const close = s.indexOf(m[1], next.lastIndex)
    if (close < 0) return -1
    next.lastIndex = close + 1
  }
  return -1
}
/** Replaces each piece from `open` to the first match of `close(opening)`; both patterns need the g flag. `close` gives null to skip an opening.
 *  With `inTag`, `open` matches only the start of a tag, and tagEnd finds the rest. */
function replacePairs(s: string, open: RegExp, close: (opening: string) => RegExp | null, make: (inner: string, opening: string) => string, inTag = false): string {
  const missing = new Set<string>()
  let out = "", done = 0
  open.lastIndex = 0
  for (let m; (m = open.exec(s));) {
    const from = inTag ? tagEnd(s, open.lastIndex) : open.lastIndex
    if (from < 0) break
    open.lastIndex = from
    const opening = s.slice(m.index, from), end = close(opening)
    if (!end || missing.has(end.source)) continue
    end.lastIndex = from
    const found = end.exec(s)
    if (!found) { missing.add(end.source); continue }
    out += s.slice(done, m.index) + make(s.slice(from, found.index), opening)
    done = open.lastIndex = end.lastIndex
  }
  return out + s.slice(done)
}
/** Applies `rules` up to the last >. No tag can end after it, so there is nothing to look for there. */
function onTags(s: string, rules: (s: string) => string): string {
  const end = s.lastIndexOf(">") + 1
  return rules(s.slice(0, end)) + s.slice(end)
}
/** The quoted href of an opening tag. Reads whole attributes, so an href written inside another value does not count. */
function href(tag: string): string | undefined {
  for (const [, name, value] of tag.slice(2).matchAll(/([^\s=]+)(?:\s*=\s*(?:"([^"]*)"|'[^']*'|[^\s"']\S*)?)?/g))
    if (value !== undefined && name.toLowerCase() === "href") return value
}
const stripTags = (s: string) => onTags(s, t => t.replace(/<[^>]+>/g, ""))
/** The text of code, with <br> as a line break and every other tag dropped. */
function codeText(s: string): string {
  const tag = /<\/?[a-z]/gi
  let out = "", done = 0
  for (let m; (m = tag.exec(s));) {
    const end = tagEnd(s, tag.lastIndex)
    if (end < 0) break
    out += s.slice(done, m.index) + (/^<br\b/i.test(s.slice(m.index, m.index + 4)) ? "\n" : "")
    done = tag.lastIndex = end
  }
  return out + s.slice(done)
}

// <pre> blocks are fenced. Their text is set aside while the other rules run, so spaces, line breaks and markup-like text survive.
const PRE_MARK = /\uFFFF(\d+)\uFFFF/g
const CODE_ENTITIES: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " " }
/** One pass, so that "&amp;lt;" in code reads "&lt;". */
const unescapeCode = (s: string) => s.replace(/&(#x[0-9a-f]+|#\d+|amp|lt|gt|quot|apos|nbsp);/gi, (_, n: string) =>
  n[0] === "#" ? String.fromCodePoint(Math.min(n[1].toLowerCase() === "x" ? Number.parseInt(n.slice(2), 16) : +n.slice(1), 0x10ffff)) : CODE_ENTITIES[n.toLowerCase()])
/** The fenced block for the inner HTML of one <pre>, or "" when it holds no text. */
function fence(inner: string): string {
  // HTML drops a line break right after <pre>; the closing fence supplies the last one.
  const text = codeText(inner.replace(/\r\n?/g, "\n").replace(/^\n/, ""))
  const code = unescapeCode(text).replace(/\n$/, "")
  if (!code.trim()) return ""
  const ticks = "`".repeat((code.match(/`+/g) ?? []).reduce((n, run) => Math.max(n, run.length + 1), 3))
  return `${ticks}\n${code}\n${ticks}`
}

// Crude HTML -> markdown for agents. Good enough for articles and result lists.
export function toMarkdown(html: string): string {
  let s = replacePairs(html.replace(/\uFFFF/g, ""), /<head/gi, () => /<\/head>/gi, () => "")
  s = replacePairs(s, /<!--/g, () => /-->/g, () => "")
  if (/<table[\s>]/i.test(s)) {
    // Let the HTML tokenizer handle omitted cell and row end tags.
    const tables: number[] = []
    s = new HTMLRewriter()
      .on("table", { element(e) { tables.push(0); e.onEndTag(() => { tables.pop() }) } })
      .on("tr", { element() { if (tables.length) tables[tables.length - 1] = 0 } })
      .on("td,th", { element(e) { if (tables.length && tables[tables.length - 1]++ > 0) e.prepend(" | ") } })
      .transform(s)
      .replace(/(<\/t[dh]>)\s+(?=<t[dh]\b[^>]*> \| )/gi, "$1")
  }
  const blocks: string[] = []
  s = replacePairs(s, /<pre(?=[\s/>])/gi, () => /<\/pre\s*>/gi, inner => { const block = fence(inner); return block ? "\n\uFFFF" + (blocks.push(block) - 1) + "\uFFFF\n" : "\n" }, true)
  // Keep image Markdown out of the tag stripping and link-label cleanup below.
  // An unused private-use prefix also prevents literal page text matching a placeholder.
  const images: string[] = []
  let imageMarker = "\uE000" + s.length + ":"
  while (s.includes(imageMarker)) imageMarker += ":"
  if (/<img\b/i.test(s)) {
    const attrText = (v: string) => v.replace(/&(?:amp|lt|gt|quot|apos|nbsp|#\d+|#x[\da-f]+);/gi, entity => {
      const named: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " " }
      const key = entity.slice(1, -1).toLowerCase()
      if (key[0] !== "#") return named[key] ?? entity
      const n = key[1] === "x" ? parseInt(key.slice(2), 16) : Number(key.slice(1))
      return n > 0 && n <= 0x10ffff && !(n >= 0xd800 && n <= 0xdfff) ? String.fromCodePoint(n) : entity
    })
    s = new HTMLRewriter().on("img", { element(e) {
      const alt = attrText(e.getAttribute("alt") ?? "").replace(/\s+/g, " ").trim().replace(/[\\\[\]<>!*_`]/g, "\\$&")
      if (!alt) { e.remove(); return }
      const src = attrText(e.getAttribute("src") ?? "").trim()
      const destination = src.replace(/[\s()<>\\]/g, c => c === "(" ? "%28" : c === ")" ? "%29" : encodeURIComponent(c))
      const md = src && safeUrl(src) ? `![${alt}](${destination})` : alt
      e.replace(imageMarker + images.push(md) + "\uE001")
    } }).transform(s)
  }
  s = onTags(s, t => replacePairs(t, /<h[1-6][^>]*>/gi, o => new RegExp(`</h${o[2]}>`, "gi"),
    (inner, o) => "\n\n" + "#".repeat(+o[2]) + " " + stripTags(inner).trim() + "\n\n"))
  s = replacePairs(s, /<a /gi, o => href(o) === undefined ? null : /<\/a>/gi, (inner, o) => { const x = stripTags(inner).trim(); return x ? `[${x}](${href(o)})` : "" }, true)
  // A list item's first paragraph stays on the marker's line.
  s = onTags(s, t => t.replace(/(<li(?=[\s>])[^>]*>)((?:\s*<(?:p|div|section|article)(?=[\s>])[^>]*>)*)\s*/gi, (all, li, first) => first ? li : all))
  const lists: { tag: string; next: number }[] = []
  s = onTags(s, t => t.replace(/<(\/?)(ol|ul|li)(?=[\s>])[^>]*>/gi, (_, closing, name) => {
    const tag = name.toLowerCase()
    if (tag === "li") {
      if (closing) return ""
      const list = lists[lists.length - 1]
      const prefix = list?.tag === "ol" ? `${list.next++}. ` : "- "
      return "\n" + "    ".repeat(Math.min(12, Math.max(0, lists.length - 1))) + prefix
    }
    if (closing) {
      if (lists[lists.length - 1]?.tag === tag) lists.pop()
    } else lists.push({ tag, next: 1 })
    return "\n"
  }))
  s = onTags(s, t => t.replace(/<(p|div|section|article|tr|br|table|blockquote|pre|dl|dt|dd|details|summary)[^>]*>/gi, "\n").replace(/<\/(p|div|section|article|tr|table|blockquote|pre|dl|dt|dd|details|summary)>/gi, "\n"))
  s = decodeMarkdown(stripTags(s))
  return s.replace(/[ \t]+(\n?)/g, (blanks, end) => end || blanks).replace(/\n{3,}/g, "\n\n").trim()
    .replace(new RegExp(imageMarker + "(\\d+)\uE001", "g"), (m, n) => images[Number(n) - 1] ?? m)
    .replace(PRE_MARK, (_, i) => blocks[+i])
}
