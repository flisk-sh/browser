# Roadmap

Ordered by ICE (see ICE.md), grouped into phases. Honest scope: v0.1 is an agent-oriented headless browser; a full browser is multi-year.

## Shipped today

- Mac app: vertical sidebar tabs, command bar and palette, pinned tabs, spaces, profiles, split-view layouts, terminal pane, Agent Control (opt-in).
- Bun reader: static fetch, strip and restyle on 127.0.0.1:7777.
- MCP server: the tools `tools/list` returns, including page tools that drive the Mac app when Agent Control is on.
- Engine tests: run `bun test`.

## v0.1 (weeks): headless agent browser

- HTML5 parser (html5ever) + DOM (ICE 7.20)
- TLS 1.3 + OS cert store (7.20)
- Headless fetch CLI, `--dump html|md|png|pdf` (6.48)
- HTTP/1.1+2 networking process (6.30)
- Native MCP server + agent mode (5.76)
- CI startup-time and binary-size budget (5.67)
- Reader mode / HTML to Markdown (5.12)
- CDP subset (3.84)

Budget note (v0.1): fx supports this. Its CI fails a PR when a benchmarked command exceeds 2 ms mean on Linux, warns on a binary-size delta above about 50 KiB per PR vs base, and enforces release size ceilings. Do not copy those numbers (a Zig static CLI). From the first runnable binary: benchmark `browser --version` and `browser fetch file://fixture.html --dump md` (Linux enforced, other OS informational), report stripped-size delta vs base, set first budgets at about 2x the measured median, then ratchet down. Unverified: fx's numbers were read from its docs, not run.

## v0.2 (a few months): static rendering of simple pages

- Adblock + tracker blocking (4.48)
- Web Platform Tests harness (3.84)
- Tabs/URL bar/history UI, terminal first (3.84)
- Image decode in isolated helper (3.84)
- QuickJS-ng + DOM bindings (3.60)
- Cookies + CORS + cache (3.60)
- CSS parse + cascade (3.50)
- Print to PDF (2.80), font shaping (2.80)
- Block/inline/flex layout (1.80)

## v0.3 and beyond

- System webview fallback (4.32), pulled earlier if compatibility blocks users
- WebAssembly via wasmi/wasm3 (2.52), private window (2.52)
- Devtools (1.96), multi-process OS sandbox (1.62), Canvas 2D (1.50)
- Accessibility (1.44), CSS grid/tables/floats (1.44)

## Stretch / deferred

- Wasm Linux sandbox (0.72), E2E sync (0.60), WebExtensions subset (0.48), video/DRM (0.42), own JIT (0.12, not planned)

## Not realistic soon

Full grid fidelity, JIT-class JS speed, DRM, WebGL/WebGPU, extension store, Chrome-level compatibility.
