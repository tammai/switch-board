# 2026-11-30-l-sessions-dashboard
Status: done
Process: 3
Change: docs/sdlc/changes/2026-11-30-l-sessions-dashboard.md   (this feature's record for people)
Track: L   (sized up because: several distinct parts: view model, popover tab, NSPanel, app wiring; footprint: 20 files)
Risk: high   (untrusted hook-file paths reach Finder and the pasteboard; dashboard drives stop/move signals)
Top model: opus   (fable only if the user chose it)
Commands: test: (none recorded)
Started: 2026-11-30
Base: a7c03cf
Owner: 
Tool: claude-code
Verified: a7c03cf tree bd7a8efa91b7989b6915af654dc7600248694b05
Current: Stage 4 – Ship

## Stages
- [x] 1 Define   — the change file, the plan sections below
- [x] 2 Build
- [x] 3 Review   — the change file's ## Review
- [ ] 4 Ship     — PR: (Learn: knowledge, recurring-defects.md)

## How the build runs
inline in this session (Worker rule 2: no helpers)

## Handoff
- F7 API: SessionActions.stop/focus, SessionRestarter.move(sessionId: row.id, to:maxWait:), RestartPlanner.untouchable/isOn (Sessions/RestartPlanner.swift)
- FakeClock.sleep advances instantly, so GracefulExit and Max wait finish at once in tests
- AppModel.apply(sessions:) in App/AppModelLoops.swift is where registry rows arrive (A4.3)
- NSWorkspace.open on an .app folder launches it: Finder actions use selectFile/activateFileViewerSelecting only

## Tasks
1. **Contract first: dashboard rules D1-D6** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-009
   - Files: `contract/dashboard.md`
2. **Dashboard view model and row presentation, workspace protocol** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008
   - Files: `mac/SwitchboardShared/App/SessionsDashboard.swift`, `mac/SwitchboardShared/App/SessionsDashboardItem.swift`, `mac/SwitchboardShared/App/SessionsWorkspace.swift`
3. **Hook into AppModel: dashboard owned by the model, accounts and rows fed, badge, placeholder removed** — AC-009 AC-010
   - Files: `mac/SwitchboardShared/App/AppModel.swift`, `mac/SwitchboardShared/App/AppModelLoops.swift`, `mac/SwitchboardShared/App/AppDependencies.swift`, `mac/SwitchboardShared/App/Presentation.swift`
4. **Views: popover Sessions tab, NSPanel, table, bulk bar, chip** — AC-011
   - Files: `mac/Switchboard/UI/SessionsTabView.swift`, `mac/Switchboard/UI/RunningSessionsListView.swift`, `mac/Switchboard/UI/PopoverView.swift`, `mac/Switchboard/Sessions/SessionsPanel.swift`, `mac/Switchboard/Sessions/SessionsPanelView.swift`, `mac/Switchboard/Sessions/SessionsComponents.swift`
5. **Tests** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-009 AC-010
   - Files: `mac/SwitchboardTests/App/SessionsTestSupport.swift`, `mac/SwitchboardTests/App/SessionsDashboardTests.swift`, `mac/SwitchboardTests/App/SessionsDashboardActionTests.swift`, `mac/SwitchboardTests/App/SessionsDashboardAppTests.swift`, `mac/SwitchboardTests/App/AppHarness.swift`, `mac/SwitchboardTests/App/LaunchSafetyTests.swift`, `mac/SwitchboardTests/App/AppSecretTests.swift`

## Public Surface
- export `SessionsDashboard` — AC-001
- export `SessionsWorkspace` — AC-007
- export `AppModel.sessionsDashboard` — AC-009
- export `AppDependencies.workspace` — AC-007

## UI mapping
- Popover Sessions tab (`UI/SessionsTabView.swift`): header row = search `TextField` (`.roundedBorder`), group-by `Picker(.menu)` (Account / Project / State), "needs you" chip (custom glass #2: `glassSurface(in: .capsule, tint: .red)` via `GlassStyle`, `exclamationmark.bubble.fill` + "Needs you · N", toggles the filter), pop-out button (`rectangle.portrait.on.rectangle.portrait`, `.bordered`, VoiceOver "Pop out sessions dashboard"). Content: plain `List` with `Section` per group (header `.caption.weight(.semibold)` `.secondary`), rows: state symbol (DESIGN §8, colours §4: accent / `.secondary` / `systemRed` / `systemOrange`), project `.callout.weight(.semibold)`, meta `.caption` `.secondary` (account dot in identity colour + label · where), row `Menu` "⋯" (`ellipsis.circle`) with Focus (`scope`), Move to account (`arrow.right.circle`, submenu of targets), Switch in Orca (`square.stack.3d.up`), Stop (`stop.circle`, `role: .destructive`), Copy resume command, Open folder, Reveal transcript. States: empty "No Claude Code sessions running", no match "No sessions match", limited rows show the hint as `.caption` `.secondary`. Notice line `.caption` `.secondary` with a close button; stop confirmation = system `confirmationDialog` with destructive *Stop*.
- Sessions panel (`Sessions/SessionsPanel.swift`, `SessionsPanelView.swift`): `NSPanel` utility, 960 × 600, min 720 × 420, frame autosave, `.floating` when *Stay on top*; toolbar (system glass): group-by `Picker(.segmented)`, "needs you" chip, *Stay on top* `Toggle(.button)` (`pin`), *Move everything on…* `Menu`; `.searchable`. Content on `windowBackgroundColor`: `Table` (multi-select) with columns State (symbol + text), Project, Account (dot + label), Where, Title, Model, Context, Cost (empty, `.help` hint), Started, Last activity (`.monospacedDigit()`); groups as `Section`s; row `contextMenu` with the same actions. Bulk-action bar (custom glass #1): `glassSurface(in: .capsule)` floating bottom centre when ≥ 1 row selected, inside one `GlassEffectContainer` equivalent via `GlassStyle`, buttons Move to… (`Menu`), Stop (`role: .destructive`), count text; crossfade under Reduce Motion. Keys: ↩ primaryAction focus, ⌘M move dialog, ⌫ stop request, Esc closes.
- Menu bar badge: unchanged view (`MenuBarIcon`), count from `SessionsDashboard.needsYouCount`.

## Test lock
- `mac/SwitchboardTests/App/AppSecretTests.swift` sha256:edb113a11eee6bae5503ba16896a32d5c4fe8e9445851de6e4e6320357c5bae3
- `mac/SwitchboardTests/App/SessionsDashboardActionTests.swift` sha256:ddd803035736a45a6defa5329d4b2e07b4244dbd48c6c8a7730b67192f8c52aa
- `mac/SwitchboardTests/App/SessionsDashboardAppTests.swift` sha256:01e29bbc17231f7d8588c490ca328d9c9453e651e50e6e6fafa088bddcadffb8
- `mac/SwitchboardTests/App/SessionsDashboardTests.swift` sha256:c35f8a1eeb9de4d4586223b675f7d0f86be53542806ce54bef1620636c3ade6a

## Gate log
- 2026-11-30 Stage 1: pass — plan self-approved (L): (1) F9 row items (tab, panel, grouping, filters, search, row and bulk actions, chip, badge, keys) map to AC-001..011, scope notes listed out of scope; (2) no open questions; (3) decisions settled by the brief, SPEC 4f, DESIGN, F7/F8 notes; (4) no proposal beyond the request, nothing irreversible
- 2026-11-30 Stage 2: pass
- 2026-11-30 review: ran code, security, UI (L; Risk high: untrusted hook-file paths reach Finder; areas.ui mac/Switchboard/UI/** and *View*.swift), self-chosen: L
- 2026-11-30 Stage 3: fail — round 1: code FAIL CR-01 CR-02 CR-03 CR-04 CR-06; UI FAIL UI-01 UI-02; security PASS, S1-S4 fixed as bugs
- 2026-11-30 Stage 2: pass
- 2026-11-30 Stage 3: pass — round 2: code PASS, UI PASS; fixing low bugs test-first, closed by verify
- 2026-11-30 Stage 2: pass
- 2026-11-30 Stage 3: pass

## Deviations
- 2026-11-30 test-change mac/SwitchboardTests/App/SessionsDashboardTests.swift mac/SwitchboardTests/App/SessionsDashboardActionTests.swift mac/SwitchboardTests/App/SessionsDashboardAppTests.swift mac/SwitchboardTests/App/AppSecretTests.swift What: compile fixes (trailing closures, LockedBox.mutate) and AppSecretTests now lists a session and asks to stop it before checking the dashboard's strings. Why: the first red step recorded a build failure, not failing tests; AC-010 must see real dashboard text. Effect: red re-recorded against the compiling stubs.
- 2026-11-30 test-change mac/SwitchboardTests/App/SessionsDashboardAppTests.swift mac/SwitchboardTests/App/SessionsDashboardActionTests.swift mac/SwitchboardTests/App/LaunchSafetyTests.swift What: long lines split into locals or wrapped; no assertion changed. Why: make lint (line_length, swiftlint --strict).
- 2026-11-30 mac/SwitchboardShared/App/SessionsDashboardRows.swift What: the row building, grouping and helper half of SessionsDashboard as an extension in its own file. Why: swiftlint type_body_length and file_length. Effect: none in behaviour.
- 2026-11-30 contract/dashboard.md What: new contract file (D1-D6) outside F9's Owns list. Why: behaviour changes go into contract/ first; sessions.md and app.md belong to F7 and F8; Worker rule 4 allows a new file that is the feature's in spirit. Effect: the coordinator may link it from app.md at merge.
- 2026-11-30 mac/Switchboard/Sessions/SessionsPanelView.swift What: the bulk bar appears and disappears with a crossfade (.smooth, or 0.15 s ease under Reduce Motion), without glassEffectID morphing or a GlassEffectContainer. Why: those need a new GlassStyle helper, and GlassStyle.swift is F8's file; the bar is one glass capsule with borderless buttons, so no glass sits on glass. Effect: DESIGN 5/11's morph is a follow-up for GlassStyle's owner.
- 2026-11-30 mac/SwitchboardShared/App/SessionsDashboard.swift What: public confirm(_ question:) besides confirmStop(), and hasSessions, moveAllSources, moveAllTargets(from:), moveSelected(to:), dismissNotice(). Why: a SwiftUI confirmationDialog clears its binding before the button's action runs, so the view confirms the question it showed; the others back the panel's empty state, Move everything on..., bulk bar and notice. Effect: extra public surface on SessionsDashboard (export listed).
- 2026-11-30 test-change mac/SwitchboardTests/App/AppSecretTests.swift What: lists a session and asks to stop it before checking the dashboard's strings, and expects the dashboard to have rows. Why: the AC-010 check must see real dashboard text; no assertion weakened.
- 2026-11-30 test-change mac/SwitchboardTests/App/SessionsDashboardActionTests.swift What: LockedBox writes through mutate, two long lines split. Why: compile error and line_length; no assertion changed.
- 2026-11-30 test-change mac/SwitchboardTests/App/SessionsDashboardAppTests.swift What: LockedBox write through mutate, a long line split. Why: compile error and line_length; no assertion changed.
- 2026-11-30 test-change mac/SwitchboardTests/App/SessionsDashboardTests.swift What: withTranscript became a file-level helper passed as a trailing closure. Why: compile error (an unlabeled closure argument matched the id parameter); no assertion changed.
- 2026-11-30 Public Surface What: also public, for the app target, which sees only public API: SessionGrouping, SessionRowAction, SessionMoveTarget, SessionItem, SessionGroup, StopQuestion, and SessionsDashboard's properties and action methods (grouping, needsYouOnly, searchText, selection, notice, stopQuestion, showsTitles, needsYouCount, needsYouChipText, groups, items, hasSessions, selectedItems, selectionMoveTargets, moveTargets(for:), moveAllSources, moveAllTargets(from:), focus, switchInOrca, move, moveAll, stop, confirmStop, confirm, cancelStop, copyResumeCommand, openFolder, revealTranscript, openSelected, stopSelected, moveSelected, dismissNotice). Why: code review r1 CR-02; the views are in another module. Effect: none in behaviour.
- 2026-11-30 mac/SwitchboardTests/App/SessionsReviewR1Tests.swift What: failing tests for review round 1 (CR-03, CR-04, CR-05, CR-06, CR-08, CR-09, S1, S2, S3, S4, UI-01, UI-14), watched failing against stubs before the fixes; contract/dashboard.md gains D4.0 and the D1.1, D1.3, D2.3, D3.3, D4.3-D4.5 changes. Why: fix-round tests come first; contract first. Effect: one new test file; SessionMoveTarget loses its internal target field (CR-13).
- 2026-11-30 mac/SwitchboardTests/App/SessionsReviewR2Tests.swift What: failing tests for review round 2's low bugs (R2-01 empty bulk actions, R2-02 count kept across a repeated question, R2-06 relaunch-failed text, R2-07 cancel shows its own result), watched failing first; view fixes R2-03 (title column can't be re-shown), R2-04 (notice announced from an always-present container), R2-05/UI R2-01 (chip hit area inside the label), UI R2-02 (bar padding 14), UI R2-03 (empty detail cells hidden from VoiceOver); contract D4.0, D4.3, D5 updated. Why: round 2 passed; medium/low bugs are fixed test-first and closed by verify. Effect: one new test file.

## Open questions
-
