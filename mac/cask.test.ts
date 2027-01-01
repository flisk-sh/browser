import { expect, test } from "bun:test";
import { readFileSync } from "node:fs";

const read = (p: string) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const DMG = "https://github.com/flisk-sh/browser/releases/latest/download/Flisk-Browser-macOS.dmg";

test("the README, the website and the Homebrew cask hand out the same released disk image", () => {
  for (const file of ["README.md", "website/public/index.html", "Casks/flisk-browser.rb"]) {
    expect(read(file), file).toContain(DMG);
  }
  expect(read("Casks/flisk-browser.rb")).toContain('app "Flisk Browser.app"');
  expect(read(".github/workflows/release.yml")).toContain("asset: Flisk-Browser-macOS.zip");
});
