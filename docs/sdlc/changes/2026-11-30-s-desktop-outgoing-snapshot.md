# Desktop switch keeps the outgoing account's saved login

## Why

**Request (verbatim):** "Desktop bugs first (Recommended)" — prove each Desktop bug a stray code review reported on
merge `625dc78`, then fix the real ones before the first real Desktop swap.

**Bug:** a Desktop switch from A to B saves whatever is live in Claude's folder as A's snapshot with
`replaceSnapshot(…, keepingOld: false)` (`DesktopProvider.swap`), which deletes A's previous snapshot. If the user
signed out inside Claude, or signed in as someone else, A's good saved login is gone: the live items survive only in
the switch's backup, and A's old snapshot nowhere. With nothing live (signed out), A's snapshot is replaced by an
empty folder. Proof: `DesktopOutgoingSnapshotTests` fails today on both. Root cause: the outgoing save treats the
live folder as A's login without keeping what it replaces, unlike *Save as* (D3.4), which keeps the old snapshot in
a backup.

## Decisions

| Decision | Ruled out | Why |
|---|---|---|
| The replaced snapshot is moved (renamed, never copied) to `desktop-previous/<accountId>/`, outside backup rotation, replacing the previous copy there; then the new copy is renamed in | keeping it in the switch's backup (built first; pruned after 10 backups, flagged by the code review); asking on every switch | Tam's choice after review: survives any number of other switches. A second wrong switch away from A still overwrites it, until S4 shows how to tell who is signed in |
| A's snapshot is saved last, after B is copied in, verified and stored; before its first rename, `outgoing.json` in the switch's backup names the temp copy, where the older previous copy is parked and where the new snapshot would be set aside; nothing is deleted until the journal is removed. Rollback and launch recovery undo the save exactly from that record (re-entrant, before the journal goes), then put the live login back | renaming the previous copy back after the journal is removed (round 1 of this fix: review CR-7..9, SEC-005 showed a kill or a failed rename could lose A's snapshot or its older copy) | A failed or interrupted switch is a no-op for A's snapshot and its previous copy at every kill point |
| With no login items live, the outgoing account's snapshot is left as it is | saving an empty snapshot | An empty folder is never a login |
| A login the user changed inside Claude is still saved as A's, with A's previous copy kept | refusing the switch | Switchboard can't tell who is signed in until S4/S5 |

**The user's words:** Approved the plan; after the reviews, asked how to protect A's previous snapshot, chose "Previous copy per account (Recommended)".

## Acceptance criteria

- **AC-001** contract D2.4, D3.2: after a switch from A to B, A's snapshot holds the login that was live and A's
  previous snapshot is in `desktop-previous/<A>/`; the switch made one backup.
- **AC-002** contract D3.2: a switch while no login items are live leaves A's snapshot unchanged and still switches to B.
- **AC-003** contract D2.4: A's previous copy is still there after twelve more switches between other accounts.
- **AC-004** contract D3.3: a switch that fails after A's snapshot was saved puts A's previous snapshot back, as well
  as the live login.
- **AC-005** contract D4.2: after a kill between moving A's snapshot aside and putting the new one in place, launch
  recovery puts A's snapshot and the live login back.
- **AC-006** contract D4.2: after a kill once A's snapshot was saved (before the switch finished), launch recovery
  puts back A's snapshot, A's older previous copy and the live login.
- **AC-007** contract D3.3: a switch that fails inside the outgoing save keeps A's snapshot and A's older previous copy.
- **AC-008** contract D3.2, D4.2: a kill while B's items are copied in leaves A's snapshot untouched, before and after
  recovery.
- **AC-009** contract D3.5: *Sign in another account* keeps A's replaced snapshot as its previous copy.

## Acceptance tests

| AC | Test | Run |
|---|---|---|
| AC-001 | mac/SwitchboardTests/Providers/DesktopOutgoingSnapshotTests.swift › DesktopOutgoingSnapshotTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopOutgoingSnapshotTests'` |
| AC-002 | mac/SwitchboardTests/Providers/DesktopOutgoingSnapshotTests.swift › DesktopOutgoingSnapshotTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopOutgoingSnapshotTests'` |
| AC-003 | mac/SwitchboardTests/Providers/DesktopOutgoingSnapshotTests.swift › DesktopOutgoingSnapshotTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopOutgoingSnapshotTests'` |
| AC-004 | mac/SwitchboardTests/Providers/DesktopOutgoingSnapshotTests.swift › DesktopOutgoingSnapshotTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopOutgoingSnapshotTests'` |
| AC-005 | mac/SwitchboardTests/Providers/DesktopOutgoingSnapshotTests.swift › DesktopOutgoingSnapshotTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopOutgoingSnapshotTests'` |
| AC-006 | mac/SwitchboardTests/Providers/DesktopOutgoingSnapshotTests.swift › DesktopOutgoingSnapshotTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopOutgoingSnapshotTests'` |
| AC-007 | mac/SwitchboardTests/Providers/DesktopOutgoingSnapshotTests.swift › DesktopOutgoingSnapshotTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopOutgoingSnapshotTests'` |
| AC-008 | mac/SwitchboardTests/Providers/DesktopOutgoingSnapshotTests.swift › DesktopOutgoingSnapshotTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopOutgoingSnapshotTests'` |
| AC-009 | mac/SwitchboardTests/Providers/DesktopOutgoingSnapshotTests.swift › DesktopOutgoingSnapshotTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopOutgoingSnapshotTests'` |

## Definition of Done

- [x] Finished items are ticked in docs/01-plan.md — Phase 2 fix line added and ticked
- [x] Decisions are logged in docs/log.md — the fix, Tam's per-account previous copy, the save-last design
- [x] Behaviour changes land in contract/ first — contract/desktop.md D2.3, D2.4 (new), D3.2, D3.3, D3.5, D4.2; docs/schema.md

## Must never break

- A failed switch still puts the previous live login back (D3.3), and a kill mid-switch is still recovered (D4).
- The switch's backup is never deleted by the snapshot step, even when that step fails.

## Out of scope

- The other reported Desktop bugs (`Network/Cookies`, Sign in another blocking a switch back, the popover message
  cleared by a Code switch): separate changes.

## Review

- **Recommended and chosen:** security and code, because `Risk: high` (Desktop login items are credentials) and the diff touches `areas.sensitive` (`Providers/`); chosen by Tam. Sized up from S/low to high-risk M at the start of Review (sdlc-sensitive rule).
- **Verdicts:** security → `.sdlc/.work/findings/2026-11-30-s-desktop-outgoing-snapshot/security-r1.md` FAIL — SEC-001; `security-r2.md` FAIL — SEC-005; `security-r3.md` PASS. Code (built-in `code-review high --max-findings all`, my ratings) → `code-reviewer-r1.md` FAIL — CR-1, 2, 3, 4, 6; `code-reviewer-r2.md` FAIL — CR-7, 8, 9; `code-reviewer-r3.md` FAIL — CR-14; `code-reviewer-r4.md` PASS. Four rounds, within the configured five; nothing waived.
- **Fixed:** the design changed twice. Round 1 (CR-1–3: the kept copy lived in a pruned backup, a failed switch didn't put A's snapshot back, a kill could leave it in a swept temp folder): Tam chose a per-account previous copy in `desktop-previous/<id>/` (D2.4). Round 2 (CR-7–9, SEC-005: the save ran before the switch was known to succeed, so a failure or kill could lose A's snapshot or its older copy): the outgoing save became the swap's last step, recorded in the backup's `outgoing.json` before its first rename, deleting nothing until the journal is removed, and undone exactly and rerunnably by rollback and recovery (AC-006–008). Round 3 (CR-14: the undo promoted a previous copy the save never moved when A had no snapshot): the record holds `hadSnapshot`. Also fixed, test first: the record's account is checked against the journal (CR-16, SEC-012); a launch with no journal sweeps leftover copies (CR-17, SEC-014); an undo failure still puts the live login back and keeps the journal (CR-20); the SEC-002 recovery test stops before copy-in again and the every-step kill tests check A's snapshot and previous copy (CR-19, CR-23); a backup-survival test for SEC-001; contract wording and citations (CR-4, 13, 25). AC-007 and AC-009 passed before their code (the round-1 code already met them); they stay as guards.
- **Tickets:** two wrong switches away from the same account (a signed-out Claude still keeps `config.json`) can still overwrite the previous copy until S4 shows who is signed in (CR-10, accepted in D2.4). A corrupt `outgoing.json` fails closed with no in-app way out (SEC-015), like the journal. Previous copies have no removal path when an account goes (SEC-009). No in-app way to restore a previous copy. The *Save as* path keeps its own kill window between its snapshot swap and its archive rename (SEC-002 r1, pre-existing).
- **Drift and manual checks:** deviations: sized up to high-risk M; the outgoing-save design (`FileSystemRoot.desktopPreviousDir`, the new `DesktopPreviousSnapshots.swift` split out for SwiftLint's file length, `docs/schema.md`); `DesktopOutgoingSnapshotTests` changed after its red run, re-proven failing at Base each time; two older tests moved their fault injection from `.activeSaved` to `.outgoingSaved` (the step before the journal is removed); `DesktopReviewR1Tests` SEC-002 re-aimed at `.itemMoved("IndexedDB")`; `DesktopRecoveryTests` assertions strengthened. No manual ACs. The decisions table and ACs were rewritten during Review on Tam's design choice.
- **Security:** no secrets in logs, `outgoing.json` or errors; symlinked snapshot or previous folders are refused before any undo rename; nothing is ever deleted before the operation commits; no dependency added.
- **Lessons filed:** two lines added to `docs/sdlc/recurring-defects.md` (change kept data last; record a multi-rename change before its first rename).

