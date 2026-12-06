import { expect, test } from "bun:test";
import { existsSync } from "node:fs";
import { resolve } from "node:path";

test("contributor guide paths exist", async () => {
  const root = resolve(import.meta.dir, "..");
  const guide = await Bun.file(resolve(root, "AGENTS.md")).text();
  const paths = [...guide.matchAll(/`((?:src|engine|mac)\/[\w./-]*|\.\/mcp-test\.sh)`/g)];
  expect(paths.length).toBeGreaterThan(0);
  for (const [, path] of paths) {
    expect(existsSync(resolve(root, path)), path).toBe(true);
  }
});
