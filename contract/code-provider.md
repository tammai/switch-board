# Code provider (contract)

Numbered, testable rules for switching Claude Code accounts, reconciling with Orca when it starts, and adding an
account. This file continues `contract/provider-behaviour.md` (C1–C5), `contract/profiles.md` (P1–P5) and
`contract/backends.md` (B1–B5), in the same format. Sources: `docs/SPEC.md` §4, §4c, §4d; `docs/03-playbook.md`
"Switching Claude Code" and "Orca"; `docs/schema.md` (ActiveState, SwitchEvent). Each rule names its test
(`mac/SwitchboardTests/Providers/<File>` › suite).

## K1 Switching (`CodeProvider.switchTo`)
- **K1.1** A switch names an account id and an origin: `switchboard` (popover), `widget` or `shortcut`. After the
  repair K1.9 and before any of the switch runs, it is refused (nothing of the switch is written, Orca is not called
  and no event is logged) when the origin is
  `orca` (`invalidOrigin`: Orca's own changes arrive through `OrcaSync`, B4.4), the id is unknown (`unknownAccount`),
  the account is hidden because it was removed in Orca (`removedInOrca`), a non-System account has no CodeProfile
  (`noProfile`), its config dir is not a folder (`profileMissing`, playbook "Profile folder missing"), or the store
  can't be read for these checks or for the active account, or a rollback is still owed (K1.9)
  (`storeFailed`). System default needs no profile: its
  pointer is empty. → `CodeSwitchTests`
- **K1.2** The backend is `BackendResolver.backend(for:useOrca:)` after a fresh check, with the setting *Use Orca
  when available* (B1.4, B3.1): Orca when it runs and the account is Orca-owned or System default; native otherwise.
  → `CodeSwitchOrcaTests`
- **K1.3** Native: the pointer is written (C4.1), then the active Code state (`account`, `since` = now,
  `changedBy` = the origin). If the pointer can't be written, nothing is stored (`pointerFailed`). If the state can't
  be stored, the pointer is put back to the stored active account (System default when none is stored) and the
  switch fails (`storeFailed`). → `CodeSwitchTests`, `CodeSwitchFailureTests`
- **K1.4** Orca: the active state is stored first, then `orca account select` runs (B3.2), then the pointer is
  written. Storing first means an `OrcaSync` read that lands after Orca's selection changed finds that account
  already active and applies nothing, so a switch made through Orca is applied once (B4.4). If the select fails, the
  previous active state is put back (System default when none was stored), the pointer is not touched, and the
  switch fails with Orca's error, redacted (`backendFailed`). If the pointer can't be written after Orca accepted,
  the switch fails (`pointerFailed`) but the stored state stays on the target, where Orca now is too, and the pointer
  is written by the repair K1.9. → `CodeSwitchOrcaTests`, `CodeSwitchFailureTests`, `ProviderReviewR1Tests`
- **K1.5** Every switch that passed K1.1 appends exactly one `SwitchEvent`: surface `code`, `via` native or orca,
  `fromAccountId` = the active account before (nil when none was stored), `toAccountId`, `result` `ok` or `failed`,
  `restarted` 0 and `keptRunning` 0 (*On switch* is applied by its observer, F7), and on failure the error, stored
  redacted (C1.2). → `CodeSwitchTests`, `CodeSwitchFailureTests`
- **K1.6** Switches, reconciles (K3), Orca syncs and pointer repairs run one at a time, in call order; one that is
  waiting starts only when the one before it has finished. The app reads Orca only through
  `CodeProvider.syncOrca`/`pollOrca` (which run `OrcaSync` inside this queue), so the pointer and the active state
  have one owner. This is enforced: the first provider to run an `OrcaSync` claims it, and its Orca reads can't then
  be made around the queue (B4.7); a second provider's sync and reconcile do nothing (reconcile → `unchanged`).
  → `CodeSwitchFailureTests`, `ProviderReviewR1Tests`, `Wiring/TicketTests` › OrcaSyncOwnerTests
- **K1.7** After every switch that passed K1.1, and after every Orca selection a reconcile or an Orca sync applies,
  every `outcomes()` stream gets one outcome: the account, its config dir (nil = System default), the origin and
  whether it succeeded, in the order the steps ran. Each stream is read by its own task, so an observer may start
  another switch. The UI, the widget, *On switch* (F7) and the VS Code environment integration (F5's
  `VSCodeEnvIntegration.apply`, on a successful outcome) subscribe here (F8 wires them).
  → `CodeSwitchFailureTests`, `OrcaReconcileTests`, `ProviderReviewR1Tests`
- **K1.8** A switch reads no Keychain item and writes only the pointer and the Vault: never a Claude token, a
  Keychain item, `~/.claude` or Orca's data (except through `orca account select`). → `CodeSwitchTests`

- **K1.9** Repair: at the start of every queued step and on `repairPointer()` (on launch), when the pointer doesn't
  name the stored active account's config dir (empty for System default; invalid content counts as different), it is
  rewritten, and the streams of K1.7 get an outcome for that account (its origin as stored). An active account that
  is hidden or has no usable profile folder leaves the pointer as it is (logged once). A rollback of the active state
  that couldn't be stored (K1.3, K1.4) is stored first; while it still can't be, every queued step stops before it
  writes anything (a switch is refused with `storeFailed` and logs no event, a reconcile is `readFailed`, an Orca
  sync reads nothing), so the pointer never follows a switch that failed and no newer change is overwritten by the
  old rollback. → `ProviderReviewR1Tests`, `ProviderReviewR2Tests`

- **K1.10** `triggerOrcaSync(sync:)` asks for one Orca sync soon: it waits `OrcaSync.defaultDebounceSeconds` (2 s)
  on the provider's clock, then runs one `syncOrca` in the queue (K1.6). Triggers inside that wait join the pending
  one; a trigger after the wait has ended starts a new one. It works after the claim (B4.7), unlike
  `OrcaSync.trigger`, and reads nothing when Orca doesn't run. → `App/AppOrcaTests` › TriggerOrcaSyncTests

## K2 System default
- **K2.1** The account list always holds System default, first, and it is never removable. Orca-owned accounts are
  not removable from Switchboard either (removing them happens in Orca); only Switchboard-owned ones are. Hidden
  accounts are not listed. → `CodeSwitchTests`

## K3 Latest change wins when Orca starts (`CodeProvider.reconcileWithOrca`)
- **K3.1** Called when Orca is seen running (on launch and when Orca launches), before polling starts. It re-checks
  Orca; not running → nothing happens. It reads `orca account list --json` and first hands `OrcaSync.apply` its
  accounts with the selection set to unknown, so accounts are listed, hidden and moved (B4.2, B4.3) on every path but
  no baseline is taken from a selection a push may replace. A failed read changes nothing.
  → `OrcaReconcileTests`
- **K3.2** Switchboard's change is the newer one when the active Code state was not set by Orca and the newest
  successful Code `SwitchEvent` (one store query, however many other events came after it) is a native switch to the
  active account (Orca didn't get it). Then, when the active account is System default or an Orca-owned account still listed by Orca, it is selected in Orca (unless Orca
  already has it) and an event (`via` orca, from = to = the active account) records the delivery, so it is not
  pushed again and a later change in Orca wins; the list is then read again and handed to `OrcaSync` as its baseline.
  A failed push is logged as a failed event and tried again at the next reconcile. A Switchboard-owned active
  account can't be selected in Orca: nothing is pushed and Orca's selection is left as it is. An Orca-owned active
  account that Orca no longer lists isn't pushed; K3.3 follows Orca's selection instead. → `OrcaReconcileTests`,
  `ProviderReviewR2Tests`, `Wiring/TicketTests` › PendingPushWindowTests
- **K3.3** Otherwise Orca's selection is the newer one (Orca had Switchboard's last change, or made the last change
  itself, or nothing is stored yet). When it is known, names System default or a listed Orca account with a profile,
  and differs from the active account, the pointer is written and then the active state with `changedBy: orca`,
  as `OrcaSync` would (B4.4). An unknown selection, or an id that isn't a listed account, changes nothing.
  → `OrcaReconcileTests`

- **K3.4** `reconcileWithOrca(sync:pushPending:)` with `pushPending: false` (the app's reconcile when Orca is
  already running at launch) never calls `orca account select`: a change K3.2 would push is left pending and Orca's
  selection is not followed (as K3.2's Switchboard-owned case), so the next reconcile with `pushPending: true` (the
  app's, when it sees Orca start while it runs) still pushes it. Everything else is as K3.1–K3.3.
  → `App/AppOrcaTests` › AppOrcaTests, `App/LaunchSafetyTests`

## K4 Adding an account (`AddAccountFlow`)
- **K4.1** Phases: `idle` → `waitingForSignIn` → `added` | `refused` | `failed` | `cancelled`. `start` runs only in
  `idle` or a finished phase; in `waitingForSignIn` it changes nothing. → `AddAccountFlowTests`
- **K4.2** `start(label:)` takes a new account id, creates its managed profile home (P1), shares the user's setup
  into it with the *Share history* setting (P2), and asks the injected terminal step to open
  `CLAUDE_CONFIG_DIR=<home> claude` for the user to sign in; the step passes the path as data (quoted for the shell
  and for AppleScript), never as code. A folder or terminal failure ends in `failed`.
  → `AddAccountFlowTests`
- **K4.3** `check()` (while `waitingForSignIn`) reads the identity through the injected identity step. Not signed in
  or an unknown shape (Claude may be writing the file) → still `waitingForSignIn`. Signed in → the profile is adopted
  (P5.1) with the label (the email when the label is empty): `added` with the stored account. No credentials item yet
  → still waiting. A duplicate login → `refused(duplicate(existingAccountId))`, so the UI can offer to rename the
  existing account (playbook). Any other refusal → `failed`. → `AddAccountFlowTests`
- **K4.4** `cancel()` (while `waitingForSignIn` and no `check()` is adopting) → `cancelled`; during an adoption it
  changes nothing and the UI asks again. A cancelled, refused or failed flow stores no
  account and leaves the profile folder on disk: deleting a profile is an approval gate (constitution, Workflow).
  The flow never deletes a folder or a Keychain item. → `AddAccountFlowTests`

## K5 Profile checks (amend P4.4, P5.2 and P5.3)
- **K5.1** Whether a profile's credentials item exists is asked with a Keychain query that returns no data,
  attributes or reference and forbids user interaction (an `LAContext` with `interactionNotAllowed`): a locked
  Keychain fails with an error, which is reported, never shown as a prompt **[verify S1]**. Status checks and adoption use it and never read
  the secret. Every `KeychainClient` answers `itemExists` itself; the protocol has no default that reads the secret.
  → `ProfileTicketTests`, `Wiring/TicketTests` › KeychainExistsRequiredTests
- **K5.2** A status check for a stored account is `ok` only when the signed-in login is that account's: the same
  account UUID and organisation (no organisation counts as one value) when the account has an account UUID; else
  (an Orca-owned account: Orca gives no account UUID) the same email ignoring case, and the same organisation when the
  account has one. Another login is `needs_sign_in`, and so is an account with neither an account UUID nor an email. `CodeProvider.refreshStatus` stores the result with
  `lastVerifiedAt`; a Keychain error leaves the stored status as it was and is reported. System default is not
  checked (P4.4). → `ProfileTicketTests`
- **K5.3** An account hidden because it was removed in Orca never blocks adopting the same login as `duplicate`. If it
  holds the same account UUID and organisation, it gives up its account UUID when the new account is stored, so the
  store's identity rule (C1.4) admits the new account; its id and history stay. The release, the new account and its
  profile are one store transaction: a write refused part way stores none of them and the hidden account keeps its
  UUID. Only a row still hidden when the transaction runs gives its UUID up; one restored in Orca since it was read
  keeps it, and the adoption is refused (`duplicateAccount`). → `ProfileTicketTests`, `Wiring/TicketTests` ›
  AdoptTransactionTests, `Wiring/ReviewR1Tests` › AdoptTransactionRaceTests

## K6 No secrets
- **K6.1** After switches, an add and status checks with a seeded credentials item, no byte of the secret is in the
  database files or the log lines. → `CodeProviderSecretTests`
