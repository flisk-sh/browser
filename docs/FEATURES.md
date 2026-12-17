# Browser feature gap analysis (macOS WKWebView app)

Scope: `mac/` (Swift, WKWebView). Status key:
- **have**: implemented in repo
- **buildable now**: public APIs, no special entitlement
- **needs Apple entitlement**: requires a restricted entitlement or paid program approval
- **not possible in WKWebView**: blocked by WebKit or the platform for this app type

Repo check (grep of `mac/*.swift`, `build.sh`): no `runOpenPanel`, `WKDownload`, `webView.find`, `printOperation`, `createPDF`, `pageZoom`, JS dialog delegates, `isInspectable`, media capture delegate, or `elementFullScreenEnabled`. `nonPersistent()` is used only for Terminal, Panes, Profiles and cold loads (Browser.swift:1222), not for a user-facing private window. Tracker blocking exists (Browser.swift:162, `WKContentRuleList`; Chrome.swift:258 counter, an upper bound).

## Feature table (40 features)

| # | Feature | Status | Effort | Next step |
|---|---|---|---|---|
| 1 | Tabs | have | M | Add tab search (Cmd+Shift+A) over open tab titles and URLs. |
| 2 | Pinned tabs and tab groups | have | S | Persist pin and group state across launches. |
| 3 | Ad and tracker blocking | have | S-M | Show per-page blocked count from the rule list; add per-site allowlist. |
| 4 | Profiles (isolated cookies and logins) | have | M | Add UI to create and delete profiles, each with its own `WKWebsiteDataStore(forIdentifier:)`. |
| 5 | Dark mode and appearance | have | S | Follow system appearance; expose a per-site force-dark option. |
| 6 | Device and user-agent emulation | have | S | Add a device preset menu in the developer menu. |
| 7 | Command palette (Cmd+K) | have | S | Index bookmarks and history once those exist. |
| 8 | Terminal pane | have | - | Keep as is (non-browser feature). |
| 9 | Find in page (Cmd+F) | buildable now | S | Add find bar; call `webView.find(_:configuration:completionHandler:)` with `WKFindConfiguration`. See spec `find-in-page`. |
| 10 | File upload picker | buildable now | S | Implement `WKUIDelegate.webView(_:runOpenPanelWith:initiatedByFrame:completionHandler:)` on every web view. Without it, `<input type=file>` does nothing. See spec `file-upload-picker`. |
| 11 | JS alert, confirm, prompt dialogs | buildable now | S | Implement the three `WKUIDelegate` JS panel methods with sheets. See spec `js-dialogs`. |
| 12 | Downloads manager | buildable now | M | Use `WKDownload` (macOS 11.3+) and a download list UI. See spec `downloads-manager`. |
| 13 | Private window | buildable now | S | Add File > New Private Window using one `WKWebsiteDataStore.nonPersistent()` per window, with history writes disabled. See spec `private-window`. |
| 14 | Print and save as PDF | buildable now | S | Use `printOperation(with:)` for Cmd+P; `createPDF(configuration:)` for direct PDF save. See spec `print-save-pdf`. |
| 15 | Page zoom (per site) | buildable now | S | Use `WKWebView.pageZoom`; store per host in UserDefaults; wire Cmd+/-, Cmd+0. |
| 16 | Browsing history | buildable now | M | Add own SQLite store, written on navigation commit, skipped in private windows. |
| 17 | Bookmarks | buildable now | M | Own store (JSON or SQLite); add toolbar star and bookmark manager. iCloud sync needs CloudKit entitlement (see sync). |
| 18 | Address bar suggestions | have | M | Inline completion and a dropdown from the local visit log plus a built-in site list (`mac/Autocomplete.swift`). No remote suggestions. See docs/adr/0002-address-bar-autocomplete.md. |
| 19 | Session restore on launch | buildable now | S-M | Save open tab URLs and selected tab on quit; restore on launch. |
| 20 | Reader mode | buildable now | M | Inject Readability.js via `WKUserScript`; render article in a separate view. |
| 21 | Picture-in-picture (video) | buildable now | S-M | Enable `allowsPictureInPictureMediaPlayback`; test on target macOS. Reports say flaky, so verify. |
| 22 | Element fullscreen (video) | have | S | `isElementFullscreenEnabled` on in tab configurations (Profiles.swift `makeConfig`, macOS 12.3+). See docs/adr/0001-element-fullscreen.md. |
| 23 | AirPlay from web video | buildable now | S | Default on (`allowsAirPlayForMediaPlayback`); add `AVRoutePickerView` button if wanted. Confirm on device. |
| 24 | Camera, microphone, location prompts | buildable now | M | Implement `WKUIDelegate.webView(_:requestMediaCapturePermissionFor:...)`; add `NSCameraUsageDescription`, `NSMicrophoneUsageDescription`, `NSLocationUsageDescription`. |
| 25 | Web context menu (copy link, open in new tab, inspect) | buildable now | S-M | Customize menu in `WKWebView` subclass `willOpenMenu`; add Inspect when devtools on. |
| 26 | Share sheet | buildable now | S | `NSSharingServicePicker` from toolbar button with current URL. |
| 27 | Spellcheck in fields | buildable now | S | Enable continuous spellcheck for editable content (verify the exact WKWebView property on target macOS; not confirmed). |
| 28 | Web Inspector (devtools) | buildable now | S | `isInspectable = true` (macOS 13.3+), debug builds first. |
| 29 | Default browser registration | buildable now | S | `CFBundleURLTypes` already has only the `flisk-browser` scheme (build.sh:21). Add `http`/`https` schemes and `LSHandlerRank`. |
| 30 | Handoff and Continuity | buildable now | S | Publish `NSUserActivity` with current URL. |
| 31 | Open in system browser fallback | have (pattern) | S | Reuse `Passkeys.openInSystemBrowser` for any page that fails. |
| 32 | Password manager (own store) | buildable now | L | Encrypted store with key in Keychain (`Security`), unlock via `LocalAuthentication`, inject fills with `WKUserScript`. |
| 33 | Save-password prompt on login | buildable now | M | Detect form submit in `WKUserScript`; message via `WKScriptMessageHandler` (already used in Passkeys.swift). Depends on 32. |
| 34 | Address autofill (own store) | buildable now | M | Same injection pattern as 32; detect `autocomplete` attributes. |
| 35 | Card autofill (own store) | buildable now | L | Possible, but storing full card numbers is a PCI scope problem. Recommend storing nothing beyond a name and last four digits. |
| 36 | Contacts-based autofill | buildable now | M | `Contacts.framework`, `NSContactsUsageDescription`, TCC prompt. Off-pattern for browsers. |
| 37 | Passkeys (WebAuthn) on all sites | have (local provider) | L | Without Apple's entitlement the app answers WebAuthn itself: `Passkeys.swift` replaces create/get, keys in the Keychain under Touch ID, real attestation/assertion verified by `SelfTestPasskey.swift`. With the entitlement (`build.sh` + `PROFILE`) WebKit's platform authenticator takes over. Still missing: hybrid transport, PRF, largeBlob, iCloud sync. |
| 38 | iCloud Keychain passwords in the app | not possible in WKWebView | L | Needs an `ASCredentialProviderExtension` target; macOS autofill popup does not show third-party providers in reports. Not reachable from WKWebView alone. |
| 39 | Apple Pay on web (ApplePaySession) | not possible in WKWebView | L | WebKit bug 282078 (Oct 2024) says WKWebView on macOS lacks Apple Pay. Fix status unconfirmed. Needs paid Apple Developer account for native-app merchant ID only. |
| 40 | Payment Request API | not possible in WKWebView | M-L | Same WebKit gap as 39. Nothing native to add. |
| 41 | Fallback for failed checkout | buildable now | S | When a payment call fails, show toast offering "Open in Safari" via `NSWorkspace.open`. |
| 42 | Web push notifications | not possible in WKWebView | L | Not reliable for third-party WKWebView browsers. Use native notifications for app events only. |
| 43 | Sync across devices | needs Apple entitlement | L | CloudKit entitlement with paid Apple Developer account, or own sync server. |
| 44 | Translate whole page | buildable now | L | Extract text via JS, batch through `TranslationSession` (macOS 15+), write back to DOM. Translate.swift covers UI strings only. |
| 45 | Import from another browser | have | - | Bring bookmarks or tabs into sidebar folders and optionally import supported sign-ins, saved passwords, and extensions. See the [import guide](../README.md#import-from-another-browser). |
| 46 | Control: say it or type it, and the open page does it | have | M | Toolbar button and Control+Option+Space (`mac/ControlPanel.swift`). Speech on Flisk inference with nothing to hold and no setup, simple commands without an AI, Flisk's free AI for the rest with no key, a question before risky steps. Next: frames from other sites. |

(46 rows; the top-40 target was exceeded to cover the research list.)

## Apple requirements

### Passkeys (all sites)
1. Enroll in the Apple Developer Program (paid).
2. Request the browser-only entitlement `com.apple.developer.web-browser.public-key-credential` through Apple's request form. Only the Account Holder role can request it.
3. Wait for approval (slow; reports of confusion and error 1004 on some macOS builds).
4. Create a provisioning profile that includes the entitlement, with the app's bundle ID.
5. Sign with that profile. `build.sh` adds the entitlement only when `PROFILE` and `TEAM_ID` are set.
6. Without it: the app's own local passkey provider answers WebAuthn (see item 37), so sites work today; the entitlement only switches the keys to Apple's platform authenticator (iCloud Keychain, cross-device).

What we can do without it: keep the fallback, and document which sites need the system browser.

### Apple Pay and Payment Request
- Blocked by WebKit on macOS WKWebView (bug 282078). Not a signing or entitlement problem.
- No entitlement from us fixes this. Merchant ID and `com.apple.developer.in-app-payments` only matter for native apps.
- What we can do: item 41 (fallback to Safari). Re-test on each macOS release.

### Other restricted items
- CloudKit sync (item 43): paid program, CloudKit container.
- Developer ID signing and notarization for distribution outside the Mac App Store: paid program.
- A free Apple ID can run local unsigned builds without the restricted entitlements.

## Top 6 buildable-now features (ranked by user value / effort)

1. **Find in page** (9, S): biggest everyday gap, one API.
2. **File upload picker** (10, S): without it, many forms silently fail.
3. **JS dialogs** (11, S): pages hang or misbehave without the delegate.
4. **Downloads manager** (12, M): expected by every user.
5. **Private window** (13, S): the data stores already exist.
6. **Print and save as PDF** (14, S): one API, no new UI concepts.

Research sources in the input were from memory and forum posts; API availability marked "verify" in the table should be checked on the target macOS version before shipping.

```json
[{"id":"find-in-page","spec":"Add a find bar (NSView/SwiftUI) above the active WKWebView, toggled by Cmd+F (the shortcut label already exists in Layout.swift). On each query change call webView.find(query, configuration: cfg) { result in ... } where cfg is WKFindConfiguration with caseSensitive=false, wraps=true, backwards=(Shift held for Cmd+G previous). Use result.matchFound to show 'No matches' styling. Cmd+G and Shift+Cmd+G move next/previous. Escape hides the bar and runs evaluateJavaScript(\"window.getSelection().removeAllRanges()\"). Keep one bar per tab; hide it when switching tabs. Requires macOS 11+. Test on a page with iframes and on a page with no matches."},{"id":"file-upload-picker","spec":"Implement WKUIDelegate.webView(_:runOpenPanelWith:initiatedByFrame:completionHandler:) on the delegate object that every WKWebView in mac/Browser.swift and mac/Panes.swift uses (set webView.uiDelegate wherever a WKWebView is created; grep for WKWebView( to find them). Inside, create an NSOpenPanel: canChooseFiles=true, canChooseDirectories=parameters.allowsDirectories, allowsMultipleSelection=parameters.allowsMultipleSelection, then present it as a sheet on the browser window (panel.beginSheetModal(for:)) or runModal if no window. Call completionHandler(panel.urls) on OK and completionHandler(nil) on cancel. Call completionHandler exactly once. Test with a plain <input type=file> and <input type=file multiple>."},{"id":"js-dialogs","spec":"In the same WKUIDelegate used for uploads (mac/Browser.swift and mac/Panes.swift webviews), implement: webView(_:runJavaScriptAlertPanelWithMessage:initiatedByFrame:completionHandler:) returning Void, webView(_:runJavaScriptConfirmPanelWithMessage:initiatedByFrame:completionHandler:) returning Bool, and webView(_:runJavaScriptTextInputPanelWithPrompt:defaultText:initiatedByFrame:completionHandler:) returning String?. Show an NSAlert as a sheet on the tab's window. Title the alert with frame.request.url?.host (or the origin) so users know which site asked. Confirm returns true for OK and false for Cancel. Prompt returns the text field value or nil on cancel. Call each completionHandler exactly once, including when the window is closed mid-dialog (complete with the cancel value). Optional: after 3 dialogs from the same host within 10 seconds, show a checkbox to stop that page's dialogs."},{"id":"downloads-manager","spec":"Make the WKNavigationDelegate in mac/Browser.swift implement webView(_:navigationAction:didBecome:) and webView(_:navigationResponse:didBecome:) (macOS 11.3+). In decidePolicyFor navigationResponse, return .download when response.canShowMIMEType is false or the Content-Disposition header is attachment. Set download.delegate to a new DownloadManager singleton. In DownloadManager implement download(_:decideDestinationUsing:suggestedFilename:completionHandler:) that picks ~/Downloads/<name> with a unique suffix (name (1).ext) and calls completionHandler(url); implement download(_:didFailWithError:resumeData:) and downloadDidFinish via the download delegate. Observe download.progress.fractionCompleted with KVO for progress. On completion call NSWorkspace.shared.activateFileViewerSelecting([url]). Show a downloads list (popover from a toolbar button) with progress, Show in Finder, and Cancel. Persist nothing for private windows. Note the completion handler of decideDestinationUsing must be called exactly once."},{"id":"private-window","spec":"Add File > New Private Window (Cmd+Shift+N) in the app menu. Create a PrivateWindowController that owns one WKWebsiteDataStore.nonPersistent() and one WKProcessPool-free WKWebViewConfiguration pointing at that store; every tab in that window reuses this configuration so cookies and logins are shared only inside the window. Add an isPrivate flag on the tab/browser model. Guard every history write, bookmark-suggestion write and session-restore write with !isPrivate. Show a 'Private' badge in the toolbar and tint the title bar. When the window closes, release the store (nonPersistent store data is discarded). Do not reuse the cold-cache config at Browser.swift:1222 for private tabs. Test: log into a site in a private window, close it, open a new private window, confirm the login is gone; check the history file is unchanged."},{"id":"print-save-pdf","spec":"Add File > Print (Cmd+P) to the browser menu. Action: let printInfo = NSPrintInfo.shared.copy() as! NSPrintInfo; set printInfo.isHorizontallyCentered=false and sensible margins; let op = webView.printOperation(with: printInfo); op.showsPrintPanel = true; op.showsProgressPanel = true; op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil). The system print panel already offers Save as PDF, so no extra code is needed for that option. Optionally add File > Save Page as PDF (no print panel): webView.createPDF(configuration: WKPDFConfiguration()) { result in ... } with result Data written to a user-chosen URL from NSSavePanel (default name = page title + .pdf). Handle the failure case with the existing toast system. Test print preview and a saved PDF on a multi-page article."}]
```

## Not done

- Nothing committed. The research input asked for a commit, but the repo's rules say commit only on the user's request, so the file is left uncommitted in `docs/FEATURES.md`.
- Web sources in the research input were not re-checked here; the WebKit bug status and the availability of several APIs (spellcheck property, PiP and fullscreen behavior) need verification on the target macOS version.
