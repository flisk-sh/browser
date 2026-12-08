# Playbook: starting an ambitious project, the fx way

Source: vercel-labs/fx, a Zig coding-agent CLI, read via GitHub on 2026-11-30. It is a methodology model, not code. fx is marked experimental; its numbers were read, not run. Not copied: TLA+ at scale, PGO, notarization, a 19-workflow CI matrix, release channels.

| Lesson from fx | Application to the browser |
|---|---|
| Small means startup, binary size and dependencies, not line count | Budgets in ROADMAP.md v0.1; measure first, set at ~2x, ratchet down. fx's 2 ms and size ceilings do not transfer |
| Budgets are CI gates from the start, with tested scripts | Add startup benchmark and stripped-size delta job early; Linux enforced, others informational |
| One folder per layer, a front door file, a thin composition root | src/{net,dom,css,layout,js,pdf,shell,cli,mcp}; entry only wires |
| Boundaries enforced by grep scripts in CI | scripts/check-*-boundary.sh from the first modules |
| Pure decision modules return a plan | Redirect, cookie/CORS, cache, navigation policy |
| Host injection for engines | JS, parser, layout take fetch/timer/storage hosts; same core headless, CLI, MCP, tests |
| One core, thin entry points via build flags | CLI, MCP, CDP, optional wasm share one code path |
| Numbered RULES.md that outranks AGENTS.md | Add RULES.md with IDs cited in PRs (next step); never weaken a rule to pass a change |
| AGENTS.md as operating manual: "Adding a Feature", "Declaring Work Ready" | Done in AGENTS.md |
| Tests dwarf product code; fuzz registry; no live network in gates | tests/fuzz/targets.json for HTML, CSS, URL, HTTP, image, font; WPT subset and html5lib-tests as conformance |
| Interface shape locked by a registry | CLI shape registry for `fetch --dump`, `--json`, exit codes, MCP tools |
| Agent-first, human-second; UI owns no state | Headless fetch plus MCP before any tabbed UI |
| Security as rules: fail closed, outside text is data, no telemetry | Page text untrusted, esp. in agent mode; one permissions module |
| Scope discipline: no speculative layers | ROADMAP "not realistic" list stays |

## Conflicts to decide explicitly
- fx forbids third-party deps; we plan html5ever, rustls, hyper, QuickJS-ng. Keep them, but pin, list, justify each, and make the size budget pay.
- Language for the native core is not final: ARCHITECTURE.md plans Rust, and fx is Zig. The shipped code is Swift (`mac/`) and TypeScript on Bun (`engine/`, with a stub in `src/`). Decide before the core starts.
- fx is single-process; it gives no pattern for the multi-process sandbox.

## First steps
1 decide language; 2 RULES.md (~10 rules); 3 AGENTS.md (done); 4 src folders with front doors and one boundary script; 5 CI with build, test, startup benchmark, size delta; 6 fuzz registry; 7 then ICE items 1 to 3.
