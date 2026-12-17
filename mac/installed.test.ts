// An app copied out of the checkout (for example to /Applications) has no engine/ five folders up. It must run the
// copy build.sh ships in Resources. macOS only: it compiles EngineDir.swift and runs the login zsh setup.
import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const root = resolve(import.meta.dir, "..");

describe.skipIf(process.platform !== "darwin")("installed app", () => {
  let tmp = "", res = "", exe = "", engine = "", home = "";

  function run(cmd: string[], opts: { cwd?: string; env?: Record<string, string>; input?: string } = {}) {
    const r = Bun.spawnSync(cmd, { cwd: opts.cwd, env: opts.env ?? process.env, stdin: Buffer.from(opts.input ?? "") });
    if (r.exitCode !== 0) throw new Error(cmd.join(" ") + "\n" + r.stderr.toString());
    return r.stdout.toString();
  }

  beforeAll(() => {
    tmp = realpathSync(mkdtempSync(join(tmpdir(), "installed-")));
    const contents = join(tmp, "Applications", "Flisk Browser.app", "Contents");
    res = join(contents, "Resources");
    exe = join(contents, "MacOS", "browser");
    engine = join(res, "engine");
    home = join(tmp, "home");
    for (const d of [res, join(contents, "MacOS"), home]) mkdirSync(d, { recursive: true });
    run(["sh", join(root, "mac", "ship-engine.sh"), res]);
    writeFileSync(join(tmp, "main.swift"), "print(engineDir().path)\n");
    run(["swiftc", join(root, "mac", "EngineDir.swift"), join(tmp, "main.swift"), "-o", exe]);
  }, 120_000);
  afterAll(() => rmSync(tmp, { recursive: true, force: true }));

  test("build.sh ships the engine", () => {
    expect(readFileSync(join(root, "mac", "build.sh"), "utf8")).toContain("sh ship-engine.sh build/browser.app/Contents/Resources");
  });

  test("a copied app uses the engine in its Resources", () => {
    expect(realpathSync(run([exe]).trim())).toBe(engine);
  });

  test("a build inside a checkout runs the checkout's engine", () => {
    const bin = join(tmp, "checkout", "mac", "build", "browser.app", "Contents", "MacOS");
    mkdirSync(bin, { recursive: true });
    mkdirSync(join(tmp, "checkout", "engine"), { recursive: true });
    writeFileSync(join(tmp, "checkout", "engine", "engine.ts"), "");
    copyFileSync(exe, join(bin, "browser"));
    expect(realpathSync(run([join(bin, "browser")]).trim())).toBe(join(tmp, "checkout", "engine"));
  });

  test("ships no tests and no shell history", () => {
    const files = readdirSync(engine, { recursive: true }) as string[];
    expect(files.filter(f => /\.test\.ts$|zsh_history|zcompdump/.test(f))).toEqual([]);
    for (const f of ["vendor/term.html", "vendor/term-boot.js", "vendor/xterm/xterm.js", "vendor/zdot/.zshrc"])
      expect(existsSync(join(engine, f)), f).toBe(true);
  });

  // Running each entry point proves everything it imports was shipped too.
  test("the shipped terminal, reader and MCP server start", async () => {
    expect(run([process.execPath, join(engine, "term.ts")], { cwd: tmp })).toContain('"ready"');
    const list = run([process.execPath, join(engine, "mcp.ts")], {
      cwd: tmp,
      input: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/list" }) + "\n",
    });
    expect(list).toContain("fetch_page");
    const reader = Bun.spawn([process.execPath, join(engine, "engine.ts")], {
      cwd: tmp, env: { ...process.env, PORT: "0" }, stdout: "pipe", stderr: "pipe",
    });
    try {
      const { value } = await reader.stdout.getReader().read();
      expect(new TextDecoder().decode(value)).toContain("bun engine on http://127.0.0.1:");
    } finally { reader.kill(); }
  }, 20_000);

  test("the terminal keeps zsh history and completion files out of the app", () => {
    writeFileSync(join(home, ".zshrc"), "print -r -- \"user-zdotdir=$ZDOTDIR\"\n");
    const out = run(["/bin/zsh", "-i", "-c", "print -r -- \"histfile=$HISTFILE\""], {
      env: { PATH: "/usr/bin:/bin", HOME: home, TERM: "xterm-256color", ZDOTDIR: join(engine, "vendor", "zdot"), FLISK_ZDOTDIR_ORIG: home },
    });
    expect(out).toContain("user-zdotdir=" + home + "\n");
    expect(out).toContain("histfile=" + join(home, ".zsh_history") + "\n");
  });
});
