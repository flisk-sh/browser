import { expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const root = join(import.meta.dir, "..");
const read = (p: string) => readFileSync(join(root, p), "utf8");
const rows = (md: string) =>
  md.split(/\r?\n/).flatMap((l) => {
    const m = l.match(/^\|\s*(\d+)\s*\|(.*)$/);
    return m ? [{ id: Number(m[1]), cells: m[2].split("|").map((c) => c.trim()) }] : [];
  });

const features = rows(read("docs/FEATURES.md")).map((r) => r.id);
const ledger = rows(read("docs/windows-parity.md"));
const valid = ["works", "degraded", "n/a", "todo"];

test("ledger has exactly the FEATURES.md ids", () => {
  expect(features.length).toBeGreaterThan(0);
  expect(ledger.map((r) => r.id)).toEqual(features);
});

test("every row has a valid status and a reason", () => {
  for (const r of ledger) {
    expect(valid).toContain(r.cells[1]);
    expect(r.cells[2].length).toBeGreaterThan(0);
  }
});

test("engine rows reference the DoD and the ADR", () => {
  for (const id of [8, 20]) {
    const r = ledger.find((x) => x.id === id)!;
    expect(r.cells[2]).toContain("docs/windows-dod.md");
    expect(r.cells[2]).toContain("docs/adr/0003");
  }
  expect(read("docs/windows-parity.md")).toContain("MCP");
});
