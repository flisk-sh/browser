# ICE scores

ICE = Impact x Confidence x Ease / 100, each rated 1-10. These are rough guesses, not measurements. Sorted by ICE, highest first.

| # | Feature | Impact | Confidence | Ease | ICE | Note |
|---|---|---|---|---|---|---|
| 1 | HTML5 parser (html5ever) + DOM | 10 | 9 | 8 | 7.20 | Reuse a proven crate. Core of everything. |
| 2 | TLS 1.3 + OS cert store | 10 | 9 | 8 | 7.20 | rustls. Do not write crypto. |
| 3 | Headless fetch CLI (--dump html, md, png, pdf) | 9 | 9 | 8 | 6.48 | Lightpanda has this. Fastest path to a usable product. |
| 4 | HTTP/1.1+2 networking process | 10 | 9 | 7 | 6.30 | Use hyper or libcurl. Sandbox separation is the extra work. |
| 5 | Native MCP server + agent mode | 9 | 8 | 8 | 5.76 | Cheap and differentiating. Fits fx's MCP/ACP style. |
| 6 | CI startup-time and binary-size budget | 7 | 9 | 9 | 5.67 | Direct borrow from fx. Keeps it lightweight over time. |
| 7 | Reader mode / HTML to Markdown | 8 | 8 | 8 | 5.12 | Great fit for a lightweight engine and for agents. |
| 8 | Built-in adblock + tracker blocking | 8 | 8 | 7 | 4.48 | Filter-list parser in the network process. |
| 9 | System webview fallback mode (WKWebView/WebKitGTK) | 9 | 8 | 6 | 4.32 | The honest answer to compatibility. Not our engine. |
| 10 | CDP / WebDriver-BiDi server | 8 | 8 | 6 | 3.84 | Puppeteer/Playwright compatibility. Subset first. |
| 11 | Web Platform Tests harness (conformance gate) | 8 | 8 | 6 | 3.84 | Without it, progress cannot be measured. |
| 12 | Tabs/URL bar/history/bookmarks UI | 8 | 8 | 6 | 3.84 | Standard shell. Terminal UI first is easier. |
| 13 | Image decode (PNG/JPEG/WebP/GIF/SVG) in isolated helper | 8 | 8 | 6 | 3.84 | Decoders are a classic exploit surface, so isolate them. |
| 14 | QuickJS-ng embedding + DOM bindings | 9 | 8 | 5 | 3.60 | Engine is easy to embed. Writing the DOM API surface is the long tail. |
| 15 | Cookies + CORS + cache | 9 | 8 | 5 | 3.60 | Security-critical, easy to get subtly wrong. |
| 16 | CSS parse + cascade + inheritance | 10 | 7 | 5 | 3.50 | Reuse a parser. The cascade and values are a lot of work. |
| 17 | Print to PDF (paged media, @page) | 8 | 7 | 5 | 2.80 | Own PDF writer plus pagination. Realistic if layout is ours. |
| 18 | Font shaping + system font fallback | 8 | 7 | 5 | 2.80 | rustybuzz. CJK and RTL are the hard part. |
| 19 | WebAssembly via wasmi/wasm3 | 6 | 7 | 6 | 2.52 | Works, interpreted and slow. QuickJS has no Wasm. |
| 20 | Private window + storage partitioning | 6 | 7 | 6 | 2.52 | Mostly policy in the storage layer. |
| 21 | Devtools: DOM tree, network, console | 7 | 7 | 4 | 1.96 | Can ride on CDP with a web-based frontend. |
| 22 | Block/inline/flex layout | 10 | 6 | 3 | 1.80 | The hardest rendering piece. Flex first, grid later. |
| 23 | Agent panel using libfx/fx ACP | 5 | 6 | 6 | 1.80 | Embeds fx as a component. fx is experimental. |
| 24 | Multi-process + OS sandbox per site | 9 | 6 | 3 | 1.62 | Large security win, different on each OS. |
| 25 | Canvas 2D (tiny-skia) | 5 | 6 | 5 | 1.50 | Common on pages, not essential. |
| 26 | Accessibility tree + keyboard navigation | 8 | 6 | 3 | 1.44 | Important and often skipped. Platform bridges are hard. |
| 27 | CSS grid, tables, positioned and floated layout | 8 | 6 | 3 | 1.44 | Needed for real-world pages. |
| 28 | Wasm Linux sandbox (unkernel) for extensions and tools | 6 | 4 | 3 | 0.72 | Cool, but GPL-2.0, needs JSPI, and its claims are unverified. Stretch goal. |
| 29 | E2E-encrypted bookmark/history sync | 4 | 5 | 3 | 0.60 | Nice to have, far later. No surveyed reference. |
| 30 | Minimal WebExtensions subset | 6 | 4 | 2 | 0.48 | Huge API surface. Defer it. |
| 31 | Video/audio playback and DRM | 7 | 3 | 2 | 0.42 | Pull in a platform media framework. DRM is effectively out. |
| 32 | Own full JIT JS engine | 6 | 2 | 1 | 0.12 | Not realistic. Use QuickJS-ng. |
