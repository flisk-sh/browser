import { afterAll, beforeAll, expect, test } from "bun:test"
import { readPage, toMarkdown } from "./reader"

let fixture: ReturnType<typeof Bun.serve>
beforeAll(() => {
  fixture = Bun.serve({
    port: 0,
    hostname: "127.0.0.1",
    fetch: () => new Response(`<!doctype html><article>
      <h1>Command reference</h1>
      <table>
        <tr><th>Action</th><th>Command</th></tr>
        <tr><td>Start</td>
          <td><a href="/docs/start">bun run dev</a></td></tr>
        <tr><td>Test</td><td>bun test</td></tr>
      </table>
      <p>Use <strong>Bun</strong> for these commands.</p>
      <ol><li>Install Bun</li><li>Run the tests</li></ol>
      <ul><li>Read the documentation</li></ul>
      <a href="/report"><img src="/chart.png" alt="Sales by month"></a>
    </article>`, { headers: { "content-type": "text/html; charset=utf-8" } }),
  })
})
afterAll(() => fixture.stop(true))

test("the reader keeps adjacent table cells separate in Markdown", async () => {
  const source = new URL(`http://127.0.0.1:${fixture.port}/`)
  const { html } = await readPage(source, { rewriteLinks: false })
  const markdown = toMarkdown(html)

  expect(markdown).toContain("Action | Command")
  expect(markdown).toContain(`Start | [bun run dev](${new URL("/docs/start", source)})`)
  expect(markdown).toContain("Test | bun test")
  expect(markdown).toContain("Use Bun for these commands.")
  expect(markdown).toContain("1. Install Bun\n2. Run the tests")
  expect(markdown).toContain("- Read the documentation")
  expect(markdown).toContain(`[![Sales by month](${new URL("/chart.png", source)})](${new URL("/report", source)})`)
})

test("keeps cells separate when HTML omits closing tags", () => {
  expect(toMarkdown("<table><tr><th>Action<td>Command<tr><td>Next<td>Step</table>").split(/\n+/)).toEqual(["Action | Command", "Next | Step"])
})

test("ignores comments between explicitly closed cells", () => {
  expect(toMarkdown("<table><tr><td>Action</td><!-- <td>ignored</td> --><td>Command</td></tr></table>")).toBe("Action | Command")
})

test("preserves descriptive images and ignores decorative ones", () => {
  expect(toMarkdown('<p>Before <img src="https://a.b/c.png" alt="Sales by month"> after</p>')).toBe("Before ![Sales by month](https://a.b/c.png) after")
  expect(toMarkdown('<img src="/decorative" alt=""><img src="/missing"><img src="/spaces" alt="  ">')).toBe("")
})

test("preserves a linked image and handles quoted attribute order", () => {
  expect(toMarkdown('<a href="/report"><img alt=\'Sales by month\' src=\'/chart.png\'></a>')).toBe("[![Sales by month](/chart.png)](/report)")
})

test("escapes image labels and destinations without interpreting them as markup", () => {
  expect(toMarkdown('<img src="/chart(1).png?x=1&amp;y=2" alt="Sales [Q1] &amp; &lt;Q2&gt;">')).toBe(String.raw`![Sales \[Q1\] & \<Q2\>](/chart%281%29.png?x=1&y=2)`)
})

test("keeps readable alt text without exposing an unsafe image destination", () => {
  expect(toMarkdown('<img src="javascript:alert(1)" alt="Sales"><img alt="No source">')).toBe("SalesNo source") 
    expect(toMarkdown('<p>Before <img src="data:image/png;base64,iVBORw0KGgo=" alt="Sales chart"> after</p>')).toBe("Before Sales chart after")
})

test("keeps definition terms and descriptions on separate lines", () => {
  const markdown = toMarkdown("<p>Before</p><dl class=\"glossary\"><dt>Term</dt><dd>Meaning</dd><dt>Second</dt><dd>Explanation</dd></dl><p>After</p>")
  expect(markdown.split(/\n+/)).toEqual(["Before", "Term", "Meaning", "Second", "Explanation", "After"])
})

test("keeps disclosure summary and body separate from surrounding text", () => {
  const markdown = toMarkdown("<p>Before</p><details open><summary>More</summary>text</details><p>After</p>")
  expect(markdown.split(/\n+/)).toEqual(["Before", "More", "text", "After"])
})

test("decodes common named and numeric entities in Markdown", () => {
  expect(toMarkdown("<p>a &hellip; &mdash; &#8364; &#x1F600; &eacute; &Eacute; &ldquo;hello&rdquo;</p>")).toBe("a … — € 😀 é É “hello”")
})

test("decodes entities once and preserves unknown references", () => {
  expect(toMarkdown("<p>&amp;lt; &amp;#65; &amp;amp; &notARealEntity; &constructor; &lt;b&gt;</p>")).toBe("&lt; &#65; &amp; &notARealEntity; &constructor; <b>")
})

test("preserves malformed and invalid numeric references without throwing", () => {
  expect(toMarkdown("<p>&#x; &#-1; &#xD800; &#1114112; &#9999999999999999999999999999999999999999; &#0; &#x110000;</p>")).toBe("&#x; &#-1; &#xD800; &#1114112; &#9999999999999999999999999999999999999999; &#0; &#x110000;")
})

test("preserves ordered list numbering and resets for consecutive lists", () => {
  const markdown = toMarkdown("<ol><li>one</li><li>two</li></ol><ul><li>bullet</li></ul><ol><li>again</li></ol>")
  expect(markdown.split(/\n+/)).toEqual(["1. one", "2. two", "- bullet", "1. again"])
})

test("nested lists count only their own items", () => {
  const markdown = toMarkdown("<ol><li>outer<ul><li>inner</li></ul></li><li>next</li></ol>")
  expect(markdown.split(/\n+/)).toEqual(["1. outer", "    - inner", "2. next"])
})

test("keeps a list item's first paragraph on the marker line", () => {
  const markdown = toMarkdown("<ol><li><p>one</p></li><li>\n  <div><p>two</p></div></li></ol>")
  expect(markdown.split(/\n+/)).toEqual(["1. one", "2. two"])
})
