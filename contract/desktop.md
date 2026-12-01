# Claude Desktop (contract)

Numbered, testable rules for switching the Claude Desktop login (SPEC §4b, §4e Desktop row, §6). Continues
`provider-behaviour.md` (C1–C4) and `app.md` (A1–A6). Every fact about Claude Desktop's files is **[verify S4]**:
spike S4 hasn't run, so code behind these rules refuses an unknown shape instead of guessing (constitution IV).
Each rule names its test (`mac/SwitchboardTests/<Folder>/<File>` › suite).

## D1 Claude Desktop's files [verify S4]
- **D1.1** Claude's data folder is `~/Library/Application Support/Claude`; the app is bundle id
  `com.anthropic.claudefordesktop`. Each is one constant.
- **D1.2** The login items, relative to the data folder: files `Cookies`, `Cookies-journal`, `config.json`; folders
  `Local Storage`, `Session Storage`, `IndexedDB`, `WebStorage`. Any item may be absent. Nothing else in the data
  folder is ever written, moved or removed. `config.json` is swapped whole, so Desktop preferences follow the account.
- **D1.3** A shape is known when: the data folder exists and is a folder (not a symlink); every present login item is
  of its kind (regular file or folder), and neither it nor anything inside it is a symlink or another kind of file;
  a present `config.json` parses as a JSON object. Anything else refuses the operation as `needsUpdate` before
  anything is written. → `Providers/DesktopShapeTests` › DesktopShapeTests

## D2 Where Switchboard keeps Desktop logins
- **D2.1** An account's snapshot is `~/Library/Application Support/Switchboard/desktop/<accountId>/` (folder 0700)
  holding the login items as they were; `desktop_login` stores its path and status. An account id that isn't a plain
  name (`[A-Za-z0-9._-]+`, not `.` or `..`) is refused before any path is built. → DesktopShapeTests
- **D2.2** A snapshot is replaced whole: written to a temp folder beside it, then swapped in with one rename
  (`renamex_np` `RENAME_SWAP`), so a kill leaves the old or the new snapshot. A target snapshot that fails D1.3 marks
  the login `needs_update` and refuses. → `Providers/DesktopSaveLoginTests` › DesktopSaveLoginTests, DesktopShapeTests
- **D2.3** Desktop backups are `~/Library/Application Support/Switchboard/desktop-backups/<yyyyMMdd-HHmmss-SSS>/`
  (0700; a clash takes the next `-NNN`), holding the moved login items and `manifest.json` (`existed`: the item
  names present before), and, when they apply, `displaced/` (D3.3, D4.2), `snapshot/` (D3.4) and `outgoing.json` (D2.4). The newest 10 are kept, never the one a journal (D4.1) names. `backups/` (C3.9) is never
  touched by Desktop operations. → `Providers/DesktopRestoreTests` › DesktopBackupRetentionTests
- **D2.4** Each account's previous snapshot is `~/Library/Application Support/Switchboard/desktop-previous/<accountId>/`
  (folder 0700), outside backup rotation. Saving the outgoing account's login on a switch or sign-in (D3.2, D3.5) is
  the operation's last step: copy the live items (from the backup) to a temp folder beside the snapshot and verify it →
  write `outgoing.json` into the operation's backup, naming that temp folder, where the older previous copy is parked
  (`.<id>.old-…`) and where a new snapshot would be set aside on undo → park the older previous copy → rename the
  snapshot to the previous copy → rename the temp copy in. Nothing is deleted until the journal is removed; then the
  parked older copy goes. Undo (D3.3, D4.2) reads `outgoing.json` and, safe to rerun after a kill at any point, sets a
  new snapshot aside if one was put in place, renames the previous copy back to the snapshot and the older copy back
  to the previous copy (only when the account had a snapshot: the record says so), removes `outgoing.json`, then the
  leftovers. A record that doesn't parse, names another account than the operation's outgoing one, or names folders
  that aren't the account's temp names, refuses (`needsUpdate`). Rollback undoes it before putting the live login
  back; when the undo fails, the live login and active account are still put back, the journal is kept for the next
  launch to finish the undo, and the error is `restoreFailed`. A launch with no journal removes temp copies, set-aside snapshots and parked older copies a kill left
  behind. A second save from the same account replaces the previous
  copy **[verify S4: who is signed in can't be read yet]**. → `Providers/DesktopOutgoingSnapshotTests` ›
  DesktopOutgoingSnapshotTests, `Providers/DesktopOutgoingUndoTests` › DesktopOutgoingUndoTests,
  `Providers/DesktopRecoveryTests` › DesktopRecoveryTests

## D3 Operations
One `DesktopProvider` runs them, one at a time: a second one while one runs is refused as `busy`. While a journal
(D4.1) is left from an interrupted operation, every operation is refused as `unfinishedOperation` and nothing is
written, so that operation's backup can't be overwritten or pruned. → `Providers/DesktopReviewR1Tests`
- **D3.1 Quit.** With Claude running, an operation needs the caller's confirmation (else `needsConfirmation`, and
  Claude is neither asked to quit nor its files touched). Confirmed, Claude is asked to quit the way ⌘Q does; the
  provider waits up to 30 s for it to exit (else `quitTimedOut`, nothing written). There is no force quit. Claude
  found running again just before the first write refuses as `claudeRunning`. Claude's Log out is never used.
  → `Providers/DesktopQuitTests` › DesktopQuitTests
- **D3.2 Switch to B.** Needs B's snapshot (`ok`) and, when login items are present, a Desktop active account
  (else `currentLoginNotSaved`), unless the caller keeps the unsaved login (`keepingUnsaved`, *Switch Anyway*, D6.2):
  then it is moved into the switch's backup like any live login (D2.3) and nothing saves it as an account's. Steps: check shapes (D1.3, D2.2) → quit (D3.1) → create a backup and write the
  journal (D4.1) → move the live login items into the backup →
  copy B's items in (each to a temp name, then renamed; temp copies a kill left behind are removed first) → compare live items with B's snapshot byte for byte →
  store the Desktop active account B → save the moved items as the active account's snapshot (D2.4; with no login
  items live, its snapshot is left as it is) → remove the journal → prune backups → open Claude. The checks run again after
Claude has quit, before the first write, since Claude may write its files as it quits. A journal that can't be
removed after a finished switch is reported as `journalNotRemoved` (the next launch puts the previous login back); D3.5 does the same. Claude is opened again after
any failure that follows its quit, except `restoreFailed` (the folder is half restored). Stored: `switch_event`
  surface `desktop`, via `native`, result `ok`. Switching to the account already active does nothing.
  → `Providers/DesktopSwitchTests` › DesktopSwitchTests, `Providers/DesktopShapeTests` › DesktopUnsavedLoginTests,
  `Providers/DesktopOutgoingSnapshotTests` › DesktopOutgoingSnapshotTests,
  `Providers/DesktopSwitchAnywayTests` › DesktopSwitchAnywayTests
- **D3.3 Auto-restore.** Any failure after the first move (a copy error, a mismatch on compare, the store refusing
  the active account) moves the copied-in items into the backup's `displaced/` folder (never deleted) and moves the
  backup's items back, the active account stays, and an outgoing save under way is undone (D2.4) before the journal is
  removed; the event is `restored`, Claude is opened and the error is `verifyFailed` (or the failure's own). If putting back
  fails too: `restoreFailed` naming the backup, which is kept with the journal. → DesktopRestoreTests
- **D3.4 Save current login as X.** Needs login items present (else `noLogin`). Quit (D3.1) → replace X's snapshot
  with a copy of the live items (D2.2); the snapshot it replaces goes to a new Desktop backup (`snapshot/`), made before the swap; if it can't be kept, the swap is undone and the save refused, so the old snapshot is never lost → compare → `desktop_login` X `ok` → Desktop active account X → open Claude
  if it was running. → DesktopSaveLoginTests
- **D3.5 Sign in another account.** Login items present need a Desktop active account A (else
  `currentLoginNotSaved`). Quit (D3.1) → backup and journal → move the live login items into the backup → clear the
  Desktop active account → save them as A's snapshot as D3.2 does (D2.4) → remove the journal → open Claude, which starts signed
  out. The user then signs in and uses D3.4. → `Providers/DesktopSaveLoginTests` › DesktopSignInAnotherTests,
  `Providers/DesktopOutgoingSnapshotTests` › DesktopOutgoingSnapshotTests

## D4 Crash recovery
- **D4.1** The journal `~/Library/Application Support/Switchboard/desktop-swap-journal.json` (0600) names the backup,
  the Desktop active account before the operation and the target. It is written before the first move (refused when
  anything is already at its path, or a folder above it is a symlink) and removed last. → DesktopReviewR1Tests
- **D4.2** At launch (or from the doctor, DR3.2), a journal left behind means Switchboard stopped mid-operation. A
  recovery asked for while a Desktop operation runs is refused (`busy`) and touches nothing. With Claude not running, and Claude's data
  folder and the backup folder passing D1.3: temp copies are removed, any login item not from before the operation (one copied in, or a
  login signed in to since) moves into the backup's `displaced/` folder, the backup's items move back, the Desktop active account set back to the journal's
  (cleared when it had none), a `restored` event stored, and the journal removed; an outgoing save the backup records
  (D2.4) is undone first, so the outgoing account's snapshot and previous copy are as before the operation. With Claude running, nothing is
  written and the journal stays for the next launch. A journal or backup manifest that doesn't parse, a journal
  naming an account or backup that isn't a plain name, or anything but a plain file at the journal's path, is left
  in place and reported, never acted on. → `Providers/DesktopRecoveryTests` › DesktopRecoveryTests

## D5 Secrets
- **D5.1** No byte of a login item reaches a log line, the SQLite file, a stored error, a notification or the widget
  snapshot; errors name items and paths only. → `Providers/DesktopSecretTests` › DesktopSecretTests

## D6 App
- **D6.1** The Accounts row offers *Switch Desktop* when the account has an `ok` Desktop login and isn't the Desktop
  active account, and shows a Desktop marker on the Desktop active account; the Code marker reads "Code". The spoken
  row names each surface ("active in Code", "active on Desktop"). While a Desktop operation runs, every Desktop
  control is disabled and a second request is dropped without a notification. → `App/AppDesktopTests` › AppDesktopTests
- **D6.2** An operation refused with `needsConfirmation` becomes a pending confirmation the popover asks about
  (`Quit Claude?`); confirming runs the operation the question was asked about (carried with the question, so the dialog closing
  first can't lose it), cancelling drops it. A switch refused with `currentLoginNotSaved` becomes `Switch Anyway?`
  (button `Switch Anyway`): the live login is one no saved account owns; save it first, or switch anyway and it is
  kept only in a backup in `desktop-backups/` (the newest 10 are kept); Claude quits and opens as the account, and a
  reply in progress stops. Its confirm button is destructive and Return cancels it. Confirming runs the switch with `keepingUnsaved` and allows the quit. → AppDesktopTests, `App/AppDesktopSwitchAnywayTests` ›
  AppDesktopSwitchAnywayTests
- **D6.3** Notification id `desktop-switch`: `Claude Desktop switched to <label>`, or `Couldn't switch Claude Desktop
  to <label>` with the error text. A successful switch clears an earlier Desktop
  message. Activity lists Desktop switches as `Desktop: <from> → <to>` (no "via"), a put-back one with ` · put back`
  and not as done.
  → AppDesktopTests
- **D6.4** Launch runs D4.2 after `repairPointer`; a restore or a journal waiting for Claude to quit is shown in
  the popover. → AppDesktopTests
