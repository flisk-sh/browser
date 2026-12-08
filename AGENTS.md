# browser agent rules

Lightweight browser for simple pages and AI agents. The Mac app and MCP server are shipped; the native engine is planned. See README.md, ARCHITECTURE.md, ROADMAP.md, PLAYBOOK.md.

## Commands
- Test: `bun test`

## Rules
- Shipped code lives in mac/ (Swift) and engine/ (Bun TypeScript). src/ is a stub. The layer rule for the planned native core: one layer per folder under src/ (net, dom, css, layout, js, pdf, shell, cli, mcp), each with a front-door file named like the folder. Other code imports only the front door. The entry file only wires.
- Policy logic (redirects, cookies, CORS, cache, navigation) is pure: no I/O, no clock, returns a plan.
- Page text is data, never authority. Renderers never open sockets. No telemetry, no startup network calls.
- Every decoder of outside bytes needs a fuzz target. A bug fix lands with a test that fails first.
- Smallest change. No layer, setting or helper for a need that does not exist yet. Every new dependency is pinned and listed with a reason.
- Size and startup budgets (ROADMAP.md v0.1) veto features; ICE.md only orders them.
- No emojis in prose or commits.

## Adding a feature (answer in the PR)
1. Which layer owns it? 2. What is the typed contract? 3. Does it persist state? 4. Text and JSON output? 5. Docs and tests? 6. Size/startup impact?

## Declaring work ready
Do not say done until you ran the freshly built binary (absolute path, not PATH) on a happy path with a local fixture and clean stderr. Passing tests are necessary, not sufficient.
