# Desktop "Switch Anyway" for an unsaved login

## Why

**Request (verbatim):** "Desktop bugs first (Recommended)" — the third finding of the stray review of merge `625dc78`:
after *Sign in another account*, the user can't switch Desktop back to any saved account.

**Bug:** *Sign in another account* (D3.5) clears the Desktop active account and opens Claude signed out. Claude then
writes `config.json` and storage, which counts as a login (`hasLogin`: any login item present), so every switch is
refused with `currentLoginNotSaved` ("Save the current Desktop login first"). The only way back is to save those
signed-out leftovers over some account's snapshot. Proof: `DesktopSwitchAnywayTests` and
`AppDesktopSwitchAnywayTests` fail today. Root cause: the guard ("a login no saved account owns is never swapped
away", Phase 2 decision) can't tell signed-out leftovers from a real new sign-in until S4, and offers no way past it.

**The user's words:** Asked how a switch with an unsaved Desktop login should behave, Tam chose "Offer \"Switch
anyway\" (Recommended)": keep the refusal, but the dialog offers *Save it first…* or *Switch anyway*; *Switch anyway*
moves the unsaved login into that switch's backup (kept with the newest 10) and switches.

## Decisions

| Decision | Ruled out | Why |
|---|---|---|
| `DesktopProvider.switchTo` takes `keepingUnsaved` (default `false`); with it, an unsaved live login is moved into the switch's backup like any live login (D2.3) and the switch goes ahead | always switching; keeping the refusal only | Tam's choice. The default keeps the guard for every other caller |
| The popover turns `currentLoginNotSaved` on *Switch Desktop* into a pending question, `Switch Anyway?`, whose action is the same switch with `keepingUnsaved` | a separate menu command | The existing confirmation (D6.2) carries its action, so the dialog closing first can't lose it |
| One question covers quitting Claude too: confirming allows the quit, and the message says Claude quits and reopens | asking twice | One decision, one dialog; the message names both effects |
| No outgoing snapshot is saved for an unsaved login (no Desktop active account) | saving it somewhere new | Nothing owns it; it stays only in the switch's backup, as Tam chose |

**Proposals not asked for:** None. *Sign in another account* with an unsaved login stays refused (not reported, not asked).

## Acceptance criteria

- **AC-001** contract D3.2: with an unsaved Desktop login (after *Sign in another account*), a switch to A with
  `keepingUnsaved` puts A's login live, makes A the Desktop active account, and keeps the unsaved login in the
  switch's backup.
- **AC-002** contract D6.2: *Switch Desktop* refused for an unsaved login shows `Switch Anyway?` (button
  `Switch Anyway`), saying no saved account owns the current login and that it is kept in a backup; nothing changes yet.
- **AC-003** contract D6.2: confirming *Switch Anyway* switches Desktop to the account; cancelling changes nothing.

## Acceptance tests

| AC | Test | Run |
|---|---|---|
| AC-001 | mac/SwitchboardTests/Providers/DesktopSwitchAnywayTests.swift › DesktopSwitchAnywayTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/DesktopSwitchAnywayTests'` |
| AC-002 | mac/SwitchboardTests/App/AppDesktopSwitchAnywayTests.swift › AppDesktopSwitchAnywayTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AppDesktopSwitchAnywayTests'` |
| AC-003 | mac/SwitchboardTests/App/AppDesktopSwitchAnywayTests.swift › AppDesktopSwitchAnywayTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AppDesktopSwitchAnywayTests'` |

## Definition of Done

- [x] Finished items are ticked in docs/01-plan.md — Phase 2 fix line added and ticked
- [x] Decisions are logged in docs/log.md — the fix and Tam's Switch Anyway choice
- [x] Behaviour changes land in contract/ first — contract/desktop.md D3.2, D6.2

## Must never break

- Without `keepingUnsaved`, a switch with an unsaved login is still refused and writes nothing
  (`DesktopSwitchAnywayTests.aSwitchWithAnUnsavedLoginIsStillRefusedByDefault`).
- A failed or interrupted *Switch Anyway* puts the unsaved login back live (D3.3, D4.2), as any switch does.
- No saved account's snapshot or previous copy changes on *Switch Anyway*.

## Failure modes

- Claude running → the same quit rules (D3.1): confirming the question allows the quit; still refused when it won't quit.
- A crash mid-switch → D4.2 puts the unsaved login back from the backup (the journal names no active account).

## Out of scope

- *Sign in another account* while an unsaved login is live (still refused).
- Restoring an unsaved login from a Desktop backup in the app (no Restore yet; ticket from Phase 2).
- The remaining Desktop findings (`Network/Cookies`, the popover message cleared by a Code switch).

## Review

- **Recommended and chosen:** security and code, because `Risk: high` and the diff touches `areas.sensitive` (`Providers/`); chosen by Tam. UI added in round 2 by the trigger table, when the CR-5 fix touched `AccountsView.swift` (`areas.ui`).
- **Verdicts:** security → `.sdlc/.work/findings/2026-11-30-m-desktop-switch-anyway/security-r1.md` PASS. Code (built-in `code-review high --max-findings all`, my ratings) → `code-reviewer-r1.md` FAIL — CR-1, CR-3, CR-5; `code-reviewer-r2.md` PASS. UI → `ui-reviewer-r1.md` PASS. Nothing waived.
- **Fixed:** CR-1 (high): confirming *Switch Anyway* quit Claude without saying a reply in progress stops; the message says so. CR-3/SEC-001: the message says only the newest 10 backups are kept, and (CR-8) names `desktop-backups`. CR-5/CR-7/UI-001/UI-004: on *Switch Anyway?* the confirm button is destructive and Return goes to Cancel (`DesktopConfirmation.confirmIsDefault`). UI-002/UI-005/CR-9: shorter copy, "Claude quits and opens as <label>" (a switch always opens Claude). CR-11: a test with Claude running (one question covers the quit). Tests: `AppDesktopSwitchAnywayTests`.
- **Tickets:** CR-2: when Claude writes its files only as it quits, the user sees *Quit Claude?*, Claude reopens, then *Switch Anyway?* quits it again (existing reopen-after-refusal behaviour). CR-4/UI-003: no *Save it first…* button; the text points to Desktop › Save current Desktop login as, since saving needs an account picked (deviation from the option text Tam chose). CR-10: a stale *Switch Anyway?* confirmed after a new sign-in moves the newer login without a new question. CR-6: Desktop file moves don't go through `SafeFS` (pre-existing, in `docs/log.md`). UI proposal for Tam: a DESIGN.md "Confirmation dialogs" rule (short copy; destructive confirm and Cancel default when data moves; never an implicit default).
- **Drift and manual checks:** deviations: `AccountsView.swift` (Return and destructive role per question); `AppDesktopSwitchAnywayTests.swift` gained two tests after the red step, re-proven failing at Base (the first was written in the same step as its fix); no *Save it first…* button. Manual, for the first launch: on *Switch Anyway?*, Return cancels and the confirm button shows as destructive (no view test exists).
- **Security:** the flag is reachable only from the *Switch Anyway?* question (internal `DesktopAction`); the unsaved login goes into the switch's backup by the existing moves, protected from pruning while its journal exists; no saved snapshot or previous copy changes; no secrets in the new text.
- **Lessons filed:** one line added to `docs/sdlc/recurring-defects.md` (data-moving confirmations: Cancel default, destructive confirm, every consequence stated).

