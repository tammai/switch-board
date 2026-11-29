# 2026-11-29-l-popover-notifications
Status: done
Process: 3
Change: docs/sdlc/changes/2026-11-29-l-popover-notifications.md   (this feature's record for people)
Track: L   (sized up because: several distinct parts: composition root, five tabs, notifications, three §4a tickets; footprint: 36 files)
Risk: high   (reads Keychain secrets (gated), drives switches, sensitive areas Providers/Usage token)
Top model: opus   (fable only if the user chose it)
Commands: test: (none recorded)
Started: 2026-11-29
Base: c01a317
Owner: 
Tool: claude-code
Verified: c01a317 tree 69ac464995707662202bc2a6d4f0fa7b130780ef
Current: Stage 4 – Ship

## Stages
- [x] 1 Define   — the change file, the plan sections below
- [x] 2 Build
- [x] 3 Review   — the change file's ## Review
- [ ] 4 Ship     — PR: (Learn: knowledge, recurring-defects.md)

## How the build runs
inline in this session (Worker rule 2: no helpers)

## Handoff
- Framework types are internal; the app target sees only public API, so AppModel and presentations are public and services stay internal
- OrcaSync takes its first known selection as a silent baseline (Backends/OrcaSync.swift applySelection), which is what lets the launch reconcile skip a push safely
- Endpoint poller needs target.configDir non-nil; System default target uses root.claudeDefaultDir
- FakeOrca logs calls in calls.log; FakeKeychain in Support/Fakes.swift; TempHome root

## Tasks
1. **Contract first: K1.10 triggerOrcaSync, K3.4 launch reconcile without push, U4.1 no-token cache, U4.4 endpoint opt-in, settings key** — AC-002 AC-006 AC-007 AC-008
   - Files: `contract/code-provider.md`, `contract/usage.md`, `contract/schema.sql`
2. **Provider and usage tickets** — AC-002 AC-006 AC-007 AC-008
   - Files: `mac/SwitchboardShared/Providers/CodeProvider.swift`, `mac/SwitchboardShared/Providers/CodeProviderOrca.swift`, `mac/SwitchboardShared/Usage/UsageToken.swift`, `mac/SwitchboardShared/Core/AppSettings.swift`
3. **Composition root and view model** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-008 AC-010 AC-011
   - Files: `mac/SwitchboardShared/App/AppDependencies.swift`, `mac/SwitchboardShared/App/AppModel.swift`, `mac/SwitchboardShared/App/AppModelLoops.swift`, `mac/SwitchboardShared/App/AppModelSwitch.swift`, `mac/SwitchboardShared/App/TerminalSignInSteps.swift`
4. **Presentations and notification text** — AC-003 AC-005 AC-009
   - Files: `mac/SwitchboardShared/App/Presentation.swift`, `mac/SwitchboardShared/App/AppNotifications.swift`
5. **Views, GlassStyle, menu bar icon, notifier, login item** — AC-012
   - Files: `mac/Switchboard/SwitchboardApp.swift`, `mac/Switchboard/UI/PopoverView.swift`, `mac/Switchboard/UI/AccountsView.swift`, `mac/Switchboard/UI/RunningSessionsListView.swift`, `mac/Switchboard/UI/UsageView.swift`, `mac/Switchboard/UI/ActivityView.swift`, `mac/Switchboard/UI/SettingsView.swift`, `mac/Switchboard/UI/UsageBarView.swift`, `mac/Switchboard/UI/GlassStyle.swift`, `mac/Switchboard/UI/MenuBarIcon.swift`, `mac/Switchboard/Platform/UserNotifier.swift`, `mac/Switchboard/Platform/LoginItem.swift`
6. **Tests** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-009 AC-010 AC-011
   - Files: `mac/SwitchboardTests/App/LaunchSafetyTests.swift`, `mac/SwitchboardTests/App/AppOrcaTests.swift`, `mac/SwitchboardTests/App/AppSwitchTests.swift`, `mac/SwitchboardTests/App/AppUsageTests.swift`, `mac/SwitchboardTests/App/PresentationTests.swift`, `mac/SwitchboardTests/App/AppSettingsTests.swift`, `mac/SwitchboardTests/App/AppSecretTests.swift`, `mac/SwitchboardTests/App/AppHarness.swift`

## Public Surface
- export `AppModel` — AC-001
- export `AppDependencies` — AC-001
- export `AppNotifier` — AC-003
- export `LoginItemControlling` — AC-010
- export `CodeProvider.triggerOrcaSync` — AC-007
- export `CodeProvider.reconcileWithOrca(sync:pushPending:)` — AC-002
- config `usage_endpoint` — AC-008

## UI mapping
- Menu bar item: `MenuBarExtra(.window)` label = template `NSImage` (initials + 5-hour ring, red only ≥ 85 %, red badge with count) — DESIGN §5 Menu bar item.
- Popover: 360 pt, padding 14, section spacing 12, no opaque background; tabs `Picker(.segmented)` Accounts / Sessions / Usage / Activity / Settings with ⌘1–5 — DESIGN §5 Popover, §10, §12.
- Accounts: rows on `.background.secondary` cards via `GlassStyle.card` (material fallback), colour dot (`AccountTint` → system colour), name `.callout.weight(.semibold)`, meta `.caption` `.secondary`, owner symbol (`person.crop.circle`, `person.crop.circle.badge.checkmark`, `square.stack.3d.up`), bars (`UsageBarView`: threshold colours, track `quaternaryLabelColor`, outline in Increase Contrast, percentage text always), *Switch Code* `.borderedProminent` with `arrow.triangle.2.circlepath`; footer *Add account…* `.bordered`, refresh `arrow.clockwise` with VoiceOver label, data age `.caption` `.secondary`. States: loading (ProgressView), error (launch failed text), empty (only System default).
- Sessions: plain `List` rows (state symbol per DESIGN §8 + text, account, folder, where); empty state "No Claude Code sessions running".
- Usage: per account `Chart` sparkline of 7-day figures (`gauge.with.dots.needle.67percent` header), upcoming resets list; empty "No usage data yet".
- Activity: last 20 switches, text + result symbol; empty "No switches yet".
- Settings: `Form` with `.caption.weight(.semibold)` `.secondary` headers; `Toggle`s, `Picker` for On switch, `Stepper` Max wait, Quit `.bordered`.
- Glass: only `GlassStyle` touches `#available(macOS 26, *)`; no custom glass in the popover (DESIGN §1.3, §1.4).

## Test lock
- `mac/SwitchboardTests/App/AppOrcaTests.swift` sha256:84b7c68ff817bc1b9d777468205e3d28025bff4ab64b2ca9fda0d65cee99e88f
- `mac/SwitchboardTests/App/AppSecretTests.swift` sha256:e4d78cbdc8e8df051cc376936ca4a1290e326b0047fd86edfc6c560a12dd487b
- `mac/SwitchboardTests/App/AppSettingsTests.swift` sha256:b9808498d354d7d4efb812e714ec05ff47790fa8078444e7449606e2ba29c51c
- `mac/SwitchboardTests/App/AppSwitchTests.swift` sha256:5e452feb7b0dcef7a5cf6029203b36de4fb396e170088a528cb13c275dbc74be
- `mac/SwitchboardTests/App/AppUsageTests.swift` sha256:92d4cf1f56a38dcb5f358bc65083b56ec6b6e7001911d7453df54d1ebb08f7d9
- `mac/SwitchboardTests/App/LaunchSafetyTests.swift` sha256:60a4df528b63ba4b1db540caeef6e3777335eda4ab5b1e65fab711dd690be415
- `mac/SwitchboardTests/App/PresentationTests.swift` sha256:b11a5016626f9d53255cc556bbd7941148b6c60e72bb04d070b7c8a463a28a03

## Gate log
- 2026-11-29 Stage 1: pass — plan self-approved (L): (1) every F8 row/note item and the three §4a items map to AC-001..012; (2) no open questions; (3) each decision settled by the brief, plan §4a or DESIGN.md; (4) no proposal beyond the request, nothing irreversible
- 2026-11-29 Stage 2: pass
- 2026-11-29 review: ran code, security, UI (L; Risk high + areas.sensitive Providers/Usage token; areas.ui mac/Switchboard/UI/**), self-chosen: L
- 2026-11-29 Stage 3: fail — round 1: code FAIL H1 H2 H3 M1-M6; UI FAIL UI-1 UI-2; security PASS (S-1 medium fixed as a bug)
- 2026-11-29 Stage 2: pass
- 2026-11-30 Stage 3: fail — round 2: code FAIL H-1 (VS Code apply in needsAttention); UI PASS
- 2026-11-30 Stage 2: pass
- 2026-11-30 Stage 3: pass — round 3: code PASS; fixing low bug L-1 test-first, closed by verify
- 2026-11-30 Stage 2: pass
- 2026-11-30 Stage 3: pass

## Deviations
- 2026-11-29 test-change mac/SwitchboardTests/App/AppSecretTests.swift, mac/SwitchboardTests/App/AppUsageTests.swift What: long lines split (response and credentials JSON into locals); no assertion changed. Why: make lint (line_length) after the red step.
- 2026-11-29 mac/SwitchboardShared/App/RedStubs.swift What: red-step stubs added then deleted. Why: tests must compile and fail before the code. Effect: none left in the tree.
- 2026-11-29 contract/app.md, mac/SwitchboardTests/App/SignInStepsTests.swift What: new contract file for the app (A1-A6) and a test for the terminal sign-in step. Why: behaviour changes go into contract/ first; the quoting rule needs its test. Effect: two files beyond the task list.
- 2026-11-29 test-change mac/SwitchboardTests/App/AppSecretTests.swift What: long lines split into locals; no assertion changed. Why: make lint (line_length) after the red step.
- 2026-11-29 test-change mac/SwitchboardTests/App/AppUsageTests.swift What: long lines split into locals; no assertion changed. Why: make lint (line_length) after the red step.
- 2026-11-29 test-change mac/SwitchboardTests/App/AppSecretTests.swift What: the strings checked now include sessions, usage summaries, data age, add-account status and integration messages. Why: security review S-2, AC-011 says every published AppModel string.
- 2026-11-29 mac/SwitchboardTests/App/AppHarness.swift What: setOrca(running: false) now answers a status saying the app isn't running; failOrcaStatus() fails the call. Why: review S-1/M4 tell the two apart. Effect: AppOrcaTests' Orca-start test now uses a real not-running answer.
- 2026-11-29 mac/SwitchboardTests/App/AppReviewR1Tests.swift What: failing tests for review round 1 (H1, H2, H3, M1-M5, S-1, UI-6). Why: fix-round tests come first. Effect: one new test file.
- 2026-11-30 mac/SwitchboardTests/App/AppReviewR2Tests.swift What: failing tests for review round 2 (H-1 both cases, L1, L6, M-1 ordered session reads). Why: fix-round tests come first. Effect: one new test file.
- 2026-11-30 Public Surface What: also public, for the app target (which sees only public API): LaunchState, PopoverTab, AccountRow, UsageBar, UsageLevel, AccountTint, MenuBarIconState, ActivityRow, SessionRow, UsageSummary, IntegrationToggle, NotificationAction, AppNotification, AppSettings.usageEndpoint and AppModel's public methods. Why: code review r1 M10. Effect: none in behaviour.
- 2026-11-30 test-change mac/SwitchboardTests/App/LaunchSafetyTests.swift What: long lines wrapped and the harness gained the dashboard's dependencies; no assertion removed. Why: F9 commit 210ad7b hooked the Sessions dashboard into AppModel (recorded in F9's own state, line 72). Effect: launch safety still asserted; recorded at merge by the coordinator.

## Open questions
-
