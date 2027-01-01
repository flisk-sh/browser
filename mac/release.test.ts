// The download is one file for every Mac: the release asks build.sh for both chips, and publishes what it started.
import { expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";

const read = (path: string) => readFileSync(resolve(import.meta.dir, "..", path), "utf8");

test("the release builds for Apple and Intel chips", () => {
  expect(read(".github/workflows/release.yml")).toContain("UNIVERSAL=1 sh mac/build.sh");
  for (const arch of ["arm64", "x86_64"]) expect(read("mac/build.sh")).toContain(`compile build/browser-${arch} ${arch}`);
});

test("a failed upload of the build is tried once more, and a second failure stops the release", () => {
  const steps = read(".github/workflows/release.yml").split(/^ {6}- /m);
  const uploads = steps.filter((step) => step.includes("actions/upload-artifact@"));
  expect(uploads).toHaveLength(2);
  expect(uploads[0]).toContain("continue-on-error: true");
  expect(uploads[1]).toContain("if: steps.upload.outcome == 'failure'");
  expect(uploads[1]).not.toContain("continue-on-error");
});
