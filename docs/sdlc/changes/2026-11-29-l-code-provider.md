# Code provider (F6)

## Why

**Request (verbatim):** Build feature F6 (Code provider) of the Switchboard project, unattended, in this worktree (branch based on integration/phase-1). […] Deliverable: feature F6 exactly as its row and note describe, plus the three F6 tickets of section 4a, run as one sdlc change per Worker rule 1, ending in a commit on this worktree's branch with a clean working tree. You may edit only the paths in the F6 "Owns" column plus your own sdlc records (Worker rule 4), and the F1 and F2 files that ticket (a) names. F1, F2 and F4 are merged: use their API, do not rebuild it. OrcaSync already moves the pointer and ActiveState when Orca's selection changes, so a switch you make through Orca must not be applied twice.

The spec is the F6 row, its Feature note and the three F6 tickets of `docs/04-implementation-plan.md` §3/§4a, with `docs/SPEC.md` §4, §4c, §4d and `docs/03-playbook.md` "Switching Claude Code" and "Orca". The rules are written as `contract/code-provider.md` K1–K6. F6 is the one place a Claude Code switch happens: Orca first when Orca owns the account, then the atomic pointer write, the active state, the Activity log entry and the callbacks the UI, widget and *On switch* hang off (F7, F8). It also adds an account (open a terminal to sign in, then adopt the profile) and reconciles with Orca when Orca starts, so the newer of the two selections wins.

**The user's words:** None asked (unattended run, Worker rule 2).

## Decisions

| Decision | Ruled out | Why |
|---|---|---|
| Rules in a new `contract/code-provider.md` (K1–K6), K5 amending P4.4/P5.2/P5.3 | Editing `contract/provider-behaviour.md` or `contract/profiles.md` | Those are F1's and F2's files (Worker rule 4); F2 and F4 did the same. |
| `CodeProvider` actor with a call-order queue for switches and reconciles | Relying on actor isolation | Actor methods interleave at every `await` (recurring defect); two switches must not mix their writes. |
| Orca path stores the active state **before** `orca account select`, then writes the pointer | Select → pointer → state, as the native path | `OrcaSync` (F4's file) applies a selection change unless that account is already the active one. Storing first closes the window where a poll between select and the state write would apply the same switch a second time and report it as Orca's. On a failed select the previous state is put back; the pointer was never touched, so B3.2 still holds. |
| A failed pointer write after Orca accepted keeps the stored state on the target (where Orca is) and fails; the repair step writes the pointer (decided in Review, code K1.4-RACE) | Putting the previous state back; selecting the old account in Orca again | Putting it back left `OrcaSync`'s applied selection on the target, so Orca's selection was never applied again; a second Orca call can fail too. |
| One owner for the pointer + Code state: Orca syncs run through `CodeProvider.syncOrca`/`pollOrca`, inside the provider's queue, and every queued step first repairs the pointer to follow the stored state (decided in Review, code STATE-SPLIT, SHARED-OWNER) | Editing `OrcaSync` (F4's) to share a lock; retrying each rollback | A failed rollback or a kill mid-switch left them disagreeing with nothing to repair them; one queue and one repair rule cover every path. |
| Outcomes reach observers through `outcomes()` streams, yielded inside the queue (decided in Review, code NOTIFY-ORDER) | Callbacks awaited after the queue | Callbacks on a re-entrant actor could see two switches out of order; inside the queue they would deadlock an observer that switches. The VS Code integration (F5's `VSCodeEnvIntegration.apply`) subscribes here (F8). |
| Reconcile first applies Orca's accounts with the selection set to unknown, and a pending switch Orca already has is logged as delivered (decided in Review, code K3-LIST, K3-PEND) | Skipping `OrcaSync` on push paths | Removed, added and moved Orca accounts are seen on every path without a stale baseline; an undelivered flag would later push the old selection over a newer Orca change. |
| "Pending push to Orca" is derived from the store: active state not by Orca and the newest successful Code event is a native switch to it; a push logs a `via: orca` event | A new settings key or file for the pending flag | No schema or F1 change; survives restarts; a logged push isn't pushed again. |
| Reconcile hands the list to `OrcaSync.apply`, then pushes or applies Orca's selection | Reconcile without OrcaSync | New Orca accounts must be listed before their selection can be mapped, and OrcaSync's baseline must be the read reconcile acted on, so its next read doesn't apply the same change again. |
| When Switchboard's change isn't newer, Orca's selection is applied at reconcile (pointer + state `changedBy: orca`) | Only pushing | "Latest change wins" both ways; OrcaSync's first read is only a baseline (F4 decision), so without this a change made in Orca while Switchboard was off would never show. |
| A switch to a Switchboard-owned account never touches Orca, also at reconcile | Pushing `system` to Orca | B3.1: Orca can only select its own accounts or System default. |
| Origin `orca` refused by `switchTo` | Accepting it | Orca's changes come through OrcaSync; an `orca` origin would break the pending-push rule. |
| Add-account flow: injected `AddAccountSteps` (open terminal, read identity); the real terminal step is out of F6 | Implementing Terminal.app/AppleScript here | `Platform/` is F7's (Owns); F8 wires it. |
| Account ids are new UUID strings | Ids from email | Ids name folders; F2 accepts them (case-insensitive compare). |
| A cancelled, refused or failed add leaves its profile folder | Deleting it | Deleting a profile is an approval gate (constitution, Workflow). |
| Ticket (a): `KeychainClient.itemExists(service:account:)`, real query with no `kSecReturn…` key (status only); `ProfileCredentialLookup.existingService`; `ProfileManager.status` and `adopt` use it | Keeping `find` for the existence check | `find` returns the data, which brings up the Keychain prompt (F2 SEC-002). |
| Ticket (b): `ProfileManager.status(of:configDir:)` compares the signed-in login; Orca accounts by email (+ org) because Orca gives no account UUID | Storing account UUIDs on Orca accounts | B4.2: Orca-owned accounts keep Orca's metadata only. |
| Ticket (c): hidden (`removedInOrca`) accounts are skipped in the duplicate check, and one holding the same account UUID gives it up when the new account is saved | Refusing; deleting the hidden row | History is kept (SPEC §4d); the store's unique identity index would refuse the new row otherwise. |
| Each Code event's time is later than the newest stored event (+1 ms when the clock hasn't moved on) | Ordering by id as tie-break | The Activity log and the pending-push rule read "newest" by `at`; the store keeps milliseconds and ids are random, so a tie would pick an arbitrary event. |
| `KeychainClient.itemExists` has a default that reads the item; `SystemKeychainClient` overrides it without data | No default | F2's test-only `FailingKeychain` conforms with `readGenericPassword` only and its file is F2's. |
| Store-failure seam `failActiveStateSavesForTesting` on `CodeProvider` | A fault-injecting Vault | Vault is F1's; F4's OrcaSync uses the same seam. |

**Proposals not asked for:** None.

## Acceptance criteria

- **AC-001** K1.1: Given accounts in the store, when a switch names an unknown id, a hidden account, an account without a profile, an account whose folder is gone, or the origin `orca`, then it is refused with that reason and the pointer, the active state, the event log and Orca are untouched.
- **AC-002** K1.3, K1.5, K1.8, SPEC §10: Given no Orca, when Code switches A → B → System default → A, then after each switch the pointer names that account's config dir (empty for System default), the active state names it with the origin, one `ok` native event per switch chains from → to, and no Keychain item or `~/.claude` file was read or changed.
- **AC-003** K1.2, K1.4: Given Orca running, when switching to an Orca-owned account or System default, then `orca account select --agent claude --account <orca id|system> --json` runs before the pointer is written and the event is `via: orca`; a switch to a Switchboard-owned account runs no `orca account select`.
- **AC-004** K1.4: Given Orca running, when `orca account select` fails, then the switch fails with `backendFailed`, the pointer is unchanged, the previous active state is back, and one `failed` event carries the redacted error.
- **AC-005** K1.4 (the coordinator's "must not be applied twice"): Given Orca running and OrcaSync polling, when an OrcaSync read lands while the select runs and another after it, then neither reports `activeChanged` and the active state keeps the switch's origin.
- **AC-006** K1.3, K1.4, K1.9: When the pointer can't be written, the switch fails with `pointerFailed` and a `failed` event is logged; natively the active state is the previous one, through Orca it stays on Orca's target and the repair later writes the pointer; when the state can't be stored on a native switch, the pointer is put back to the previous account.
- **AC-007** K1.6, K1.7: Two switches started together run one after the other in call order, and each `outcomes()` stream gets one outcome per switch with the account, config dir, origin and result; an observer may start another switch.
- **AC-008** K2.1: The account list holds System default first even with other accounts; it is not removable, Orca-owned accounts are not removable, Switchboard-owned ones are; hidden accounts are not listed.
- **AC-009** K3: When Orca starts after a native switch to an Orca-owned account or System default, that account is selected in Orca once (a second reconcile selects nothing) and OrcaSync's next read reports no change; a failed push is tried again; a native switch to a Switchboard-owned account is not pushed; when Orca's selection is the newer one it is applied with `changedBy: orca`; Orca not running or an unreadable list changes nothing.
- **AC-010** K4: Starting an add creates the profile home with its shared links and opens the terminal step with that config dir; checking before sign-in keeps waiting; after sign-in the account is stored (owner `switchboard`) and the phase is `added`; a duplicate login is `refused` naming the existing account; cancelling ends in `cancelled`; a terminal failure ends in `failed`; in every case the folder stays.
- **AC-011** K5.1 (ticket a): A status check and an adoption ask the Keychain only whether an item exists and never read a secret; the real client's existence query asks for no data or attributes.
- **AC-012** K5.2 (ticket b): A profile signed in to another login than its stored account's is `needs_sign_in`, by account UUID and organisation for Switchboard accounts and by email for Orca accounts; `refreshStatus` stores the result.
- **AC-013** K5.3 (ticket c): A login whose Orca account was hidden (with or without an account UUID) is adopted natively without `duplicate`, and the hidden account keeps its id.
- **AC-014** K6.1, constitution II: After switches, an add and status checks with a seeded credentials item, no byte of the secret is in the database files or the logs.

## Acceptance tests

| AC | Test | Run |
|---|---|---|
| AC-001 | mac/SwitchboardTests/Providers/CodeSwitchTests.swift › CodeSwitchRefusalTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/CodeSwitchRefusalTests'` |
| AC-002 | mac/SwitchboardTests/Providers/CodeSwitchTests.swift › CodeSwitchNativeTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/CodeSwitchNativeTests'` |
| AC-003 | mac/SwitchboardTests/Providers/CodeSwitchOrcaTests.swift › CodeSwitchOrcaTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/CodeSwitchOrcaTests'` |
| AC-004 | mac/SwitchboardTests/Providers/CodeSwitchOrcaTests.swift › CodeSwitchOrcaFailureTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/CodeSwitchOrcaFailureTests'` |
| AC-005 | mac/SwitchboardTests/Providers/CodeSwitchOrcaTests.swift › CodeSwitchOrcaOnceTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/CodeSwitchOrcaOnceTests'` |
| AC-006 | mac/SwitchboardTests/Providers/CodeSwitchFailureTests.swift › CodeSwitchFailureTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/CodeSwitchFailureTests'` |
| AC-007 | mac/SwitchboardTests/Providers/CodeSwitchFailureTests.swift › CodeSwitchOrderTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/CodeSwitchOrderTests'` |
| AC-008 | mac/SwitchboardTests/Providers/CodeSwitchTests.swift › CodeAccountListTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/CodeAccountListTests'` |
| AC-009 | mac/SwitchboardTests/Providers/OrcaReconcileTests.swift › OrcaReconcileTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/OrcaReconcileTests'` |
| AC-010 | mac/SwitchboardTests/Providers/AddAccountFlowTests.swift › AddAccountFlowTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AddAccountFlowTests'` |
| AC-011 | mac/SwitchboardTests/Providers/ProfileTicketTests.swift › KeychainExistenceTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/KeychainExistenceTests'` |
| AC-012 | mac/SwitchboardTests/Providers/ProfileTicketTests.swift › ProfileLoginStatusTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/ProfileLoginStatusTests'` |
| AC-013 | mac/SwitchboardTests/Providers/ProfileTicketTests.swift › HiddenOrcaReAddTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/HiddenOrcaReAddTests'` |
| AC-014 | mac/SwitchboardTests/Providers/CodeProviderSecretTests.swift › CodeProviderSecretTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/CodeProviderSecretTests'` |

## Definition of Done

- [x] Finished items are ticked in docs/01-plan.md — n/a: the coordinator records it at merge (Worker rule 4)
- [x] Decisions are logged in docs/log.md — n/a: the coordinator records it at merge (Worker rule 4); every decision is in ## Decisions above and in ## Review
- [x] Behaviour changes land in contract/ first — contract/code-provider.md (K1–K6) written before the code and updated before every review fix

## Must never break

- A switch never writes, copies, refreshes or deletes a Claude token, Keychain item or `~/.claude` file (constitution I).
- A failed Orca select never moves the pointer (B3.2).
- A switch made through Orca is applied once: OrcaSync never reports it as Orca's own change.
- The pointer and the active state never stay disagreeing after a failed switch.
- Tests never touch the real home, Keychain, Orca or Claude data: temp home, fake Keychain, fake `orca`.
- No secret reaches the store or a log (constitution II).
- The add flow never deletes a folder or a Keychain item.

## Failure modes

- Concurrent use: two switches, or a switch and a reconcile, at once → AC-007 (queue); OrcaSync polling during a switch → AC-005.
- Crash or failure mid-switch: Orca select fails → AC-004; pointer write fails → AC-006; state write fails → AC-006. A kill between the state write and the select (Orca path) leaves the state naming the target while the pointer still names the old account; the repair on launch and at every queued step (K1.9) makes the pointer follow the state (tested with the split state set up directly).
- Untrusted input: an account id from the UI reaches only Vault lookups; the Orca id passed to `orca` is checked as a UUID by F4 (B3.2); the config dir written to the pointer comes from the store and passes C4.2 → AC-001, AC-003.
- Persisted data: no schema change; rows use F1's schema. The pending-push rule reads existing events, so the previous app version reads the same rows.
- Keychain prompt on status checks → AC-011.

## Out of scope

- The real "open a terminal" step (Terminal.app/iTerm2 via AppleScript): `Platform/`, F7/F8.
- Applying *On switch* to running sessions and the "Reload VS Code" notice: F7/F8, as observers of K1.7.
- Calling `reconcileWithOrca` on Orca launch/quit and starting OrcaSync polling: F8's composition root.
- Reading the plan (`subscriptionType`) from the credentials item: needs the secret (held S1); Orca's `planType` covers Orca accounts.
- Removing an account or its profile folder (approval gate).
- Claude Desktop switching (Phase 2).

## Review

- **Recommended and chosen:** security and code. Security because Risk is high (the Keychain existence query, ids reaching the pointer and the `orca` argv) and the diff touches `areas.sensitive` (`Providers/`, `Profiles/`, `Core/Keychain.swift`); code because the track is L, Risk is high and Public Surface is not none. Chosen by the trigger table (L, self-chosen, unattended run).
- **Verdicts:**
  - security (`sdlc:code-reviewer`, opus) → `.sdlc/.work/findings/2026-11-29-l-code-provider/security-r1.md` → PASS. SEC-001 (medium: the existence query didn't forbid user interaction) and SEC-003 (low: an account with no UUID and no email was `ok`) were fixed test-first, and SEC-004 (low: the sign-in command's quoting) was added to K4.2. SEC-002 is a ticket.
  - code (`sdlc:code-reviewer`, opus, full depth each round):
    - `code-reviewer-r1.md` → FAIL — K3-PEND, K3-LIST, K1.4-RACE, STATE-SPLIT, NOTIFY-ORDER, PRECHECK-ERR.
    - `code-reviewer-r2.md` → FAIL — R2-REPAIR-DIRECTION. R2-REPAIR-SILENT, R2-HIDDEN-ACTIVE and R2-REFUSAL-WRITES were fixed too.
    - `code-reviewer-r3.md` → FAIL — R3-OWED-POINTBACK. R3-OWED-STALE and R3-REPAIR-LOGSPAM were fixed by the same rule.
    - `code-reviewer-r4.md` → PASS. Its low bug R4-LOGONCE-NEVER-CLEARED and its two fix-in-passing items (review ids in test doc comments, a contract line wrap) were fixed test-first and closed by `verify.py`.
    - No finding was waived.
- **Fixed (high, and bugs of lower severity):**
  - K3-PEND: a pending switch that Orca already had was never marked delivered. It is now logged as a push event (`ProviderReviewR1Tests`).
  - K3-LIST: reconcile skipped Orca's account list on its push paths. It now applies the accounts first with the selection set to unknown, and an account Orca no longer lists isn't pushed (`ProviderReviewR1Tests`). R2-HIDDEN-ACTIVE: such an active account now follows Orca's selection (`ProviderReviewR2Tests`).
  - K1.4-RACE: putting the previous state back after a pointer failure left OrcaSync stuck on a stale selection. Now the state stays on Orca's target and the repair writes the pointer (`CodeSwitchFailureTests`, `ProviderReviewR1Tests`).
  - STATE-SPLIT, R2-REPAIR-DIRECTION, R3-OWED-POINTBACK and R3-OWED-STALE are one class: the pointer and the state could stay disagreeing, or the pointer could follow a failed switch. The fix has three parts: one owner (Orca syncs go through `CodeProvider.syncOrca`/`pollOrca` in its queue); a repair at the start of every queued step (pointer follows state); and an owed rollback that must be stored before any step may write (`ProviderReviewR1Tests`, `ProviderReviewR2Tests`, `ProviderReviewR3Tests`).
  - NOTIFY-ORDER: observers could get outcomes out of order. Outcomes now go through `outcomes()` AsyncStreams yielded inside the queue (`ProviderReviewR1Tests`). R2-REPAIR-SILENT: a repair that moves the pointer publishes an outcome too (`ProviderReviewR2Tests`).
  - PRECHECK-ERR: store read errors are now `storeFailed` refusals (`ProviderReviewR1Tests`).
  - SEC-001: the query now uses `LAContext.interactionNotAllowed`. SEC-003: an account with nothing to compare fails closed (`ProviderReviewR1Tests`).
  - R3-REPAIR-LOGSPAM and R4-LOGONCE-NEVER-CLEARED: repair errors are logged once per problem and can be logged again after a success (`ProviderReviewR3Tests`).
- **Tickets:**
  - SHARED-OWNER / R2-OWNER-GAPS:
    - `OrcaSync.poll`/`trigger`/`sync` are still public ways around the provider's queue. F8 must poll through `CodeProvider.pollOrca` (or `OrcaSync` should become internal to it, which is F4's file).
    - Each poll holds the queue for up to about 10 s while Orca hangs.
    - Neither a moved active home nor reconcile's first apply publishes an outcome.
  - PENDING-WINDOW: the pending-push rule reads the newest 50 events. It needs a Vault query for the newest successful Code event (an F1 helper).
  - NOTPUSHABLE-STICKY: after a native switch to a Switchboard-owned account, a change made in Orca while Switchboard was off isn't applied. This is a SPEC decision.
  - ADOPT-NO-TXN: hidden rows give up their account UUID before the new account is saved. This needs a Vault transaction (F1).
  - SEC-002 / SECRET-FALLBACK: the default `itemExists` reads the secret. Remove it once F2's test `FailingKeychain` implements `itemExists`. `ProfileCredentialLookup.find` now has only test callers.
  - DUP-LOGIC: the queue, pointer-back and selection-apply logic is shared in spirit with `OrcaSync`.
  - ADD-CANCEL: `cancel()` during an adoption changes nothing (K4.4 documents it).
  - R3-OWED-VOLATILE: an owed rollback is kept in memory only, the same as the documented kill window.
  - R4-RECONCILE-READFAILED-WINDOW: F8 should retry `reconcileWithOrca` when it returns `.readFailed`.
- **Drift and manual checks:** every `## Deviations` line in the state file:
  - the new `contract/code-provider.md`;
  - edits to `ProfileManager.swift` and `Fakes.swift` beyond the two files ticket (a) names;
  - the default `itemExists`;
  - lint-only and fix-round test changes, each re-proven red at Base;
  - new test files per review round;
  - repair and Orca sync moved into `CodeProviderOrca.swift`.

  `## Decisions`, AC-006 and AC-007 changed after Review started (trust-anchor notice; unattended, so for Tam to accept). There are no `manual` ACs.
- **Security:** no secret is in the diff (test credentials are built at run time). The existence query returns no data and forbids interaction **[verify S1]**. Orca errors are redacted before they reach events or logs. No new dependency (LocalAuthentication is an Apple framework), so no dependency audit was needed.
- **Lessons filed:** none in `knowledge/` or `docs/sdlc/recurring-defects.md` (shared files outside F6's Owns). Proposed to the coordinator, as a recurring-defect line: "A rollback that only logs when its own write fails leaves the pointer and the state disagreeing, and a later repair then follows the failed switch. Keep the owed rollback and stop every step until it is stored. High."
