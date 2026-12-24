# ADR 0004: The device preview gives a page what the phone's browser gives it

Status: accepted
Date: 2026-12-24

## Context

The device preview showed "iPhone 15 / 16" as a page of 393 x 852. That is the whole screen. Safari keeps the status bar and the address bar, and leaves a page 393 x 659. A menu of chat.flisk.si looked fine in the preview while its most important row was below the screen of a real phone. "Open in iOS Simulator" falls back to this preview when Xcode is missing, so on such a Mac it is the only phone there is.

An agent that checked that page also ended the app: Agent Control took the path "Tools", which is a menu and not an item, and sent an action nobody implements.

## Decision

1. **A phone preset has browser bars**, upright and in landscape. The page gets the screen without them. The bars are drawn plainly, with a clock and the host name.
2. **The numbers in the toolbar, the device menu and the palette are the page's size**, because that is what CSS sees.
3. **The sizes come from a source.** iPhone 15 and Pro Max, upright and in landscape, and the height of the Pixel 8 are those of the Playwright device list. The bars of the iPhone SE and the Galaxy S24, and the landscape bars of the Android phones, are estimates.
4. **Tablets, laptops and Responsive have no bars.** Nothing is claimed for them.
5. **Agent Control refuses the path of a menu** and names the items in it. An action with no target is refused too.

## Answers to the feature checklist (AGENTS.md)

1. Layer: the macOS shell, `mac/Device.swift` and `mac/AgentControlOps.swift`.
2. Typed contract: `DevicePreset.page(landscape:)` and `DeviceState.pageSize`.
3. Persists state: nothing new.
4. Text and JSON output: `menu` returns an error for a menu path instead of ending the app.
5. Docs and tests: this ADR and `mac/SelfTestDevice.swift`.
6. Size and startup: one small Swift file, no startup work.

## Considered options

- **A switch for the bars.** Rejected: nobody needs the wrong height, and Responsive takes any size.
- **Only the iOS Simulator.** Rejected: it needs Xcode, which is many gigabytes.

## Consequences

- The bars do not hide when the page scrolls, as they do on a phone. The preview shows the smaller page, where things fail to fit.
- It is WebKit of the Mac, not of the phone. A real iPhone or the iOS Simulator is still the last word.
