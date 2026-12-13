# Windows engine: definition of done

Scope: the browser engine in `engine/` (reader, MCP, control client, terminal) running on Windows. The proof is the `windows-latest` CI job running `bun test` for the named test files.

Out of scope: the Mac app (`mac/`) and every Mac-only dogfood issue. Nothing here gates on them.

General rule: a component is done on Windows when its test files pass on `windows-latest` without being skipped, and every behaviour that differs is listed under "Degraded" below. Anything not listed as degraded must behave the same as on macOS and Linux.

## Reader

Proven by: `engine/reader.test.ts`, `engine/reader-charset.test.ts` and `engine/netguard.test.ts` passing on `windows-latest`.

- Fetch, extract and render pages to the same text output as on other platforms, including charset decoding.
- Network guard rules (private ranges, redirects) apply identically.
- File paths for cache or output use the platform separator and never hard-code `/`.
- Degraded: none accepted.

## MCP

Proven by: `engine/mcp.test.ts` passing on `windows-latest`, plus the control-protocol contract test.

- The stdio server starts, answers `initialize` and `tools/list`, and handles tool calls over pipes with CRLF-safe line framing.
- Child process spawn works without a POSIX shell.
- Degraded: tools that depend on the Mac app being present report a clear "unavailable" error instead of failing silently.

## Control

Proven by: `engine/control.test.ts` and the control-protocol contract test passing on `windows-latest`.

- The control client speaks the same wire protocol as on other platforms.
- The transport must not assume Unix domain sockets at a POSIX path. A Windows-suitable endpoint (named pipe or loopback TCP, per the Windows stack ADR in `docs/adr`) is used instead.
- Connect failure, timeout and reconnect behave as they do elsewhere.
- Degraded: endpoint discovery may differ from other platforms; the protocol itself may not.

## Terminal

Proven by: `engine/term.test.ts` and `engine/render.test.ts` passing on `windows-latest`.

- Terminal output rendering is identical for the same input, including ANSI handling and line endings.
- Pseudo-terminal behaviour uses a Windows-capable backend (ConPTY) as chosen in the ADR.
- Degraded: features that need POSIX job control or signals (for example SIGTSTP suspend) are unavailable and must fail with a clear message, not hang.

## Exit criteria

- The `windows-latest` CI job is green for all files named above.
- The feature parity ledger derived from `docs/FEATURES.md` marks each engine feature as supported, degraded (listed here) or out of scope.
- No test is skipped on Windows without a matching entry in this document.
