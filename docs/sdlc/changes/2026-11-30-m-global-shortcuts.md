# Global shortcuts (Phase 4)

## Why

**Request (verbatim):** "continue" → asked what to build next, Tam chose "Phase 4 polish on fakes".

Phase 4 of `docs/01-plan.md` lists usage sparklines, the Activity tab, global shortcuts, launch at login and
doctor. Sparklines, Activity and launch at login were built in F8; global shortcuts were not (`KeyboardShortcuts`
was never added). This change adds them (SPEC §6 *Shortcuts*, contract A7): open the popover, open the Sessions
panel and switch Claude Code to account N from any app, so the account that just hit its limit can be left without
reaching for the menu bar. Doctor is the next change.

**The user's words:** Asked what the shortcuts should be out of the box, since ⌥⌘C (Finder's Copy as Pathname),
⌥⌘S (Save All / Show Sidebar) and ⌥⌘1–9 (Xcode's inspectors) are taken by common apps, Tam chose "⌃⌥⌘ C / S / 1–9":
the same letters with Control added, SPEC §6 updated to match.

## Decisions

| Decision | Ruled out | Why |
|---|---|---|
| Defaults ⌃⌥⌘C, ⌃⌥⌘S, ⌃⌥⌘1–9, each changeable or clearable in Settings › Shortcuts | SPEC's ⌥⌘ keys; no defaults | Tam's choice (above) |
| `KeyboardShortcuts` 3.1.0 (2026-09-12), pinned exactly, linked to the app target only | a hand-rolled Carbon `RegisterEventHotKey`; linking it to `SwitchboardShared` | The constitution names it as an allowed dependency; it brings the recorder control. The shared framework stays free of AppKit UI for the widget (Phase 3) |
| The shortcut list (names, titles, default keys, actions) lives in `SwitchboardShared` as plain data; the app maps it to `KeyboardShortcuts.Name` | defining names only in the app target | The tests link only the shared framework, so the defaults and A7.2's position rule are tested there |
| Shortcuts are stored by the library in the app's user defaults | storing them in the Vault's settings table | They hold no secrets and the recorder writes them itself; Vault storage would need a schema row and a binding for each of eleven keys |
| *Switch Code to account N* takes the N-th row of the Accounts tab (A5.1 order: System default first, hidden accounts left out), resolved after launch | Vault order; numbering only Switchboard accounts | The user sees that order in the popover, so "account 2" is the second row |
| N beyond the list posts a notification (`No account 7`) | doing nothing | A global key gives no other feedback while the popover is closed |
| *Open Switchboard* clicks the `MenuBarExtra`'s status item button | replacing `MenuBarExtra` with `NSStatusItem` + `NSPopover` | SwiftUI has no API to open a `MenuBarExtra`; the button click is the smallest change. It is found by the status bar window's class, so a macOS change makes the key do nothing rather than crash |

**Proposals not asked for:** None.

## Acceptance criteria

- **AC-001** contract A7.2: Given System default, Work and Personal listed, when *Switch Code to account 2* runs,
  Claude Code's active account is the second row of the Accounts tab and the stored state's origin is `shortcut`.
- **AC-002** contract A7.2: Given an account hidden (removed in Orca) between two listed ones, *Switch Code to
  account 2* switches to the second row as shown, not counting the hidden account.
- **AC-003** contract A7.2: A shortcut switch posts the same `Switched to <label>` notification as a popover switch.
- **AC-004** contract A7.3: Given three listed accounts, *Switch Code to account 7* switches nothing, stores no
  switch event, and posts `No account 7` / `Switchboard lists 3 accounts.`
- **AC-005** contract A7.1: The shortcut list is, in order, *Open Switchboard* ⌃⌥⌘C, *Open Sessions panel* ⌃⌥⌘S and
  *Switch Code to account 1…9* ⌃⌥⌘1…9, with unique storage names that hold no dot.
- **AC-006** contract A7.1, A7.4: In the running app, ⌃⌥⌘C opens and closes the popover from another app, ⌃⌥⌘S opens
  the Sessions panel, ⌃⌥⌘2 switches Code to the second row, and a shortcut recorded or cleared in Settings ›
  Shortcuts takes effect without relaunching.

## Acceptance tests

| AC | Test | Run |
|---|---|---|
| AC-001 | mac/SwitchboardTests/App/AppShortcutTests.swift › AppShortcutTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AppShortcutTests'` |
| AC-002 | mac/SwitchboardTests/App/AppShortcutTests.swift › AppShortcutTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AppShortcutTests'` |
| AC-003 | mac/SwitchboardTests/App/AppShortcutTests.swift › AppShortcutTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AppShortcutTests'` |
| AC-004 | mac/SwitchboardTests/App/AppShortcutTests.swift › AppShortcutTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AppShortcutTests'` |
| AC-005 | mac/SwitchboardTests/App/GlobalShortcutListTests.swift › GlobalShortcutListTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/GlobalShortcutListTests'` |
| AC-006 | manual | Needs the running app and real key presses; the app has never been launched and its first run is Tam's (`docs/04-implementation-plan.md` §5.1) |

## Definition of Done

- [x] Finished items are ticked in docs/01-plan.md — Phase 4 global shortcuts line ticked; sparklines/Activity/launch at login marked as built in F8
- [x] Decisions are logged in docs/log.md — Phase 4 start, Tam's ⌃⌥⌘ defaults, the change's decisions
- [x] Behaviour changes land in contract/ first — contract/app.md A7 written before the code; A2.1 and A7.3 amended with each review fix

## Must never break

- The popover's ⌘1–5 tab keys, ⌘Q, and the panel's ⌘M still work (they are local `.keyboardShortcut`s).
- A shortcut switch follows *On switch* and every switch rule exactly as a popover switch does (contract A2, K1).
- A shortcut pressed while a switch runs never starts a second one.

## Failure modes

- A shortcut pressed while the app is still launching → it waits for launch, then uses the list as loaded (AC-001's
  rule applies after launch).
- A shortcut for an account that needs sign-in or whose profile is missing → the provider refuses it and the
  existing failure notification is posted (A3.2); no new code path.

## Out of scope

- The panel's own keys (↑↓, ↩, ⌘M, ⌫): built in F9.
- Run doctor (next change), the widget (Phase 3), the QA matrix and app icon (need the running app).

## Review

- **Recommended and chosen:** code and UI, because `## Public Surface` isn't `- none` (a new dependency and exports) and the diff touches `areas.ui` (`SettingsView.swift`); security didn't fire (low risk, nothing in `areas.sensitive`); chosen by the trigger list (low risk, not asked).
- **Verdicts:** UI → `.sdlc/.work/findings/2026-11-30-m-global-shortcuts/ui-reviewer-r1.md` → PASS (UI-001 medium, UI-002–004 low). Code (built-in `code-review high --max-findings all`, my ratings) → `code-reviewer-r1.md` FAIL — CR-1, 2, 3, 6, 7 (medium/low bugs); `code-reviewer-r2.md` FAIL — CR-8; `code-reviewer-r3.md` PASS. A first code-review run was given the base commit as its target and reviewed merge `625dc78` (Phase 2) instead of this diff; it was discarded for this change and rerun on the working tree; its findings on Phase 2 are logged for Tam in `docs/log.md`.
- **Fixed:** CR-8 (high, round 2): after a failed launch a shortcut did nothing and said nothing; it now posts `Couldn't switch to account N` with the launch failure (`AppShortcutReviewR1Tests.aShortcutAfterAFailedLaunchSaysWhy`). Round 1, test first: a shortcut while a switch runs posts `Already switching` (CR-1); an unread store posts `Couldn't switch to account N` / `Switchboard couldn't read its accounts.` instead of "lists 0 accounts" (CR-2, CR-10); shortcut notices use their own id `shortcut`, so a switch summary is never replaced (CR-3, CR-12); the popover click looks only in `NSStatusBarWindow` (CR-6) and activates the app (UI-002); Settings rows put the recorder on the trailing edge with dividers (UI-001); comments and contract A2.1/A7.3/A7.4 wording (CR-4, 7, 11, 15, 17, 18); a test that could hang now fails (CR-16); the not-launched branch posts a reason by construction (CR-21). These A7.3 cases have no AC of their own (this section's criteria were fixed when Review began); `AppShortcutReviewR1Tests` proves them.
- **Tickets:** CR-5 `Package.resolved` without `originHash` (Xcode 27.2 wouldn't write the pin; written by hand, see Lessons). CR-9 (pre-existing): a notification's *Switch to* button is dropped silently while a switch runs. CR-14/CR-19: check in AC-006 that ⌘1–5 and Esc work right after ⌃⌥⌘C from another app (activation can be declined) and that focus returns to the previous app after closing with ⌃⌥⌘C. CR-20: a delivered `shortcut` notice stays after a later successful switch. UI-003 (wordier `No account N`), UI-004 (show the account's label beside each *Switch Code to account N* row). UI proposal for Tam: name one Settings row pattern (label left, control right, divider) in DESIGN.md §10.
- **Drift and manual checks:** deviations: AC-004's test expects id `shortcut` (CR-3), re-proven failing at Base with AC-001–003; `AppModel.swift` comment and `AppShortcutReviewR1Tests.swift` added for review fixes. AC-006 is manual and not done: the app has never been launched; it waits for Tam's first run (`docs/04-implementation-plan.md` §5.1).
- **Lessons filed:** [knowledge/gotchas/new-test-files-need-xcodegen.md](../../../knowledge/gotchas/new-test-files-need-xcodegen.md); one line added to `docs/sdlc/recurring-defects.md` (a "says why" rule kept on the main path only).
