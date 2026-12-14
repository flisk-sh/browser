import { test, expect } from "bun:test";
import { shellCommand, killTreeCommand, termEnv } from "./platform";

test("win32 shell: COMSPEC, pwsh opt-in, piped stdio, no zsh shim", () => {
  expect(shellCommand("win32", { COMSPEC: "C:\\Windows\\System32\\cmd.exe" })).toEqual({ cmd: ["C:\\Windows\\System32\\cmd.exe"], pty: false, zshShim: false });
  expect(shellCommand("win32", {}).cmd).toEqual(["cmd.exe"]);
  expect(shellCommand("win32", {}, { pwsh: true }).cmd).toEqual(["pwsh", "-NoLogo"]);
});
test("POSIX shell: SHELL, login flag, zsh shim only for zsh", () => {
  expect(shellCommand("darwin", {})).toEqual({ cmd: ["/bin/zsh", "-l"], pty: true, zshShim: true });
  expect(shellCommand("linux", { SHELL: "/bin/bash" })).toEqual({ cmd: ["/bin/bash", "-l"], pty: true, zshShim: false });
});
test("kill: taskkill tree on win32, none on POSIX", () => {
  expect(killTreeCommand("win32", 1234)).toEqual(["taskkill", "/PID", "1234", "/T", "/F"]);
  expect(killTreeCommand("darwin", 1234)).toBeNull();
});
test("env filtering drops secrets; zsh shim only on POSIX zsh", () => {
  const base = { TERM_TOKEN: "x", BENCH: "1", BROWSER_DEMO: "1", PATH: "p", ZDOTDIR: "/z" };
  const w = termEnv("win32", base, "C:\\Users\\u", "zd");
  expect(w.TERM_TOKEN).toBeUndefined(); expect(w.BENCH).toBeUndefined(); expect(w.PATH).toBe("p");
  expect(w.TERM).toBe("xterm-256color"); expect(w.ZDOTDIR).toBe("/z"); expect(w.FLISK_ZDOTDIR_ORIG).toBeUndefined();
  const m = termEnv("darwin", base, "/h", "zd");
  expect(m.ZDOTDIR).toBe("zd"); expect(m.FLISK_ZDOTDIR_ORIG).toBe("/z");
  expect(termEnv("darwin", { ...base, FLISK_TERM_RAW: "1" }, "/h", "zd").ZDOTDIR).toBe("/z");
});
