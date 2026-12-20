// The terminal page's policy allows no inline style except the <style> elements that carry its nonce.
import { expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const read = (f: string) => readFileSync(join(import.meta.dir, "vendor", f), "utf8");

test("the terminal page has no unsafe-inline, and its nonce matches the policy", () => {
  const html = read("term.html");
  expect(html).not.toContain("unsafe-");
  const nonce = html.match(/style-src 'self' 'nonce-([^']+)'/)?.[1];
  expect(nonce).toBeDefined();
  expect(html).toContain(`<style nonce="${nonce}">`);
  // xterm writes its own <style> elements and style attributes; term-boot.js is what lets the policy accept them
  const boot = read("term-boot.js");
  expect(boot).toContain('querySelector("style[nonce]")');
  expect(boot).toContain("this.style.cssText = value");
});
