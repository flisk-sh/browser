import { test, expect } from "bun:test"
import { controlEndpoint, statsPath, openUrlCommand, appRunningCommand, shellCommand } from "./platform"

const H = "/Users/me"
const W = "C:\\Users\\me"

test("darwin equals the old hard-coded values", () => {
  expect(controlEndpoint("darwin", {}, H)).toBe(H + "/Library/Application Support/browser/control.sock")
  expect(statsPath("darwin", {}, H)).toBe(H + "/Library/Application Support/browser/stats.jsonl")
  expect(openUrlCommand("darwin", "flisk-browser://open?url=x")).toEqual(["open", "flisk-browser://open?url=x"])
  const a = appRunningCommand("darwin")
  expect(a.cmd).toEqual(["pgrep", "-f", "browser.app/Contents/MacOS/browser"])
  expect(a.running(0, "")).toBe(true)
  expect(a.running(1, "")).toBe(false)
  expect(shellCommand("darwin", {})).toEqual({ cmd: ["/bin/zsh", "-l"], pty: true, zshShim: true })
  expect(shellCommand("darwin", { SHELL: "/bin/bash" })).toEqual({ cmd: ["/bin/bash", "-l"], pty: true, zshShim: false })
})

test("BROWSER_CONTROL_SOCK overrides on every platform", () => {
  for (const p of ["darwin", "win32", "linux"]) expect(controlEndpoint(p, { BROWSER_CONTROL_SOCK: "/tmp/s" }, H)).toBe("/tmp/s")
})

test("win32 paths use LOCALAPPDATA with a profile fallback", () => {
  const env = { LOCALAPPDATA: W + "\\AppData\\Local" }
  expect(controlEndpoint("win32", env, W)).toBe(W + "\\AppData\\Local\\browser\\control.sock")
  expect(statsPath("win32", env, W)).toBe(W + "\\AppData\\Local\\browser\\stats.jsonl")
  expect(statsPath("win32", { USERPROFILE: W }, "")).toBe(W + "\\AppData\\Local\\browser\\stats.jsonl")
})

test("win32 commands are argv arrays", () => {
  const url = "flisk-browser://open?url=a%26b"
  expect(openUrlCommand("win32", url)).toEqual(["cmd", "/c", "start", "", url])
  const a = appRunningCommand("win32")
  expect(a.cmd).toEqual(["tasklist", "/FI", "IMAGENAME eq browser.exe", "/NH"])
  expect(a.running(0, "browser.exe   123 Console")).toBe(true)
  expect(a.running(0, "INFO: No tasks are running which match the specified criteria.")).toBe(false)
  expect(a.running(1, "browser.exe")).toBe(false)
  expect(shellCommand("win32", { COMSPEC: "C:\\Windows\\System32\\cmd.exe" })).toEqual({ cmd: ["C:\\Windows\\System32\\cmd.exe"], pty: false, zshShim: false })
  expect(shellCommand("win32", {})).toEqual({ cmd: ["cmd.exe"], pty: false, zshShim: false })
  expect(shellCommand("win32", { SHELL: "/bin/zsh" }, { pwsh: true })).toEqual({ cmd: ["pwsh", "-NoLogo"], pty: false, zshShim: false })
})

test("linux uses XDG paths, xdg-open and sh", () => {
  expect(controlEndpoint("linux", {}, H)).toBe(H + "/.local/share/browser/control.sock")
  expect(statsPath("linux", { XDG_DATA_HOME: "/x" }, H)).toBe("/x/browser/stats.jsonl")
  expect(openUrlCommand("linux", "u")).toEqual(["xdg-open", "u"])
  expect(appRunningCommand("linux").cmd[0]).toBe("pgrep")
  expect(shellCommand("linux", {})).toEqual({ cmd: ["/bin/sh", "-l"], pty: true, zshShim: false })
})
