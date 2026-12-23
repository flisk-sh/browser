import { expect, test } from "bun:test";
import { readFileSync } from "node:fs";

// The site uses Flisk Sans from the shared stylesheet. This guards the link on every page, the CSP and the old fonts.
const read = (p) => readFileSync(new URL(`./public/${p}`, import.meta.url), "utf8");
const FONT_CSS = '<link rel="stylesheet" href="https://flisk.si/assets/fonts/flisk-sans.css?v=1">';

for (const page of ["index.html", "404.html"]) {
  test(`${page} links Flisk Sans before the site stylesheet`, () => {
    const html = read(page);
    expect(html).toContain(FONT_CSS);
    expect(html.indexOf(FONT_CSS)).toBeLessThan(html.indexOf('href="/site.css"'));
  });
}

test("the CSP allows the stylesheet and the font files and no other font host", () => {
  const csp = read("_headers").match(/Content-Security-Policy: (.*)/)[1];
  const dir = (name) => csp.split(";").map((d) => d.trim()).find((d) => d.startsWith(`${name} `)) ?? "";
  expect(dir("style-src")).toContain("https://flisk.si");
  expect(dir("font-src")).toBe("font-src https://raw.githubusercontent.com");
  expect(csp).not.toMatch(/fonts\.(googleapis|gstatic)\.com/);
});

test("the old serif and system stacks are gone, and the page says where the font loads from", () => {
  const css = read("site.css");
  expect(css).toContain('"Flisk Sans"');
  expect(css).not.toMatch(/--serif|ui-serif|Charter|Georgia|-apple-system|Segoe UI|Mona Sans|Inter|Geist/);
  expect(read("index.html")).toContain("raw.githubusercontent.com");
});
