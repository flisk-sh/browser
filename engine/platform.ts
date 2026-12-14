// Per-OS paths and commands as pure functions: platform and env are parameters, so Windows behaviour is testable anywhere.
// Darwin results equal the values that were hard-coded in control.ts, mcp.ts and term.ts. See docs/adr/0003-windows-engine-stack.md.

export type Platform = "darwin" | "win32" | "linux" | (string & {})
export type Env = Record<string, string | undefined>

const win = (...parts: string[]) => parts.join("\\")

/** Directory holding the app's socket and stats file. */
function dataDir(platform: Platform, env: Env, home: string): string {
  if (platform === "darwin") return home + "/Library/Application Support/browser"
  if (platform === "win32") {
    const base = env.LOCALAPPDATA || win(env.USERPROFILE || home, "AppData", "Local")
    return win(base, "browser")
  }
  return (env.XDG_DATA_HOME || home + "/.local/share") + "/browser"
}

/** Where the control client connects: an AF_UNIX socket path (BROWSER_CONTROL_SOCK overrides). */
export function controlEndpoint(platform: Platform, env: Env, home: string): string {
  if (env.BROWSER_CONTROL_SOCK) return env.BROWSER_CONTROL_SOCK
  const dir = dataDir(platform, env, home)
  return platform === "win32" ? win(dir, "control.sock") : dir + "/control.sock"
}

/** Path of the local load-time stats file. */
export function statsPath(platform: Platform, env: Env, home: string): string {
  const dir = dataDir(platform, env, home)
  return platform === "win32" ? win(dir, "stats.jsonl") : dir + "/stats.jsonl"
}

/** argv that hands a URL to the OS protocol handler. Always an array, never a shell string. */
export function openUrlCommand(platform: Platform, url: string): string[] {
  if (platform === "win32") return ["cmd", "/c", "start", "", url]
  if (platform === "linux") return ["xdg-open", url]
  return ["open", url]
}

/** argv that checks whether the app runs, and how to read the result. */
export function appRunningCommand(platform: Platform): { cmd: string[]; running: (exitCode: number, stdout: string) => boolean } {
  if (platform === "win32") {
    // tasklist exits 0 even with no match, so look for the image name in its output
    return { cmd: ["tasklist", "/FI", "IMAGENAME eq browser.exe", "/NH"], running: (code, out) => code === 0 && /browser\.exe/i.test(out) }
  }
  const pattern = platform === "darwin" ? "browser.app/Contents/MacOS/browser" : "browser"
  return { cmd: ["pgrep", "-f", pattern], running: code => code === 0 }
}

/** Shell to start for the terminal, with its arguments and whether a pty (and the zsh shim) can be used. */
export function shellCommand(platform: Platform, env: Env, opts: { pwsh?: boolean } = {}): { cmd: string[]; pty: boolean; zshShim: boolean } {
  if (platform === "win32") {
    const shell = opts.pwsh ? "pwsh" : env.COMSPEC || "cmd.exe"
    return { cmd: opts.pwsh ? [shell, "-NoLogo"] : [shell], pty: false, zshShim: false }
  }
  const shell = env.SHELL || (platform === "darwin" ? "/bin/zsh" : "/bin/sh")
  return { cmd: [shell, "-l"], pty: true, zshShim: /zsh$/.test(shell) }
}

/** argv that starts the app when it is not running. Darwin keeps the bundle-id launch; other OSes go through the protocol handler. */
export function launchAppCommand(platform: Platform): string[] {
  return platform === "darwin" ? ["open", "-b", "si.flisk.browser"] : openUrlCommand(platform, "flisk-browser://")
}

// The platform the engine runs on. BROWSER_PLATFORM stubs it (tests only) so Windows behaviour is checkable on any OS.
export const currentPlatform = (): Platform => process.env.BROWSER_PLATFORM || process.platform

/** argv that kills a process and its children on win32 (taskkill /T /F); null on POSIX, where the process group is signalled instead. */
export function killTreeCommand(platform: Platform, pid: number): string[] | null {
  if (platform !== "win32") return null
  return ["taskkill", "/PID", String(Math.floor(pid)), "/T", "/F"]
}

/** Environment for the terminal child: secrets dropped, TERM set, zsh shim only where shellCommand allows it. */
export function termEnv(platform: Platform, env: Env, home: string, zdotDir: string): Record<string, string> {
  const out: Record<string, string> = {}
  for (const [k, v] of Object.entries(env)) if (v !== undefined && !/^(TERM_TOKEN|BENCH|BROWSER_DEMO)$/.test(k)) out[k] = v
  out.TERM = "xterm-256color"; out.COLORTERM = "truecolor"
  if (shellCommand(platform, env).zshShim && !env.FLISK_TERM_RAW) {
    out.FLISK_ZDOTDIR_ORIG = env.ZDOTDIR || home; out.ZDOTDIR = zdotDir
  }
  return out
}
