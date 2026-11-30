# Claude Desktop switching (Phase 2, on fakes)

## Why

**Request (verbatim):** "start next phase"

Phase 2 of `docs/01-plan.md`: switch the Claude Desktop login between accounts without logging out (SPEC §2
"Morning: Claude Desktop as Work; evening: Desktop as Personal, no logout", §4b, §4e Desktop row). The plan's items:
`DesktopProvider` (detect, graceful quit, snapshot/restore, relaunch, verify + auto-restore) and a confirmation when a
reply or task may be running. The gate *first real Desktop swap* stays with Tam.

Spike S4 (Desktop file layout, swap by hand) and S5 have not run. Like Phase 1, this is built and tested on a temp
`HOME` with a fake Claude app; every assumption about Claude's files is marked **[verify S4]** in code and contract,
and an unknown shape refuses to write (constitution IV).

**The user's words:** Asked how to start Phase 2 given S4 is unrun, Tam chose "Build on fakes first": contract and
code against a fake Desktop in a temp HOME, assumptions marked [verify S4]/[verify S5], nothing touches the real
Claude Desktop; Tam runs S4 later from runbook R4.

## Decisions

| Decision | Ruled out | Why |
|---|---|---|
| Live data folder `~/Library/Application Support/Claude`, app bundle id `com.anthropic.claudefordesktop` **[verify S4]** | discovering paths at runtime | SPEC §4b and runbook R4 name them; one constant each in the provider, so S4 corrects one place |
| Login items: `Cookies`, `Cookies-journal` (files), `Local Storage`, `Session Storage`, `IndexedDB`, `WebStorage` (folders), `config.json` (file) **[verify S4]** | only selected keys of `config.json` | SPEC lists "login keys in config.json" but nobody knows which keys until S4. The whole file is swapped, so Desktop preferences also follow the account. Narrowing to keys later is a contract change |
| A swap = shape check → graceful quit (if running) → **move** the live login items into a new Desktop backup → copy the outgoing login into the outgoing account's snapshot → copy the target snapshot in → compare byte for byte → open Claude | copying live items to the backup, then overwriting them in place | Moving is atomic per item and costs no disk; the backup is the exact pre-switch bytes; the live folder only ever receives complete copies renamed into place |
| A mismatch on verify, or any failure after the first move: remove what was copied in and move the backup's items back (auto-restore), result `restored`; if that fails too, `restoreFailed` naming the kept backup | leaving a half-swapped folder | constitution VI (SafeFS: capture, backup, write, verify, auto-restore) |
| A journal `desktop/swap-journal.json` (backup id, from, to) is written before the first move and removed after the store is saved; at launch a journal left behind means Switchboard was killed mid-swap, and the backup is restored if Claude isn't running | no crash recovery | A kill between moving the login out and copying the new one in would otherwise leave Desktop signed out with the login only in a backup folder |
| Desktop backups go to their own folder `…/Switchboard/desktop-backups/<yyyyMMdd-HHmmss-SSS>/` (0700) and keep the newest **10** | the shared `backups/` folder with its 20 (`docs/schema.md`) | Twenty Desktop swaps would rotate out every config-edit backup that exact uninstall (C3.6) relies on; Desktop backups can be hundreds of MB. Changes `docs/schema.md`'s Backups row |
| Snapshots in `…/Switchboard/desktop/<accountId>/` (folder 0700), replaced as a whole (copy to a temp folder, then rename) | updating a snapshot in place | A kill leaves the old or the new snapshot, never a mix |
| Quit only gracefully (the app's own quit, as ⌘Q), wait up to 30 s, never force-quit; still running → refused, nothing written | force-terminate after a timeout | constitution VI spirit (never SIGKILL); a reply in progress must not be killed |
| Confirm whenever Claude is running ("Claude will quit and reopen as <label>. A reply in progress stops.") | detecting a running reply | Nothing documented shows whether a reply runs (S5/S4 territory); asking every time is the safe reading of SPEC §4e "Switchboard asks first". The provider refuses an unconfirmed quit, so no caller can skip it |
| Claude is opened after every successful swap (and after an auto-restore), whether or not it was running | reopen only if it was running | The user clicked *Switch Desktop* to use Desktop as that account |
| A switch is refused when Desktop holds a login no saved account owns (no Desktop active account yet, and login items present): "Save the current Desktop login first" | swapping anyway (the login would survive only in a rotating backup) | No login is ever lost to a click |
| The Desktop identity is the user's choice (*Save current Desktop login as…*); Switchboard can't read who is signed in until S4/S5 | reading identity from Desktop files | Unknown format; fail safe. A login the user changed inside Claude would be saved under the active account: mitigated by the backup, closed by S4 |
| *Sign in another account* = quit (confirmed) → save the current login to its account → move the login items into a backup → open Claude signed out → the user signs in → *Save current Desktop login as…* | Claude's Log out | Log out revokes the saved login (SPEC §4b) |
| Everything runs in one `DesktopProvider` actor that refuses a second operation while one runs (`busy`) | queueing | A swap can take tens of seconds; a second click should not run a second swap afterwards |
| The Claude app is behind a `DesktopAppControlling` protocol (installed, running, quit, open); the real one (`NSRunningApplication`/`NSWorkspace`) lives in the app target | AppKit in `SwitchboardShared` | Tests use a fake; the shared framework stays free of AppKit for the widget (Phase 3) |
| Accounts tab: a *Switch Desktop* button (`macwindow` symbol, proposed DESIGN.md §8 addition) on accounts with a saved login, a "Desktop" active marker, and a Desktop menu in the footer (*Save current Desktop login as…*, *Sign in another account on Desktop…*) | a separate Desktop tab | SPEC §6 puts *Switch Desktop* on the account row |

**Proposals not asked for:** *Switch both* (SPEC §6 row action) and Activity's *Restore* for Desktop entries (SPEC §6,
plan Phase 4 Activity work) are left out; *Switch both* is one button calling both switches and can follow.

## Acceptance criteria

- **AC-001** SPEC §4b: Given Claude closed, account A active on Desktop with a snapshot, and B with a snapshot, when
  Desktop is switched to B, then the live login items equal B's snapshot byte for byte, A's snapshot holds exactly
  the login that was live before, the Desktop active account is B, a `switch_event` (surface `desktop`, via `native`,
  result `ok`) is stored, and Claude is opened.
- **AC-002** SPEC §4e: Given Claude running, when a switch is asked without confirmation, then it is refused
  (`needsConfirmation`) and Claude is neither quit nor its files touched; with confirmation, Claude is asked to quit
  gracefully, the swap runs only after it has exited, and Claude is opened afterwards.
- **AC-003** Given Claude running and confirmed, when Claude has not exited 30 s after the quit request, then the
  switch is refused (`quitTimedOut`), nothing is written, and no force quit is ever sent.
- **AC-004** contract C3.4 for Desktop: Given the copied-in login doesn't read back equal to B's snapshot, then the
  pre-switch login is put back byte for byte, the active account stays A, the event is `restored`, and Claude is
  opened; when putting it back fails too, the error is `restoreFailed` naming the kept backup.
- **AC-005** constitution IV: Given an unknown shape (Claude's data folder missing, a login item of the wrong kind,
  a symlink in place of a login item or its folder, `config.json` that isn't a JSON object, or a target snapshot
  with such a fault), when switching or saving, then it is refused (`needsUpdate`) with nothing written, and a
  faulty snapshot's login is marked `needs_update`.
- **AC-006** Given Switchboard killed at any step of a swap after the journal is written (tested at each step),
  when the app next launches with Claude not running, then the pre-switch login is back in place byte for byte, the
  journal is gone, and a `restored` event is stored; with Claude running, nothing is written and the journal stays.
- **AC-007** Given Claude signed in and closed, when the user saves the current Desktop login as account X, then
  X's snapshot (folder 0700) equals the live login items, X's Desktop login is `ok`, and X becomes the Desktop
  active account; Claude running needs confirmation, is quit first and opened after.
- **AC-008** Given a Desktop active account A, when the user chooses *Sign in another account*, then A's snapshot is
  updated from the live login, the live login items are moved into a Desktop backup (Claude's folder keeps every
  other file), Claude is opened, and no Desktop active account is set until a login is saved.
- **AC-009** Given login items present and no Desktop active account, when switching to B or choosing *Sign in
  another account*, then it is refused (`currentLoginNotSaved`) and nothing is written.
- **AC-010** constitution II: Given login files holding token-like strings, after a switch, a save, an auto-restore
  and a launch recovery, none of those strings appears in log lines, the SQLite file, stored errors or posted
  notifications.
- **AC-011** Desktop backups are made in `desktop-backups/`, the newest 10 are kept, and the config-edit backups in
  `backups/` are untouched by Desktop operations.
- **AC-012** SPEC §6: The Accounts tab shows *Switch Desktop* for accounts with a saved Desktop login and not
  Desktop-active, a Desktop active marker on the Desktop-active account, asks the AC-002 confirmation before
  switching while Claude runs, and posts `Claude Desktop switched to <label>` or `Couldn't switch Claude Desktop to
  <label>` with the error.

## Acceptance tests

| AC | Test | Run |
|---|---|---|
| AC-001 | mac/SwitchboardTests/Providers/DesktopSwitchTests.swift › DesktopSwitchTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopSwitchTests'` |
| AC-002 | mac/SwitchboardTests/Providers/DesktopQuitTests.swift › DesktopQuitTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopQuitTests'` |
| AC-003 | mac/SwitchboardTests/Providers/DesktopQuitTests.swift › DesktopQuitTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopQuitTests'` |
| AC-004 | mac/SwitchboardTests/Providers/DesktopRestoreTests.swift › DesktopRestoreTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopRestoreTests'` |
| AC-005 | mac/SwitchboardTests/Providers/DesktopShapeTests.swift › DesktopShapeTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopShapeTests'` |
| AC-006 | mac/SwitchboardTests/Providers/DesktopRecoveryTests.swift › DesktopRecoveryTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopRecoveryTests'` |
| AC-007 | mac/SwitchboardTests/Providers/DesktopSaveLoginTests.swift › DesktopSaveLoginTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopSaveLoginTests'` |
| AC-008 | mac/SwitchboardTests/Providers/DesktopSaveLoginTests.swift › DesktopSignInAnotherTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopSignInAnotherTests'` |
| AC-009 | mac/SwitchboardTests/Providers/DesktopShapeTests.swift › DesktopUnsavedLoginTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopUnsavedLoginTests'` |
| AC-010 | mac/SwitchboardTests/Providers/DesktopSecretTests.swift › DesktopSecretTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopSecretTests'` |
| AC-011 | mac/SwitchboardTests/Providers/DesktopRestoreTests.swift › DesktopBackupRetentionTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopBackupRetentionTests'` |
| AC-012 | mac/SwitchboardTests/App/AppDesktopTests.swift › AppDesktopTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AppDesktopTests'` |

## Definition of Done

- [x] Finished items are ticked in docs/01-plan.md — Phase 2's two build items ticked, the gate left open
- [x] Decisions are logged in docs/log.md — 2026-11-30 Phase 2 entries
- [x] Behaviour changes land in contract/ first — contract/desktop.md (D1–D6) written before the code, updated with each review round; contract/app.md A1.2, A5.1

## Must never break

- Claude Code switching, the pointer, Claude Code profiles and `~/.claude` are untouched by every Desktop operation
  (constitution I).
- Nothing in Claude's data folder outside the login items is written, moved or removed.
- Claude is never force-quit and Claude's Log out is never triggered.
- A login present before an operation is always recoverable afterwards: in place, in a snapshot, or in a kept backup.
- Tests never touch the real home, Claude's real data folder or the real Claude app (constitution III).
- No login file bytes in logs, SQLite, notifications or the widget snapshot (constitution II).

## Failure modes

- Crash or kill mid-swap → AC-006 (journal + launch recovery); snapshot replaced by rename → AC-007.
- I/O error or verify mismatch while copying in → AC-004.
- Claude relaunched by the user during the swap → re-checked before the first move; running → refused like AC-002,
  nothing written (covered in DesktopQuitTests).
- Unknown or changed file layout after a Claude update → AC-005.
- Concurrent operations (double click, widget later) → `busy` refusal (covered in DesktopSwitchTests).
- Symlinked login item or folder redirecting writes → AC-005 (recurring defect: symlinked parent).
- Untrusted data on disk (journal or snapshot read back malformed) → journal that doesn't parse is left in place and
  reported, never acted on (DesktopRecoveryTests); backup manifest checks as C3.9.
- Large IndexedDB folders → moves for the backup, `FileManager.copyItem` (APFS clones) for copies; no size limit.
- A login changed inside Claude while Switchboard thought it was A → saved as A on the next switch (Decisions:
  identity); recoverable from the Desktop backup; closed by S4.

## Out of scope

- Running spike S4/S5 or touching the real Claude Desktop (Tam's gate *first real Desktop swap*).
- Usage from the Desktop token (S5; the stub stays).
- *Switch both*, Activity *Restore* for Desktop entries, Desktop in the widget (Phase 3) and global shortcuts.
- Detecting whether a reply is actually running (always confirm instead).
- Reading which account Desktop is signed in to.
- Removing a Desktop login or deleting snapshots/backups by hand (deleting is an approval gate).

## Review

- **Recommended and chosen:** security, code and UI, because `Risk: high` and the diff touches `areas.sensitive` (Providers), the track is L, and `AccountsView.swift` is in `areas.ui`; chosen by the trigger list (L runs what fires). No dependency was added, so there was no dependency audit to run. Reviewers ran as fresh Opus agents given the plugin's `code-reviewer`/`ui-reviewer` definitions, since the plugin's agents aren't loaded in this session.
- **Verdicts:** security → `.sdlc/.work/findings/2026-11-30-l-desktop-provider/security-r1.md` FAIL (SEC-001–004), `security-r2.md` FAIL (SEC-010, SEC-011), `security-r3.md` PASS. Code → `code-reviewer-r1.md` FAIL (CR-001–010, 012, 013), `code-reviewer-r2.md` PASS. UI → `ui-reviewer-r1.md` FAIL (UI-001–004), `ui-reviewer-r2.md` PASS. Nothing waived.
- **Fixed (highs):**
  - SEC-001/CR-001: a leftover journal didn't stop the next operation, which could overwrite it and prune its backup → every operation is refused as `unfinishedOperation` while anything is at the journal path; pruning protects the journal's backup (DesktopReviewR1Tests › everyOperationIsRefusedWhileAnUnfinishedOperationsJournalExists).
  - SEC-002/CR-002: putting a login back deleted whatever was live, including a login signed in to after a crash → put-backs move it into `<backup>/displaced/` (recoveryKeepsALoginSignedInAfterTheInterruptionInsteadOfDeletingIt, aRollbackKeepsWhatItTakesOutOfClaudesFolder).
  - SEC-003: the journal was written through a symlink → refused when anything is at its path or a folder above it is a symlink; read only from a plain file with plain-name ids (aSymlinkAtTheJournalPathIsNeverWrittenThrough, aJournalNamingAnAccountThatIsNotAPlainNameIsNeverActedOn).
  - SEC-004/CR-004/UI-002: *Save as* deleted the replaced snapshot → kept in a Desktop backup, and the Save submenu marks the Desktop-active account (savingOverAnotherSavedLoginKeepsTheOldOneInADesktopBackup).
  - SEC-010: the old snapshot could be lost if keeping it failed after the swap → the archive backup is made first and the swap is undone on failure (whenTheOldSnapshotCantBeKeptTheSaveIsRefusedAndTheOldSnapshotStays).
  - SEC-011: the archive manifest was written into a folder Switchboard didn't make → the old snapshot is renamed into the fresh backup's `snapshot/` (keepingTheOldSnapshotNeverWritesThroughALinkPlantedInIt).
  - CR-003/SEC-007: recovery wrote with no shape or symlink check → Claude's folder and the backup folder are checked first (recoveryRefusesASymlinkedDataFolder, recoveryRefusesABackupFolderThatIsASymlink).
  - CR-005: the notifications part of AC-010 had no test → AppDesktopReviewR1Tests › noLoginBytesReachANotificationOrTheMessage.
  - CR-006: public API beyond the plan → DesktopError and the Desktop paths made internal; the app-facing additions recorded as a deviation.
  - UI-001/CR-011: the dialog's confirm did nothing (closing it cleared the pending action first) → the action travels with the question (confirmingRunsTheActionEvenWhenTheDialogWasDismissedFirst).
- **Fixed (medium and low bugs, test first unless noted):** CR-007 checks re-run after Claude quits; CR-008/SEC-008 temp copies swept; CR-009 store refusal no longer misreported; CR-010/UI-012 Activity text; CR-012/R2-1/R2-5 `journalNotRemoved` reported honestly for switch and sign-in, posted as a switch that worked; CR-013 Claude reopened after a failure that follows its quit, R2-3 but not on a half-restored folder; SEC-009/FP-5 unreadable folders fail closed; UI-003 busy state; UI-004/R2-001 only Desktop messages cleared; UI-005/R2-002 markers and spoken row name each surface; UI-007/008 copy and menu label; SEC-006 `snapshotFolder` refuses non-plain ids. SEC-012 (a failed swap-back deleted the old snapshot): fixed by reading the code, with no test. It needs two rename(2) failures in a row inside Switchboard's own 0700 folder, and there is no seam to inject them; the leftover is now kept under a name the sweep skips.
- **Tickets:** SEC-005 Claude-running check uses only the bundle id ([verify S4]; consider `SingletonLock`); N1 recovery message doesn't mention `displaced/`; N2/R2-4 after an unreadable recovery every operation stays refused with no in-app way out (needs a resolve flow); R2-004 kept backups have no Restore in the UI and rotate out after 10 (with Activity *Restore*, Phase 4); UI-006 28 pt hit targets for icon-only buttons (measure at first launch; shared modifier); UI-009 confirmation dialog presentation from the menu-bar popover (needs a launch); UI-010 "Quit Claude Desktop?" wording (contract change); UI-011 generic "Something went wrong."; R2-003 submenu checkmark isn't a native checked state; FP-2 the change file's Decisions name the journal under `desktop/`, contract and code use `desktop-swap-journal.json` in Switchboard's folder; FP-4 internal doc comments kept to match the codebase.
- **Design-system proposals for Tam:** add `macwindow` (Claude Desktop) and `terminal` (Claude Code) as surface symbols in DESIGN.md §8; a shared 28 pt hit-target modifier in §10; surface-named spoken row labels in §12. Not applied.
- **Drift and manual checks:** test files changed after the red step only for lint (`H`→`Kit`, wrapping) and the fake's `open()` no longer marks Claude running, each recorded and re-proven failing at Base; harnesses gained the fake Desktop app; `DesktopJournalFiles.swift` split out for length; round-review tests in their own files; the spoken Code marker became "active in Code" (A5.1 and PresentationTests). No `manual` ACs. Nothing visual was checked: the app was not launched.
- **Security:** all highs closed in round 3; no secrets in logs, SQLite, notifications or errors (DesktopSecretTests, AppDesktopReviewR1Tests); no force quit or Log out; tests use a temp home and a fake Claude app.
- **Lessons filed:** [knowledge/gotchas/swiftui-dialog-dismiss-runs-before-button-task.md](../../../knowledge/gotchas/swiftui-dialog-dismiss-runs-before-button-task.md); three lines added to `docs/sdlc/recurring-defects.md`.
