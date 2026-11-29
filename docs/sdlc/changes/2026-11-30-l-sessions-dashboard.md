# Sessions dashboard (F9)

## Why

`docs/04-implementation-plan.md` §3 row F9 and its feature note, with §4a's F7 and F8 entries; the behaviour is
`docs/SPEC.md` §4f and §6, `docs/03-playbook.md` (Sessions dashboard) and `docs/DESIGN.md` §5, §8, §10–§12. F7 built
the registry and the per-session actions and F8 a placeholder Sessions tab; F9 turns that tab into the dashboard
(grouping, filter, search, row and bulk actions, "needs you" chip and badge) and adds the pop-out `NSPanel`.

Coordinator's words: keep the dashboard's logic (grouping, filtering, search, selection, bulk actions, badge count,
which actions a row allows) in an `@Observable` view model without SwiftUI, unit-tested; views stay thin. Title,
model, context and cost don't exist yet: empty cells with the hint, no invented data. The only custom glass is the
bulk-action bar and the "needs you" chip, through `GlassStyle`. Orca sessions offer Focus and Switch in Orca only.
Stop on a working session needs confirmation. Never SIGKILL.

The rules are written in the new `contract/dashboard.md` (D1–D6).

## Decisions

| Decision | Chosen | Ruled out | Why |
|---|---|---|---|
| Where the logic lives | `SessionsDashboard` (`@MainActor @Observable`, no SwiftUI) in `SwitchboardShared/App/`, owned by `AppModel` as `sessionsDashboard`; row presentation in `SessionsDashboardItem.swift`. Views: `UI/SessionsTabView.swift` (popover), `Sessions/SessionsPanel*.swift` (panel) | Logic in the views | Plan §2 (unhosted tests), the coordinator's brief. |
| How the model acts | It is handed F7's `SessionActions` and `SessionRestarter` at launch (`connect`); before that, actions do nothing (there are no rows either) | A new protocol over them | Both already run on fakes in tests; a protocol with one implementation needs a reason (constitution V). |
| Pasteboard and Finder | `SessionsWorkspace` protocol (copy, open folder, reveal file) injected through `AppDependencies.workspace`; the real one (`FinderSessionsWorkspace`, AppKit) only uses `NSPasteboard`, `NSWorkspace.selectFile(_:inFileViewerRootedAtPath:)` and `activateFileViewerSelecting`, after checking the path is an existing folder/file | `NSWorkspace.open` | `open` on a folder path that is an app bundle launches it; the paths come from hook files any local process could write. Tests use a fake, so nothing real is touched. |
| *Switch in Orca* | Brings Orca forward (SR4.4's `focus(.orca)`) and says "Switch <project>'s account in Orca." | Calling `orca account select` | Switching an Orca session is Orca's; `account select` changes the active account for everything, which is not what a per-session action means, and the CLI must not be driven from here. |
| Empty cells | Title, model, context and cost columns empty; hint text per D1.3 (scan-only rows: SPEC §4f's "restart it for full details"; others "Not available yet.") | Showing "—" or reading transcripts | F7 note: not built (S11). |
| Git branch | Not added | `git` through `ProcessRunner` per row | The note allows it "if it stays small"; it adds a process per row per refresh and a cache; left for when titles come (S11). |
| Keyboard | Panel `Table` keeps its own ↑↓ selection bound to the model; ↩ (`primaryAction`), ⌘M (move dialog), ⌫ (`onDeleteCommand` → stop request) and Esc (closes the panel) call the model | Re-implementing arrow keys | The system table already does ↑↓ correctly with VoiceOver. |
| Popover tab | Grouped `List` with a row ⋯ `Menu`, search field, group-by menu, "needs you" chip, pop-out button; no multi-select and no bulk bar there | The full table in 360 pt | DESIGN §5: the bulk bar floats in the panel; the popover is too narrow for columns. |
| Panel | `NSPanel` (titled, closable, resizable, utility), 960 × 600, min 720 × 420, frame autosaved, `.floating` level when *Stay on top* (stored in `AppSettings.sessionsPanelOnTop`); `NSHostingController` with `sceneBridgingOptions = [.toolbars]` so `.toolbar` and `.searchable` land in the panel's toolbar; Esc closes | A SwiftUI `Window` scene | CLAUDE.md: the only other window is the `NSPanel`; a `Window` scene shows in the Window menu and can bring a Dock icon. |
| Contract file | New `contract/dashboard.md` | A section in `sessions.md` | `sessions.md` is F7's; plan Worker rule 4 allows a new file that is the feature's own (deviation recorded). |
| Placeholder | `RunningSessionsListView.swift`, `SessionRow` and `AppModel.sessions` removed; `AppSecretTests` reads the dashboard's rows instead | Keeping the placeholder | §4a F8: "F9 replaces that file"; dead code otherwise. |

## Acceptance criteria

- **AC-001** — D1.1–D1.4, SPEC §4f "Each row shows": a row shows its account label and colour (`Unknown account` when unknown), project folder name (`Unknown folder`), where with tty, state text and symbol for all five states, started and last activity times; title, model, context and cost are empty with the D1.3 hint (scan-only rows: "restart it for full details"); the title column follows *Show session titles*; the accessibility label reads `<project>, <state>, <account>, <where>`.
- **AC-002** — D2.1, SPEC §4f "Grouping": grouping by account (default, System default first, `Unknown account` last), by project (keyed by full path, `Unknown folder` last) and by state (Needs you, Working, Idle, No hooks, Ended unexpectedly) gives those groups in that order with no empty group.
- **AC-003** — D2.2, D2.3: the *Needs you* filter shows only `needs_you` rows; search matches project name (and title) ignoring case and diacritics and combines with the filter; the needs-you count counts `needs_you` rows regardless of filter and search.
- **AC-004** — D3.1–D3.4, playbook "Orca sessions: Focus and Switch in Orca only": the actions offered per row: Orca → Focus and Switch in Orca only; ended → Copy resume command, Open folder, Reveal transcript only; Agent Teams, remote and unknown-place rows offer no Move and no Stop; VS Code rows no Move; scan-only rows no Move and no Copy resume command; move targets leave out the row's own account and accounts without a usable config dir.
- **AC-005** — D4.3, playbook "Stop on a working session needs confirmation; never SIGKILL": stopping an idle row signals SIGINT at once; stopping a working, needs-you or scan-only row asks first and signals nothing until confirmed; *Cancel* signals nothing; bulk stop asks once for the whole selection and skips rows that don't offer Stop; an Orca row is never signalled; only SIGINT and SIGTERM are ever sent.
- **AC-006** — D4.2, SPEC §4f Move and Bulk: *Move to account* restarts each chosen row on the target through the restarter (same tab, `--resume`), leaves the pointer alone, reports "Moved N to <label>." plus one line per row left (e.g. still busy); bulk move and *Move everything on A to B* move only rows that offer Move.
- **AC-007** — D4.1, D4.4, D3.1: *Focus* asks the terminal controller for the row's tab (or VS Code folder, or Orca); *Switch in Orca* only brings Orca forward; *Copy resume command* copies SR4.3's command; *Open folder* and *Reveal transcript* hand the path to the workspace and report a missing path.
- **AC-008** — D4.5, SPEC §6 panel keys: selection drops ids no longer listed; ↩ focuses the single selected row; ⌘M's targets are the targets common to the selection; ⌫ asks to stop the selection.
- **AC-009** — D2.3, D6.1, A1.2, A4.3: after launch the dashboard lists the registry's sessions with account labels from the Vault; the menu bar badge equals the dashboard's needs-you count; showing, grouping, filtering, searching and selecting rows sends no signal, focuses or types nothing, copies nothing and changes no file outside Switchboard's own folders.
- **AC-010** — Constitution II: no secret seeded in the fake Keychain appears in any dashboard row text or result text (the existing `AppSecretTests` now reads the dashboard).
- **AC-011** — DESIGN §5, §8, §10, §12; SPEC §4f, §6: the app builds with the popover Sessions tab (search, group-by, "needs you" chip, pop-out button) and the `NSPanel` (960 × 600, min 720 × 420, stay on top, `Table` with grouping, `.searchable`, bulk bar), glass only through `GlassStyle` on the chip and the bulk bar, semantic colours, text styles and DESIGN §8 symbols. **manual**: the look and the panel's behaviour can only be checked by eye on a running app, which this run may not launch; `make build` and the UI review check the code.

## Acceptance tests

| AC | Test | Run |
|---|---|---|
| AC-001 | mac/SwitchboardTests/App/SessionsDashboardTests.swift › SessionsRowTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionsRowTests'` |
| AC-002 | mac/SwitchboardTests/App/SessionsDashboardTests.swift › SessionsGroupingTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionsGroupingTests'` |
| AC-003 | mac/SwitchboardTests/App/SessionsDashboardTests.swift › SessionsGroupingTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionsGroupingTests'` |
| AC-004 | mac/SwitchboardTests/App/SessionsDashboardTests.swift › SessionsActionsOfferedTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionsActionsOfferedTests'` |
| AC-005 | mac/SwitchboardTests/App/SessionsDashboardActionTests.swift › SessionsStopTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionsStopTests'` |
| AC-006 | mac/SwitchboardTests/App/SessionsDashboardActionTests.swift › SessionsMoveTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionsMoveTests'` |
| AC-007 | mac/SwitchboardTests/App/SessionsDashboardActionTests.swift › SessionsActionTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionsActionTests'` |
| AC-008 | mac/SwitchboardTests/App/SessionsDashboardTests.swift › SessionsSelectionTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionsSelectionTests'` |
| AC-009 | mac/SwitchboardTests/App/SessionsDashboardAppTests.swift › SessionsDashboardAppTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionsDashboardAppTests'` |
| AC-010 | mac/SwitchboardTests/App/AppSecretTests.swift › AppSecretTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AppSecretTests'` |
| AC-011 | manual | `make build` and the UI review; appearances and window behaviour need a running app, which this run may not launch |

## Definition of Done

- [x] Finished items are ticked in docs/01-plan.md — n/a: the coordinator records it at merge (Worker rule 4)
- [x] Decisions are logged in docs/log.md — n/a: the coordinator records it at merge (Worker rule 4); every decision is in ## Decisions above and in ## Review
- [x] Behaviour changes land in contract/ first — `contract/dashboard.md` (new, D1–D6) written before the code and updated with each review fix (D4.0, D1.1, D1.3, D2.3, D3.3, D4.3–D4.5, D5)

## Must never break

- Never SIGKILL; only SIGINT then SIGTERM, through F7's `SessionActions`/`SessionRestarter` (constitution VI).
- Orca, Agent Teams, remote and unknown-place sessions are never signalled, restarted or moved from the dashboard.
- A working session is never stopped without the user's confirmation.
- *Move* never writes the pointer or the active account.
- Opening, filtering or selecting in the dashboard has no side effect; launch safety (A1.2) holds.
- No secret reaches the dashboard's text.
- Finder actions never launch the item at the path (an `.app` folder, a script).

## Failure modes

- Untrusted input: `cwd` and `transcriptPath` come from hook files any local process could write → only reveal in Finder, after an existence and type check; the resume command keeps SR3.5's quoting (AC-007).
- Concurrent use: rows change every second while a move or stop runs → actions look rows up by id at the time they run (F7 re-checks before any signal); the row shows it is busy and offers no second move/stop; selection drops vanished ids (AC-008).
- A row that starts working between the confirmation question and the stop → the stop call answers `needsConfirmation` and the model asks again (AC-005).

## Out of scope

- Clicking a "needs you" notification focuses the session; the widget's "4 running · 1 needs you" (SPEC §4f Attention): no such notification exists yet (F8 posts switch, ask and threshold notifications only) and the widget is Phase 3.
- Global shortcut ⌥⌘S for the panel (KeyboardShortcuts is not in `project.yml`, §4a F8).
- Session titles, git branch, model, context, cost (S11).

## Review

**What fired and why** (self-chosen, L): Security (Risk high: `cwd` and `transcriptPath` from hook files any local process can write reach Finder and the pasteboard; the dashboard drives stops and moves); Code (L, public surface, large diff); UI (`areas.ui`: `mac/Switchboard/UI/**`, `*View*.swift`). Each ran as a fresh `opus` agent (`sdlc:code-reviewer`, `sdlc:code-reviewer` with the security section, `sdlc:ui-reviewer`). No screenshots: the app may not be launched in this run. Reports: `.sdlc/.work/findings/2026-11-30-l-sessions-dashboard/*-r1.md`, `*-r2.md`.

**Verdicts**
- Round 1: code FAIL (CR-01, CR-02, CR-03, CR-04, CR-06), security PASS (S1 high-if-confirmed, S2 medium, S3/S4/S5 low; none confirmed), UI FAIL (UI-01, UI-02).
- Round 2: code PASS, UI PASS. Their low bugs (code R2-01–R2-07, UI R2-01–R2-03) were fixed test first and closed by `verify.py`.

**High findings and what fixed them** (failing tests first: `SessionsReviewR1Tests`, `FinderTargetTests`, `SessionsReviewR2Tests`)
- CR-01 / UI-02: the panel always showed the Title column. Now hidden through `TableColumnCustomization` visibility while *Show session titles* is off, and it can't be re-shown from the header (`disabledCustomizationBehavior(.visibility)`); a view behaviour, checked by both reviews by reading (AC-011 manual).
- CR-02: most of the new API was public without being listed. Listed in `## Deviations` with the reason (the views are in the app module).
- CR-03: actions on rows that were gone, busy or ended, and moves to accounts that can't take sessions, did nothing silently. Contract D4.0: one message for each case; bulk actions with nothing left say so (R2-01).
- CR-04 / CR-05 / S2: the Finder guard was untested and an `.app` folder could be handed to Finder's open-folder call. `FinderSessionsWorkspace.folderTarget/fileTarget` now resolve the path with `realpath(3)`, require it absolute and existing, *select* a package in its parent (never open it), and require a transcript to be a regular file; tested on a temp folder with a bundle and a symlink to it.
- CR-06: the busy state (D3.3) and *Max wait* from Settings had no test. Tests added (they passed already).
- UI-01: the "needs you" chip looked the same on and off. Text now `Needs you · N` / `Only needs you · N` from the model (D2.3), semibold when on.

**Medium and low findings fixed as bugs**: S1 (no resume command for a row whose config dir matches no account, D3.3), S3/CR-08 (a confirmed stop skips rows a move is running on), S4 (control, format and separator characters in the folder name become spaces, D1.1), CR-07 (panel ↩ goes through `openSelected`), CR-09/R2-02/R2-07 (a repeated stop question keeps the first count, and Cancel shows that stop's own result), CR-13 (`SessionMoveTarget` no longer carries a made-up target), R2-06 (relaunch-failed text no longer points at an action the row may lack), R2-03 (title column), R2-04/R2-05, UI-03–UI-14 and UI R2-01–R2-03 (state text not red, visible scan-only hint in the panel, bulk bar in a bottom inset, 28 pt targets on the menu and chip, utility/full-size panel, empty cells hidden from VoiceOver, notices announced, multi-row context menu, chip always in the panel toolbar, padding on the 14/12/8 scale).

**Tickets (not fixed in this change)**
- CR-10: rows on hidden or removed accounts show their label without a colour (the model only gets listed accounts' tints).
- CR-11: with the popover and the panel both open, the same stop question shows in both, and a notice is announced twice.
- CR-12 (unconfirmed): ⌘M on a hidden button may compete with a Minimize key equivalent; check by hand.
- CR-14: `groups` is recomputed several times per render; cache it if the list grows.
- CR-15 / UI-15: the bulk bar uses `.regular` glass without `.interactive()` and crossfades instead of `glassEffectID` morphing in a `GlassEffectContainer`; both need a `GlassStyle` helper, and `GlassStyle.swift` is F8's file (recorded deviation).
- S5: VS Code *Focus* opens the hook file's `cwd` (F7's `SessionActions.focus`), and Focus is offered on Agent Teams rows; F7 behaviour.
- The UI review's design-system proposals, for Tam: add `ellipsis.circle`, `exclamationmark.triangle`, `questionmark.circle`, `pin`, `terminal`, `magnifyingglass` to DESIGN §8; say in §5 that the chip is the one custom glass allowed inside the popover; a `GlassStyle` container/morph helper for §11.

**Drift and manual checks**: the state file's Deviations list each one (new `contract/dashboard.md`, `SessionsDashboardRows.swift` split for lint, the crossfade instead of the morph, extra public API, test changes for compile and lint only, the AC-010 test now lists a session). AC-011 is manual: `make build` passes and both reviews read the views against DESIGN.md; the look in each appearance, the panel's toolbar bridging (`sceneBridgingOptions`), the Title column hiding live, hit targets and VoiceOver can only be checked on a running app, which this run may not launch.

**Lessons filed**: two lines in `docs/sdlc/recurring-defects.md` (a setting the model exposes but the view ignores, tested only on the model; a `.plain` toggle that hides its own on state).
