# ADR 0003: Windows stack for the engine

Status: accepted
Date: 2026-12-14

## Context

The Bun engine in `engine/` (reader, MCP server, Agent Control client, terminal) was written for macOS. Four places assume it: `engine/control.ts` connects to a Unix socket, checks the app with `pgrep` and launches it with `open`; `engine/mcp.ts` opens URLs with `open` and reads stats from `~/Library/Application Support/browser/stats.jsonl`; `engine/term.ts` starts a zsh with a pty and a ZDOTDIR shim.

The goal is that the engine works on Windows, proven on a `windows-latest` CI job. `engine/probe-windows.ts` reports which Bun capabilities work on a platform (Unix socket listen/connect, `Bun.spawn` terminal pty). The Windows app shell does not exist yet, so the engine must run on its own and talk to the app only through the same wire protocol (see the control contract test).

## Decision

1. **Control endpoint.** The default is an AF_UNIX socket at `%LOCALAPPDATA%\browser\control.sock`, the Windows counterpart of the macOS socket. Windows 10 1803 and later support AF_UNIX, and Bun can listen and connect on it. The wire protocol (newline JSON each way) does not change. The fallback is a named pipe, `\\.\pipe\flisk-browser-control`, used only if the probe from ci-baseline shows that Bun cannot do the Unix socket on Windows. The endpoint is chosen in one function, so the rest of `control.ts` does not know which one it is.
2. **Open-URL and app-running detection.** `open flisk-browser://...` becomes `cmd /c start "" "flisk-browser://..."`, which hands the URL to the registered protocol handler. `pgrep -f browser.app/...` becomes `tasklist /FI "IMAGENAME eq browser.exe" /NH` and a check that the image name appears in its output (`tasklist` exits 0 even with no match). Arguments go as an array to `Bun.spawn`, never through a shell string, so a URL cannot inject commands.
3. **Stats path.** `browser_stats` reads `%LOCALAPPDATA%\browser\stats.jsonl`. The macOS path stays on macOS. The path is resolved in one helper, and a missing file still means "No stats yet."
4. **Terminal.** There is no Bun pty on Windows, so the terminal runs in a degraded pipe mode. It starts a shell from `COMSPEC`, or `pwsh` when it is installed and requested, with piped stdin and stdout and no pty (no raw keys, no resize, no full-screen programs). The process tree is stopped with `taskkill /T /F /PID <pid>`, because killing only the shell leaves its children running. There is no ZDOTDIR shim: that trick is zsh only, so on Windows the person's own prompt is used as it is.

## Consequences

- Same protocol, one endpoint function: the contract test covers both platforms, and a Windows client is not a second implementation.
- The Unix socket path has a length limit (about 100 characters). `%LOCALAPPDATA%` paths are normally short enough, but a long user profile path could break it. The named pipe fallback avoids this.
- `tasklist` matches an image name, not a full path, so another program called `browser.exe` would count as the app. We accept this for now.
- The Windows terminal is weaker than the macOS one: no colors from programs that need a tty, no cursor addressing. Tests for it check that commands run and the tree dies, not that it looks right.
- Falling back to a named pipe later changes one function and the CI job, not the protocol.

## Alternatives considered

- **Named pipe as the default.** It works on every Windows, but Bun's support is less certain than for Unix sockets, and it would make the endpoint differ from macOS. Kept as the fallback.
- **TCP on localhost.** Any local program or web page could reach it, which conflicts with the rule that Agent Control is local and opt-in. Rejected.
- **ConPTY through a native helper.** It would give a real terminal, but it adds a native dependency and build step. Deferred.
- **Killing only the shell process.** Leaves orphan children. Rejected in favor of `taskkill /T /F`.
