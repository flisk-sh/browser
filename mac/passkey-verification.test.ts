// A page's userVerification preference must not switch the check off: the reply says the person was verified.
import { expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";

test("passkey create and get ask the person even when the page says discouraged", () => {
  const src = readFileSync(join(import.meta.dir, "Passkeys.swift"), "utf8");
  expect(src).not.toContain('== "discouraged"');
  expect(src).toContain("if bypass { return done(LAContext()) }");
});
