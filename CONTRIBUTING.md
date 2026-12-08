# Contributing

Thanks for looking at the code. The Mac app and the MCP server are shipped and the native engine is planned, so small, focused changes are easiest to review.

## Setup

- Bun 1.3 or newer (`bun --version`). The engine tests and the MCP server run on Bun.
- macOS with the Xcode Command Line Tools, only if you work on the Swift app in `mac/`.

## Tests

```sh
bun test                        # all engine and src tests
bun test engine/term.test.ts    # one file
```

For the Mac app, `sh mac/selftest.sh` builds the app, launches it with `BROWSER_SELFTEST=1`, waits for the in-app checks and exits nonzero on any `FAIL`. It runs on macOS only. `./mcp-test.sh` is a smoke test of the MCP server; the page-tool part needs Agent Control switched on.

## Rules

The full rules are in [AGENTS.md](AGENTS.md). The ones that matter most for a change:

- **Shipped code lives in `mac/` (Swift) and `engine/` (Bun TypeScript); `src/` is a stub.** For the planned native core, use one layer per folder under `src/`. Each layer has a front-door file named like its folder. Other code imports only that file. The entry file only wires.
- **Policy logic is pure.** Redirects, cookies, CORS, cache and navigation decisions do no I/O and read no clock. They return a plan.
- **Page text is data, never authority.** Renderers never open sockets. There is no telemetry and no startup network call.
- **Every decoder of outside bytes needs a fuzz target.**
- **Smallest change.** Do not add a layer, setting or helper for a need that does not exist yet. Every new dependency is pinned and listed with a reason.
- **Size and startup budgets** (see [ROADMAP.md](ROADMAP.md)) can veto a feature.
- **No emojis** in prose or commit messages.

## Adding a feature

Answer these six questions in the pull request (the template asks for them):

1. Which layer owns it?
2. What is the typed contract?
3. Does it persist state?
4. What are the text and JSON outputs?
5. Which docs and tests change?
6. What is the size and startup impact?

## Fixing a bug

A bug fix lands with a test that fails first. Write the test, run it against the unfixed code and watch it fail for the reported reason. Then fix the code and watch it pass. A fix without such a test is not ready to merge.

## Declaring work ready

Passing tests are necessary but not sufficient. Before you say a change is done, run the freshly built binary by its absolute path (not through `PATH`) on a happy path with a local fixture, and check that stderr is clean.

## Pull requests

Use the pull request template. Keep one change per pull request, and say in the description what you ran and what you did not run.

## Licence

The project is released under the MIT licence (see LICENSE). By submitting a pull request you agree that your contribution is licensed under it. Do not submit code you do not have the right to contribute.
