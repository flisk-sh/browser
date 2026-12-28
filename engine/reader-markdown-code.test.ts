import { expect, test } from "bun:test"
import { toMarkdown } from "./reader"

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
