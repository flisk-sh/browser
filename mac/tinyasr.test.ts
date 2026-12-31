import { expect, test } from "bun:test";
import { chmodSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

// Runs mac/tinyasr.sh with a git whose first `drops` fetches lose the connection, and a cargo that only writes the library.
function build(drops: number) {
  const dir = mkdtempSync(join(tmpdir(), "tinyasr-"));
  const bin = join(dir, "bin");
  mkdirSync(bin);
  for (const f of ["tinyasr.sh", "module.modulemap"]) copyFileSync(join(import.meta.dir, f), join(dir, f));
  const tool = (name: string, body: string) => {
    writeFileSync(join(bin, name), `#!/bin/sh\n${body}\n`);
    chmodSync(join(bin, name), 0o755);
  };
  tool("git", `case "$3" in
  fetch) echo x >> "${dir}/fetches"; [ "$(wc -l < "${dir}/fetches")" -gt ${drops} ] || exit 128 ;;
  checkout) mkdir -p "$2/include" && : > "$2/include/tinyasr.h" ;;
  rev-parse) exit 1 ;;
esac`);
  tool("cargo", `for a; do last=$a; done; src=\${last%/Cargo.toml}
mkdir -p "$src/target/x86_64-apple-darwin/release" && : > "$src/target/x86_64-apple-darwin/release/libtinyasr.a"`);
  tool("rustup", "exit 0");
  const run = Bun.spawnSync(["sh", join(dir, "tinyasr.sh"), "x86_64"], { env: { ...process.env, PATH: `${bin}:${process.env.PATH}`, TINYASR_PAUSE: "0" } });
  return { code: run.exitCode, fetches: readFileSync(join(dir, "fetches"), "utf8").trim().split("\n").length, built: existsSync(join(dir, "build/tinyasr/x86_64/libtinyasr.a")) };
}

test("a dropped download of the speech library is tried again", () => {
  expect(build(2)).toEqual({ code: 0, fetches: 3, built: true });
});

test("three dropped downloads fail the build", () => {
  const got = build(3);
  expect([got.code !== 0, got.fetches, got.built]).toEqual([true, 3, false]);
});
