# Popover and notifications (F8)

## Why

`docs/04-implementation-plan.md` §3, row F8 and its "Feature notes" paragraph, plus §4a's items left for F8. F1–F7 and
F10 built every service on fakes; nothing yet puts them in front of the user. F8 is the menu bar app itself: the
`GlassStyle` helper, the template menu bar icon (5-hour ring, "needs you" badge), the 360 pt popover with the tabs
Accounts, Sessions (a simple list until F9), Usage, Activity and Settings (SPEC §6, DESIGN.md), notifications
(SPEC §4e, §5), and the composition root that wires the services by the rules F6, F7 and F10 set (§4a).

The coordinator's brief makes launch safety an acceptance criterion: on launch the app installs no integration,
edits no file outside its own Application Support folder and `~/.switchboard`, never calls `orca account select`,
and reads no Keychain secret until the user turns on a feature that needs it; integrations show as opt-in toggles
that are off.

## Decisions

| Decision | Chosen | Ruled out | Why |
|---|---|---|---|
| Where the composition root and view models live | `SwitchboardShared/App/`: `AppModel` (`@MainActor @Observable`, no SwiftUI import) builds the services from an injected `AppDependencies`; value-type presentations (`AccountRow`, `UsageBar`, `MenuBarIconState`, `ActivityRow`, notification text) are pure and tested. Views in `mac/Switchboard/UI/` only bind to them | Logic in the app target; one view model class per tab | Plan §2: unhosted tests can't launch the menu bar app. One observable model keeps one owner of the services; tabs read slices of it. |
| Launch and `orca account select` | `CodeProvider.reconcileWithOrca(sync:pushPending:)`; the launch reconcile passes `pushPending: false`, so a Switchboard change Orca never got is left pending (Orca's selection is not followed either, K3.2's "not pushable" path). When Orca is later seen starting while the app runs, the reconcile pushes as K3 says | Pushing at launch (K3 as written); never pushing | The brief forbids `orca account select` on launch; latest-change-wins still applies at the next Orca start, which is a moment the user is at the machine. Contract K3.4. |
| Endpoint polling reads Claude's Keychain token | New setting `usage_endpoint` (`AppSettings.usageEndpoint`, default off), shown in Settings › Usage as "Poll the usage endpoint (reads Claude Code's sign-in from the Keychain)". Off: the endpoint provider is not in the source chain, so no Keychain secret is read | Reading on launch as F10 wired it | Brief: no Keychain secret before the user turns on a feature that needs it. Orca and the statusLine feed read no secret. Contract U4.4. |
| When the switch observers start | `CodeProvider.outcomes()` is subscribed after the launch steps (`repairPointer`, the first reconcile), so a launch repair never applies VS Code's setting or *On switch* | Subscribing first | VS Code's settings file is outside the folders launch may touch. |
| VS Code environment on switch | `VSCodeEnvIntegration.apply` runs only when its status is `installed`; `notInstalled` → nothing | Calling `apply` and ignoring `notInstalled` | Opt-in rule (constitution VI); `apply` already refuses, but asking first keeps the log quiet. |
| Orca loop | Every `orcaPollSec`: `BackendResolver.resolve`; running and not yet reconciled → `reconcileWithOrca` (retried while `.readFailed`), else `CodeProvider.syncOrca`; not running → reconciled flag cleared. Refresh uses `CodeProvider.triggerOrcaSync` | `CodeProvider.pollOrca` | `pollOrca` can't notice Orca starting, which K3.1 needs; F6's rule (only through `CodeProvider`) is kept. |
| `triggerOrcaSync` (CR-6) | `CodeProvider.triggerOrcaSync(sync:)`: debounced `OrcaSync.defaultDebounceSeconds` (2 s) on the injected clock, then one `syncOrca` in the queue; a trigger inside the window joins the pending one | A trigger on `OrcaSync` | `OrcaSync.trigger` refuses after the claim (K1.6). Contract K1.10. |
| "No token" cache (CR-8) | `KeychainUsageTokenProvider` remembers, per account and config dir, a read that gave no token until `noTokenTTL` (the target's poll interval) has passed; a token found is never cached | Caching tokens | No secret held in memory longer than a read (constitution II). Contract U4.1 note. |
| Usage refresh scheduling | `AppModel.refreshUsage()` coalesces: at most one run in flight and one queued; triggers while one is queued join it. Timer every 60 s, popover Refresh, after each switch | One refresh per trigger | §4a: F8 must coalesce refreshes. |
| `UsageTarget.configDirPath` | Filled from `CodeProfile.configDir`; System default's target is `~/.claude` with no stored path | — | §4a item; the statusLine reader looks the stored text up first (U2.3). |
| Notifications | `AppNotifier` protocol (post / remove by id); text built in `AppNotifications` and tested; the real `UNUserNotificationCenter` notifier lives in the app target, asks permission at its first post (not at launch), and maps actions (*Switch*, *Restart*, *Keep*) back to `AppModel.handleNotificationAction` | Posting from the shared framework | `UNUserNotificationCenter` needs an app bundle; tests run unhosted. |
| Add account | *Add account…* runs F6's `AddAccountFlow` with `TerminalSignInSteps`: `TerminalController.openWindow(running: "env CLAUDE_CONFIG_DIR='<home>' claude")`, quoted by the same rule as `ResumeCommand` (no backslash, single quotes) and refused otherwise; identity from `ProfileIdentityReader` | A new terminal path | Reuses F7's AppleScript controller (values as `argv`, never spliced). **[verify S9/S11]** for the real terminal. |
| Launch at login | `LoginItemControlling` protocol; the app target's implementation is `SMAppService.mainApp`. Only the Settings toggle calls it | Calling at launch | Opt-in. |
| Sessions tab | `RunningSessionsListView.swift`: a plain list of the registry's rows (account, folder, state symbol + text, where), its own file so F9 replaces it | A `Table` now | F9 owns the dashboard; a file named `Sessions*` is F9's. |
| Usage tab sparkline | Swift Charts `LineMark` of the stored 7-day figures per account | A hand-drawn path | Apple framework, allowed by the constitution. |
| Identity colours | `Account.color` hex mapped to one of DESIGN §4's eight system colours (`AccountTint`); unknown or System default → gray | Using the hex directly | DESIGN §4: only system colours. |

## Acceptance criteria

- **AC-001** — Brief "Launch safety", F8 note: Given a temp home holding a `~/.zshrc`, `~/.claude/settings.json`, `~/.claude.json`, VS Code's `settings.json`, a fake Keychain with Claude's default credentials item, a running fake `orca` that lists accounts, and a stored native switch Orca never got, when `AppModel` launches and its loops run once, then no file outside `Library/Application Support/Switchboard` and `~/.switchboard` is created, changed or removed, no integration is installed and every integration toggle reads off, `orca account select` is never called, the Keychain is never asked for a secret, and no HTTP request is sent.
- **AC-002** — §4a F6 rules: On launch the pointer is repaired to the stored active account; with Orca running the reconcile runs before any Orca sync and is retried on the next tick while it returns `readFailed`; Orca is read only through `CodeProvider` (a direct `OrcaSync.sync` afterwards throws `ownedByCodeProvider`); when Orca is first seen running after launch, a pending Switchboard change is pushed to it (one `account select`).
- **AC-003** — SPEC §4e, playbook "Running sessions": After a successful switch from the popover the restarter is asked with the *On switch* mode, *Max wait* and the new config dir; the summary notification reads "Switched to <label>" plus " · N restarted", " · N still running (busy)", " · N still on <old label>" as they apply and replaces the previous switch notification; *Ask each time* posts one notification listing the running sessions with *Restart* and *Keep*, whose answer reaches `SessionRestarter.answer` for that switch; a report that needs VS Code reloaded adds "Reload VS Code to use <label>"; a failed switch posts "Couldn't switch to <label>" and runs no *On switch*; an Orca-origin switch notifies only when *Notify when Orca switches* is on.
- **AC-004** — §4a F6 rule: With the VS Code integration installed, a successful switch applies the new config dir to VS Code's setting (System default clears it); not installed → VS Code's file is not touched.
- **AC-005** — §4a F3/F10 items, SPEC §5: Usage targets carry `configDirPath` from `CodeProfile.configDir` (System default: `~/.claude`, no stored path); triggers that arrive while a refresh runs collapse into at most one more run; a threshold event posts "<label> is at 80 % of its 5-hour limit" with a *Switch to <suggested>* action when there is a suggestion, and that action switches Code to it.
- **AC-006** — CR-8: `KeychainUsageTokenProvider` with a TTL asks the Keychain once for an account with no token while the TTL runs, again after it, and never caches a token that was found.
- **AC-007** — CR-6: `CodeProvider.triggerOrcaSync` after the sync is claimed reads Orca once for several triggers within 2 s, applies Orca's changes in the provider's queue, and reads nothing when Orca doesn't run.
- **AC-008** — Brief "no Keychain secret until the user turns on a feature": With *Poll the usage endpoint* off, a refresh sends no request and reads no Keychain secret; turned on in Settings (stored in the Vault), the next refresh reads the token and polls once.
- **AC-009** — SPEC §6, DESIGN §4, §6, §12: Account rows list System default first with owner text (System / Switchboard / Orca), plan, a 5-hour and a weekly bar whose level is green < 60, orange 60–84, red ≥ 85 with text "72 % · resets 11:00", "unknown" when there is no figure, "as of HH:mm" when stale, status text for a missing profile ("Profile missing — sign in again or remove") and for `needs_sign_in`, an active marker, and an accessibility label "Work, Orca account, Max 5x, 72 percent of 5-hour limit, resets 11:00, active"; the menu bar icon state holds the active account's initials, the 5-hour fraction (nil without a figure), red only at ≥ 85 %, and the number of sessions that need you.
- **AC-010** — SPEC §6 Settings and Activity: Integration toggles read each integration's `status()`; turning one on installs it and off uninstalls it (on the temp home), a refusal shows its message and leaves the toggle as the file says; *Use Orca*, *On switch*, *Max wait*, *Share history*, *Notify when Orca switches*, *Poll the usage endpoint* and *Launch at login* persist (the last through `LoginItemControlling`); Activity lists the last 20 switches newest first with "Work → Personal · via Orca · failed: <error>".
- **AC-011** — Constitution II: After a session with a seeded credentials item, the endpoint on and a switch, no byte of the secret appears in any notification text, any published `AppModel` string, the database file or the log lines.
- **AC-012** — docs/DESIGN.md (whole): The app target builds with the popover (five tabs, `Picker(.segmented)`, ⌘1–5), `GlassStyle` as the only place glass or `#available(macOS 26, *)` appears, semantic colours, text styles and only the SF Symbols of DESIGN's symbol table. **manual**: the look in every appearance can only be checked by eye on a running app, which this run may not launch; the build and the UI review check the code.

## Acceptance tests

| AC | Test | Run |
|---|---|---|
| AC-001 | mac/SwitchboardTests/App/LaunchSafetyTests.swift › LaunchSafetyTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/LaunchSafetyTests'` |
| AC-002 | mac/SwitchboardTests/App/AppOrcaTests.swift › AppOrcaTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AppOrcaTests'` |
| AC-003 | mac/SwitchboardTests/App/AppSwitchTests.swift › AppSwitchTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AppSwitchTests'` |
| AC-004 | mac/SwitchboardTests/App/AppSwitchTests.swift › AppVSCodeTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AppVSCodeTests'` |
| AC-005 | mac/SwitchboardTests/App/AppUsageTests.swift › AppUsageTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AppUsageTests'` |
| AC-006 | mac/SwitchboardTests/App/AppUsageTests.swift › NoTokenCacheTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/NoTokenCacheTests'` |
| AC-007 | mac/SwitchboardTests/App/AppOrcaTests.swift › TriggerOrcaSyncTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/TriggerOrcaSyncTests'` |
| AC-008 | mac/SwitchboardTests/App/AppUsageTests.swift › EndpointOptInTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/EndpointOptInTests'` |
| AC-009 | mac/SwitchboardTests/App/PresentationTests.swift › PresentationTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/PresentationTests'` |
| AC-010 | mac/SwitchboardTests/App/AppSettingsTests.swift › AppSettingsTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AppSettingsTests'` |
| AC-011 | mac/SwitchboardTests/App/AppSecretTests.swift › AppSecretTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AppSecretTests'` |
| AC-012 | manual | `make build` and the UI review; appearances need a running app, which this run may not launch |

## Definition of Done

- [x] Finished items are ticked in docs/01-plan.md — n/a: the coordinator records it at merge (Worker rule 4)
- [x] Decisions are logged in docs/log.md — n/a: the coordinator records it at merge (Worker rule 4); every decision is in ## Decisions above and in ## Review
- [x] Behaviour changes land in contract/ first — `contract/app.md` (new, A1–A6), `code-provider.md` (K1.10, K3.4), `usage.md` (U4.1 note, U4.4), `schema.sql` (settings key `usage_endpoint`), written before the code and updated with every review fix

## Must never break

- Launch installs nothing, edits nothing outside Switchboard's Application Support folder and `~/.switchboard`, calls no `orca account select` and reads no Keychain secret (AC-001).
- The pointer and the active Code state keep one owner: `CodeProvider`'s queue; Orca is read only through it.
- No token reaches a notification, a published string, SQLite, the log or test output.
- *On switch* never restarts Orca, Agent Teams or remote sessions and never SIGKILLs (F7's rules, unchanged).
- Every existing test keeps passing; F9's `mac/Switchboard/Sessions*` paths are not created.

## Failure modes

- Concurrent use: overlapping refreshes and switch observers (AC-005, `CodeProvider` queue); an *Ask* answer for an outdated switch does nothing (F7's restarter, wired by AC-003).
- Orca flapping or failing reads: reconcile retried on `readFailed` (AC-002); an Orca push only after launch (AC-001, AC-002).
- Keychain locked or empty: no token → no request, cached for the interval (AC-006); never read while the endpoint is off (AC-008).
- An integration refusing (edited by hand, user-owned file): the message is shown, nothing else changes (AC-010).
- Persisted data: one new settings key with a default; no schema migration (settings are key/value rows).
- I/O errors at launch (Vault can't open): `AppModel` reports the error in the popover instead of crashing (covered by AC-001's harness for the happy path; the error path is a must-fix if review finds it untested).

## Out of scope

- Claude Desktop switching (*Switch Desktop*, *Switch both*, Activity *Restore*): Desktop provider not built (S4 held).
- Global shortcuts (⌥⌘C, ⌥⌘S, ⌥⌘1–9): needs the KeyboardShortcuts package, not in `project.yml` yet; ⌘1–5 inside the popover are in.
- *Open Terminal as*, *Open VS Code as*, *Run doctor*, widget privacy, the Appearance override, the "Colour the menu bar icon" setting (behaves as its default, on), the app icon (Icon Composer), snapshot tests (no snapshot library), the widget (Phase 3).
- The Sessions dashboard, pop-out panel and the two custom glass elements (F9).

## Review

**What fired and why** (self-chosen, L): Security (Risk high: the usage endpoint reads Claude Code's Keychain token; the diff touches `areas.sensitive`: `Providers/`, `Usage/UsageToken.swift`); Code (L, public surface, large diff); UI (`areas.ui`: `mac/Switchboard/UI/**`). Each ran as a fresh `opus` agent. No screenshots: the app may not be launched in this run.

**Verdicts**
- Round 1: code FAIL (H1, H2, H3, M1–M6), security PASS (S-1 medium, S-2 and S-3 low), UI FAIL (UI-1, UI-2). Reports: `.sdlc/.work/findings/2026-11-29-l-popover-notifications/*-r1.md`.
- Round 2: code FAIL (H-1, added by the M5 fix), UI PASS.
- Round 3: code PASS. Its one low bug (L-1) was fixed test first and closed by `verify.py`.

**High findings and what fixed them** (each with a failing test first; `AppReviewR1Tests`, `AppReviewR2Tests`)
- H1: the outcome observer waited for *On switch* restarts, holding up later switches and their join of a restart (SR3.6). Now the fast steps run in outcome order and *On switch* runs in a task per outcome; only the newest switch's notification posts. Follow-up M-1 (concurrent `SessionRestarter.handle` calls reading sessions out of order): the restarter's sessions read goes through `OrderedSessionReads`, which answers reads in call order.
- H2: an *Ask* was posted for Orca switches with their notifications off. Now it is answered *Keep*.
- H3: test gaps (restart mode, System default clearing VS Code, the VS Code reload line). Tests added; they passed already.
- H-1 (round 2): the M5 fix had VS Code `apply` run while the integration `needsAttention`, undoing a hand edit. Now it runs only when `installed`; otherwise the reason is shown.
- UI-1: *Quit* was unreachable while launching or after a failed launch. UI-2/M6: the coloured menu bar icon drew black parts that vanish on a dark bar.

**Mediums and lows fixed as bugs:** M1 (an empty *Ask* posts the summary), M2 (settings saves chained so changes made together are kept), M3 (notification delegate set at launch; actions wait for launch), M4 and S-1 (only Orca saying it isn't running, or not being installed, allows a later push; *Use Orca* off or a failed check doesn't), M5 (VS Code and read failures are shown, and cleared when the step works again), M8 (categories set before posting), S-2 (AC-011 checks every published string), S-3 (*Switch to* and *Restart* need an unlocked Mac), L1–L3 r1, L1/L4/L6 r2, L-1 r3, UI-3 to UI-6, UI-8, UI-9, UI-12, UI-13, UI-15, UI-17. M7 was unconfirmed: its probe test passed before any change, so it was dropped.

**Tickets** (not bugs in this change, or for Tam)
- M9 / question for Tam: when Switchboard and Orca start together at login and Orca says "not running" at the first check, a pending change is pushed to Orca about 30 s later. A4.1 and K3.4 allow it. Does a push in the first minutes after launch count as "on launch"?
- r2 L2: an end-to-end SR3.6 test (a second switch landing while a restart waits, asserting one restart onto the newest account). r3 L-2 rests on it.
- r2 L3: an empty *Ask* reports fewer counts than *Keep* (no-hooks sessions).
- r2 L7: the test harness removes the temp home while SQLite still has the store open (log warnings only).
- r1 L4: `reload()` reads integration files on the main actor. r1 L5: `GlassStyle.Surface` has no caller until F9 (kept: the F8 row asks for the helper with its macOS 26 glass and material fallback).
- UI-7, UI-10, UI-11, UI-14, UI-16, UI-18 to UI-24. Proposed design-system changes for Tam (DESIGN §8 warning symbol and symbols for "ended unexpectedly" and "unknown"; §10 sizes for the usage bar, popover content height and identity dot; §5 whether the "needs you" badge alone may make the icon non-template).
- `docs/schema.md` §Settings doesn't list `usage_endpoint`; that file isn't this feature's (Worker rule 4).
- The Decisions table says `AppNotifier` is "post / remove by id"; it has only `post` (removal wasn't needed).

**Drift and deviations:** see the state file's `## Deviations`: two test files reformatted for lint and AppSecretTests widened (each re-run red at Base); red-step stubs added and deleted; `contract/app.md` and the review test files added; the `AppHarness` Orca status split; the public types the app target needs.

**Manual checks:** AC-012 was checked by reading and by the UI reviews: glass and `#available(macOS 26, *)` appear only in `GlassStyle.swift`, colours are semantic or system, text uses text styles, every symbol is in DESIGN §8's table. Not checked (needs a running app, which this run may not launch): the look in Light, Dark, Clear and Tinted, Reduce Transparency, Increase Contrast and Reduce Motion; ⌘1–5 inside the popover (UI-10); the menu bar icon's `labelColor` on Tahoe's bar (UI-24, r2 L5); notification buttons and permission prompts; SMAppService.

**Lessons filed:** three lines in `docs/sdlc/recurring-defects.md` (an observer awaiting a long step in its stream loop; a user-file write gated on "not uninstalled"; a "seen stopped" flag set by any non-running result).
