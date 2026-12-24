import { readPage } from "../../engine/reader"

// Run with bun docs/bench/reader-attributes.ts from the checkout to measure.
const fixtures = new Map([
  ["attributes", ('<span class="example" id="sample" title="text" data-a="one" data-b="two" data-c="three">x</span>').repeat(50_000)],
  ["bare", "<span>x</span>".repeat(50_000)],
  ["links", ('<li><a href="/article" class="link" rel="next">article</a></li>').repeat(30_000)],
])
const server = Bun.serve({
  hostname: "127.0.0.1",
  port: 0,
  fetch: req => new Response(fixtures.get(new URL(req.url).pathname.slice(1)), {
    headers: { "content-type": "text/html; charset=utf-8" },
  }),
})

try {
  for (const [name, html] of fixtures) {
    const url = new URL(name, server.url)
    await readPage(url, { rewriteLinks: true })
    const times: number[] = []
    for (let i = 0; i < 6; i++) {
      const start = performance.now()
      const page = await readPage(url, { rewriteLinks: true })
      times.push(performance.now() - start)
      if (page.truncated) throw new Error(`${name} fixture was truncated`)
    }
    times.sort((a, b) => a - b)
    const median = (times[2] + times[3]) / 2
    console.log(`${name} (${Buffer.byteLength(html)} bytes): ${median.toFixed(1)} ms median`)
  }
} finally {
  server.stop(true)
}
