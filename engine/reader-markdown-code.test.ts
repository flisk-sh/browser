import { expect, test } from "bun:test"
import { readPage, toMarkdown } from "./reader"

const fenced = (code: string, fence = "```") => `${fence}\n${code}\n${fence}`

test("puts a pre block between fences and leaves the text around it", () => {
  expect(toMarkdown("<p>Before</p><pre><code>let a = 1</code></pre><p>After</p>")).toBe(`Before\n\n${fenced("let a = 1")}\n\nAfter`)
  expect(toMarkdown("<pre>plain</pre>")).toBe(fenced("plain"))
})

test("keeps spaces, tabs, trailing blanks and empty lines", () => {
  const code = "  if (x) {  \n\n\n\n\treturn\n  }"
  expect(toMarkdown(`<pre class="a">\n${code}\n</pre>`)).toBe(fenced(code))
  expect(toMarkdown("<pre>a\r\nb</pre>")).toBe(fenced("a\nb"))
})

test("drops highlight spans and links, and turns br into a line break", () => {
  expect(toMarkdown('<pre><code><span><span>const</span> a</span> = <a href="/x">b</a><br>c<br />d</code></pre>')).toBe(fenced("const a = b\nc\nd"))
})

test("decodes each entity once and keeps a bare less-than sign", () => {
  expect(toMarkdown("<pre>&lt;a&gt; &amp;lt; &quot;&#39;&#x27;&apos; &#123;&#x7D; x&nbsp;y &bogus; 1 < 2 > 0</pre>")).toBe(fenced(`<a> &lt; "''' {} x y &bogus; 1 < 2 > 0`))
})

test("makes the fence longer than any run of backticks in the code", () => {
  expect(toMarkdown("<pre>```js\nx\n```</pre>")).toBe(fenced("```js\nx\n```", "````"))
  expect(toMarkdown("<pre>a ````` b</pre>")).toBe(fenced("a ````` b", "``````"))
})

test("fences pre inside a list, a quote and a table", () => {
  expect(toMarkdown("<ul><li><pre>a</pre></li></ul>")).toContain(`\n${fenced("a")}`)
  expect(toMarkdown("<blockquote><pre>b</pre></blockquote>")).toBe(fenced("b"))
  expect(toMarkdown("<table><tr><td>Run<td><pre>c</pre></tr></table>")).toBe(`Run |\n${fenced("c")}`)
})

test("writes no fence for an empty pre", () => {
  expect(toMarkdown("<p>a</p><pre><code>\n </code></pre><p>b</p>")).toBe("a\n\nb")
})

test("a > inside a quoted attribute does not end a tag in a code block", () => {
  expect(toMarkdown('<pre title="a > b">hello</pre>')).toBe("```\nhello\n```")
  expect(toMarkdown('<pre><span title="a > b">hello</span></pre>')).toBe("```\nhello\n```")
})

test("converts large pages with many unfinished tags quickly", () => {
  const start = performance.now()
  for (const piece of ["<br ", "<a ", "<pre>", '<pre a="', "<h1>", "<li ", " "]) {
    toMarkdown("<pre>" + piece.repeat(40_000) + "</pre>")
    toMarkdown(piece.repeat(40_000))
  }
  expect(performance.now() - start).toBeLessThan(3000)
})

test("keeps the text of a link, a heading and a list item after an unnamed anchor", () => {
  expect(toMarkdown('<a name="top"><a href="/x">Go</a><h2 id="b">B</h2><ul><li>\n<p>one</p></li></ul>')).toBe("[Go](/x)\n\n## B\n\n- one")
})

test("reads a page with a tag that has thousands of attributes quickly", async () => {
  const many = Array.from({ length: 60_000 }, (_, i) => "a" + i).join(" ")
  const page = Bun.serve({ port: 0, hostname: "127.0.0.1", fetch: () => new Response(`<p onclick="x()" ${many} onload="y()">kept</p><p class="z">next</p>`, { headers: { "content-type": "text/html" } }) })
  try {
    const start = performance.now()
    const { html } = await readPage(new URL(page.url), { rewriteLinks: false })
    expect(performance.now() - start).toBeLessThan(3000)
    expect(html).toStartWith("kept")
    expect(html).toContain("next")
    expect(html).not.toMatch(/onclick|onload/)
  } finally { page.stop(true) }
})

test("takes a link's address from its own href, not from text in another attribute", () => {
  expect(toMarkdown(`<a title='href="/wrong"' href="/right">Go</a>`)).toBe("[Go](/right)")
  expect(toMarkdown(`<a title="see href='/wrong' x" data-href="/wrong" class="k"HREF="/right">Go</a>`)).toBe("[Go](/right)")
})
