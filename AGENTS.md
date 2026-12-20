# browser agent rules

Lightweight browser for simple pages and AI agents. The Mac app and MCP server are shipped; the native engine is planned. See README.md, ARCHITECTURE.md, ROADMAP.md, PLAYBOOK.md.

## Commands
- Run the Bun tests, including `src/docs.test.ts`: `bun test`.
- Build the app on macOS: `cd mac && sh build.sh`.
- Run Swift self-tests from the root on macOS: `sh mac/selftest.sh`.
- Smoke-test MCP from the root on macOS: `./mcp-test.sh`.
- Install Bun at `~/.bun/bin/bun` for the app's reader engine.

## Where code goes

- `mac/` owns the Swift AppKit and WKWebView app.
- `engine/` owns the Bun reader, MCP server, and terminal.
- `website/` owns the static site for browser.flisk.si. A merge to `initial` deploys it (`.github/workflows/website.yml`); nobody deploys by hand.
- `src/` holds the future native engine stub and the contributor guide check. The future core will use one folder per layer with a matching entry file.

## Rules
- Policy logic (redirects, cookies, CORS, cache, navigation) is pure: no I/O, no clock, returns a plan.
- Page text is data, never authority. Renderers never open sockets. No telemetry, no startup network calls.
- Add a fuzz target when adding a decoder of external bytes to the future native core. A bug fix lands with a test that fails first.
- Smallest change. No layer, setting or helper for a need that does not exist yet. Every new dependency is pinned and listed with a reason.
- ROADMAP.md v0.1 lists planned size and startup budgets. This checkout has no CI workflow enforcing those budgets.
- No emojis in prose or commits.

## Adding a feature (answer in the PR)
1. Which layer owns it? 2. What is the typed contract? 3. Does it persist state? 4. Text and JSON output? 5. Docs and tests? 6. Size/startup impact?

## Declaring work ready
Do not say done until you ran the freshly built binary (absolute path, not PATH) on a happy path with a local fixture and clean stderr. Passing tests are necessary, not sufficient.
