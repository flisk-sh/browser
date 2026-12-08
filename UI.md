# UI direction: sidebar-first, agent-friendly browser UI

Reference points, not copies. ICE = Impact x Confidence x Ease / 100, rough guesses.

| Feature | From | I | C | E | ICE | Note |
|---|---|---|---|---|---|---|
| Vertical sidebar tabs | Arc | 8 | 9 | 8 | 5.76 | Done (mac/Sidebar.swift). Pure shell layout, no engine work. |
| Command bar (search, tabs, actions) | Arc | 9 | 9 | 8 | 6.48 | Done (Focus Command Bar, Command Palette). One input drives everything; also the agent entry point. |
| Minimal chrome-less window | Arc | 6 | 9 | 8 | 4.32 | Hide toolbar, show on hover. |
| Pinned tabs | Arc | 6 | 9 | 8 | 4.32 | Done (pinned grid, select_pins). Persisted list per space. |
| Spaces (separate profiles per context) | Arc | 8 | 7 | 6 | 3.36 | Done (mac/Browser.swift newSpace). Needs per-space cookie jar and storage. |
| Split view | Arc | 6 | 7 | 5 | 2.10 | Done (mac/Layout.swift split layouts). Needs two live views in one window. |
| Address bar that is also the chat | Dia | 9 | 7 | 6 | 3.78 | Reuses the command bar; needs a model backend. |
| Chat with this page | Dia | 8 | 8 | 7 | 4.48 | Reader mode / HTML-to-Markdown is already planned. |
| AI that sees all open tabs | Dia | 8 | 6 | 4 | 1.92 | Costly: context pipeline, privacy, token budget. |
| Skills / saved prompt shortcuts | Dia | 6 | 8 | 7 | 3.36 | Just stored prompts plus the command bar. |

## Build order
1. Command bar and sidebar tabs (done).
2. Pinned tabs (done), minimal window (not started).
3. Chat with this page, then skills (build on reader mode and the MCP server).
4. Spaces, split view (done).
5. Tab-aware AI last: bring-your-own-key, opt-in, local-first.
