# Orca backend and sync (F4)

## Why

**Request (verbatim):** Build feature F4 (Orca backend and sync) of the Switchboard project, unattended, in this worktree (branch based on integration/phase-1). […] Deliverable: feature F4 exactly as its row and note describe, run as one sdlc change per Worker rule 1, ending in a commit on this worktree's branch with a clean working tree. […] Build only from contract/orca.md and its fixtures; tests run a fake orca executable and never the real one. (The dispatched brief said "F1" in its body; the coordinator corrected it to F4.)

The spec is `docs/04-implementation-plan.md` §3 (F4 row, Feature note, §4a notes from F0 and F1) with `docs/SPEC.md` §4c, §4d, §5 and `docs/03-playbook.md` "Orca". The rules are written as `contract/backends.md` B1–B5; the Orca shapes are `contract/orca.md`. F4 decides whether Orca is there, switches Orca-owned accounts through Orca's CLI, mirrors Orca's accounts, active selection and usage into the Vault, and gives tests a fake `orca` executable. F6 (switching) and F8 (UI) build on it.

**The user's words:** None asked (unattended run, Worker rule 2).

## Decisions

| Decision | Ruled out | Why |
|---|---|---|
| The RPC path (`accounts.subscribe`, `accounts.selectClaude`) is not built: a version gate returns "off" for every version and the change signal is always `polling` | Building an RPC client from `docs/orca-learnings.md` | `contract/orca.md` §5 and §8.2 leave framing, auth and message shapes unobserved, and auth needs `authToken` from `orca-runtime.json`, a secret this run may not read (plan §1). The CLI is the stable surface anyway (CLAUDE.md). |
| A timeout on every `orca` call, by a first-wins race in `OrcaCLI` plus a `TerminatingProcessRunner` in `Backends/` that sends SIGTERM when cancelled | Editing `Core/ProcessRunner.swift` | F1's ticket M8 asks for it where `orca` is called; `Core/` is F1's (Worker rule 4). The race returns at the timeout even if a grandchild keeps the pipe open. Ticket: move it into Core. |
| Minimum supported Orca version 1.4.281 | No minimum; any version | It is the only version observed (`contract/orca.md` §1); an older one has unknown shapes, so it falls back to native. **[verify S10]** |
| System default switches through Orca too (`--account system`) while Orca runs | Only Orca-owned accounts through Orca | Otherwise Orca keeps its account selected and the next sync would switch Switchboard back. |
| The first list read after `OrcaSync` starts is a baseline; only later changes in Orca move the pointer | Orca's selection always wins on first read | Orca gives no time of its last selection, so on first read Switchboard can't tell whose change is newer; the plan gives that reconciliation to F6 ("latest-change-wins push to Orca when it starts"). Later differences are Orca's live changes, which win (playbook). |
| Orca accounts get a new UUID as Switchboard id, label = email, `shareHistory: false` on their profile | Reusing Orca's id as the row id | `id` is Switchboard's; `orca_account_id` holds Orca's. Orca has no label field. Orca manages its profile homes, so Switchboard claims no shared links. |
| A list that doesn't fully parse applies nothing | Applying the accounts that parsed | A partial read would hide good accounts as "removed in Orca" (fail safe, constitution IV). |
| Usage of System default is taken from Orca's `claude` block when its provenance is `system` | Orca usage for Orca-owned accounts only | Same source and same data; it saves endpoint polling (SPEC §10 "mostly without endpoint polling"). |
| `stale-token` → usage `unknown` with no numbers; other `error` → `stale` with Orca's numbers | Marking the profile `needs_sign_in`; keeping numbers on `stale-token` | F0's note and `contract/orca.md` §3: stale-token is not proof of sign-out; "unknown" is the contract's word for it. The last fresh reading stays in history. |
| The Orca usage source is a function from the account list to `UsageSnapshot`s; wiring it into F3's source protocol is F3/F6's | Defining a `UsageSource` protocol here | F3 owns that protocol and isn't merged; `UsageSource` is already the Vault's enum name. |
| Rules go in a new `contract/backends.md` | Adding a section to `contract/provider-behaviour.md` | That file is F1's (Worker rule 4); a new file is mine in spirit. |
| Tests use a real fake `orca` shell script (`mac/SwitchboardTests/Support/fake-orca`) copied into each temp home, answering from fixture files beside it | Only `FakeProcessRunner` | The timeout and SIGTERM behaviour and the argv handling can only be proven with a real process; the copy sits in the temp home, never `/Applications`. |

**Proposals not asked for:** None.

## Acceptance criteria

- **AC-001** B1.1, B1.2: Given the setting off → `off`; no executable `orca` at the known places → `notInstalled`; `orca status --json` from the fixture (running, reachable, 1.4.281) → `running` with version 1.4.281 and change signal `polling`.
- **AC-002** B1.3, `contract/orca.md` §7: Given `orca status` that exits non-zero, returns an error envelope, prints non-JSON, misses or mistypes a field, says the app isn't running or the runtime is unreachable, or reports a version that is older than 1.4.281 or unparsable → `installedNotRunning`, never `running`.
- **AC-003** B2.1: Given an `orca` that never answers, a call fails with `timedOut` within the timeout plus a margin, and the hung process is sent SIGTERM; a resolver call on it gives `installedNotRunning`.
- **AC-004** B1.4, B3.1: Given Orca running, `backend(for:)` gives the Orca backend for an Orca-owned account and System default, and the native backend for a Switchboard-owned account; given Orca not running, the native backend for all; each call re-runs `orca status`.
- **AC-005** B2.2, B3.2: Given an Orca-owned account, select runs exactly `orca account select --agent claude --account <orca id> --json` (`system` for System default) and succeeds only on exit 0 with `ok: true`; an error envelope, a non-zero exit, non-JSON output or a timeout throws; an id that isn't a UUID, or a Switchboard-owned account, is refused without running `orca`.
- **AC-006** B4.1: Given `account-list.json`, the parsed list has both accounts with their ids, emails, organisations and homes, and System default selected; given a list missing `result.claude`, with a mistyped field or with a relative or multi-line `home`, it is unparsable and a sync applies nothing.
- **AC-007** B4.2, B4.3: Given the fixture list and an empty Vault, a sync adds both accounts as Orca-owned with label = email and a profile at their `home`, beside System default; a later list with a changed email, organisation and home updates them; an account gone from the list is hidden with its history and shown again when it returns; a sync with no change writes nothing and reports no change.
- **AC-008** B4.4: Given a first read selecting an Orca account, nothing changes (baseline); given a later read selecting another account (or System default), the pointer holds that account's home (or is empty) and the active Code state is that account with `changedBy: orca`, reported as `activeChanged`; an unknown active id, or a pointer that can't be written, changes neither the pointer nor the active state; an Orca selection equal to Switchboard's active account writes nothing.
- **AC-009** B4.5, B5.1–B5.4: Given `account-list.json`, the usage source yields System default from the `claude` block (provenance `system`) and each Orca account from its inactive block: `session` → 5-hour, `weekly` → 7-day, `fableWeekly` → scoped weekly, null windows unknown, ms times converted, `ok` → fresh, `error` → stale with numbers, `stale-token` → unknown with no numbers and the profile not marked `needs_sign_in`, `planType` → plan; a block whose provenance names another account, a duplicated block, or a percentage out of range is not used; a second sync with the same `updatedAt` stores no second snapshot.
- **AC-010** B4.6: Given five triggers within 2 s, `orca account list` runs once; the polling loop reads the list every `orcaPollSec` seconds; the RPC gate is off for every version, including 1.4.281 and a far newer one.
- **AC-011** B2.3, constitution II: Given an `orca-runtime.json` with an `authToken` in the temp home and an `orca` whose error message carries a token, after resolve, list, select and sync the token appears in no log line and not in the database file; the only `orca` commands ever run are `status`, `account list` and `account select`, and no file under `mac/SwitchboardShared/Backends` names `orca-runtime.json`, `authToken`, `account add` or `account rm`.

## Acceptance tests

| AC | Test | Run |
|---|---|---|
| AC-001 | mac/SwitchboardTests/Backends/BackendResolverTests.swift › BackendResolverTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/BackendResolverTests'` |
| AC-002 | mac/SwitchboardTests/Backends/BackendResolverTests.swift › BackendResolverTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/BackendResolverTests'` |
| AC-003 | mac/SwitchboardTests/Backends/OrcaCLITimeoutTests.swift › OrcaCLITimeoutTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/OrcaCLITimeoutTests'` |
| AC-004 | mac/SwitchboardTests/Backends/BackendResolverTests.swift › BackendResolverTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/BackendResolverTests'` |
| AC-005 | mac/SwitchboardTests/Backends/OrcaBackendSelectTests.swift › OrcaBackendSelectTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/OrcaBackendSelectTests'` |
| AC-006 | mac/SwitchboardTests/Backends/OrcaAccountListTests.swift › OrcaAccountListTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/OrcaAccountListTests'` |
| AC-007 | mac/SwitchboardTests/Backends/OrcaSyncAccountTests.swift › OrcaSyncAccountTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/OrcaSyncAccountTests'` |
| AC-008 | mac/SwitchboardTests/Backends/OrcaSyncActiveTests.swift › OrcaSyncActiveTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/OrcaSyncActiveTests'` |
| AC-009 | mac/SwitchboardTests/Backends/OrcaUsageTests.swift › OrcaUsageTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/OrcaUsageTests'` |
| AC-010 | mac/SwitchboardTests/Backends/OrcaSyncScheduleTests.swift › OrcaSyncScheduleTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/OrcaSyncScheduleTests'` |
| AC-011 | mac/SwitchboardTests/Backends/OrcaSecretTests.swift › OrcaSecretTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/OrcaSecretTests'` |

## Definition of Done

- [x] Finished items are ticked in docs/01-plan.md — n/a: the coordinator records it at merge (Worker rule 4)
- [x] Decisions are logged in docs/log.md — n/a: the coordinator records it at merge (Worker rule 4); every decision is in ## Decisions above and in ## Review
- [x] Behaviour changes land in contract/ first — contract/backends.md (B1–B5) written before the code and updated with every review fix

## Must never break

- No test runs the real `orca`, reads Orca's data or the real home: the executable is the fake script inside a temp home, and resolver candidates in tests point only there.
- Switchboard never writes Orca's data except through `orca account select`, never runs `account add`/`rm`, and never reads `orca-runtime.json`.
- A failed or unparsable Orca read never hides, removes or changes an account, and never moves the pointer.
- No token from Orca's output reaches a log or the database.
- A hung `orca` never blocks a switch or a sync past the timeout, and is never sent SIGKILL.
- Orca-owned accounts keep metadata and profile path only; no token or credential is copied.

## Failure modes

- Orca installed but not running, CLI hangs → AC-002, AC-003 (timeout → `installedNotRunning`).
- Orca changes its CLI output (missing or mistyped field, new version) → AC-002, AC-006 (unparsable → nothing applied; unknown version → native).
- Untrusted input reaching a process: an Orca account id is passed as one argv element (no shell) and must parse as a UUID, so it can't be read as a flag → AC-005.
- Untrusted input reaching a file path: `home` from Orca is written to the pointer only when absolute and single-line (Pointer C4.2 refuses the rest) → AC-006, AC-008.
- Pointer write fails mid-sync → AC-008 (active state unchanged, retried next poll).
- Concurrent use: `OrcaSync` is an actor; debounced triggers coalesce (AC-010); one app process owns the Vault (F1).
- Persisted data: no schema change; rows written use F1's schema as is. Rollback = previous app version reads the same rows.
- Same login in Orca and as System default → two rows, never merged by email (AC-007).

## Out of scope

- The RPC client and the socket (Decisions, **[verify S10]**).
- Switching itself (pointer write, `SwitchEvent`, *On switch*, latest-change-wins push to Orca on start): F6.
- Wiring the Orca usage source into F3's source order and skipping endpoint polling for Orca-covered accounts: F3/F6.
- Notifications, menu bar and widget refresh on `activeChanged`: F8.
- Watching Orca launch/quit (`NSWorkspace`) to call `resolve`: F8's composition root.
- WSL fields (Windows, Phase 5).

## Review

- **Recommended and chosen:** security and code. Security because Risk is high (Orca's `authToken`, untrusted Orca output reaching argv and the pointer path) and the diff touches `areas.sensitive` (`Backends/`); code because the track is L, Risk is high and Public Surface is not none. Chosen by the trigger table (L, self-chosen, unattended run).
- **Verdicts:**
  - security → `.sdlc/.work/findings/2026-11-29-l-orca-backend/security-r1.md` → PASS (mediums S-01, S-02 and lows S-03, S-05 then fixed test-first; S-04 ticket).
  - code-reviewer → `code-reviewer-r1.md` → FAIL — H1, H2, M1; `code-reviewer-r2.md` → PASS (all round-1 findings gone; mediums N1, N2 and lows N3–N6 then fixed test-first); `code-reviewer-r3.md` → PASS (a closing check run because round 2's fixes rewrote the process runner; R3-3, R3-4 fixed test-first, R3-1 dropped as unconfirmed, R3-2 ticket). No finding was waived.
- **Fixed (high and bug findings):**
  - H1 re-entrant `OrcaSync` (two syncs interleaved and added an Orca account twice) → every read and its apply run through one queue, in call order (`OrcaSyncReviewTests` concurrent applies and trigger during polling; `OrcaRound2Tests` slow-read-then-fast-read for N1).
  - H2 an absent selection key read as System default → `OrcaSelection` with `unknown`; only an explicit `null` is System default; unknown changes nothing and is no baseline (`OrcaSyncReviewTests`).
  - M1 / N3 / R3-3 pointer and active state out of step → only both writes count as applied; a failed state save puts the pointer back to the stored active account, read afresh; a moved active home's pointer write is retried (`OrcaSyncReviewTests`, `OrcaRound2Tests`).
  - M2 = S-01 / N2 / N4 stuck `orca` calls piling up → a per-executable gate refuses a new call while a call that was given up on (timed out or cancelled) still runs; the runner reads with readability handlers and ends 1 s after `orca` exits even if something it started holds the pipe (`OrcaRound2Tests`, `OrcaRound3Tests`).
  - M3 = S-02 Orca's raw error text in `OrcaError` and `OrcaState` → redacted where the error is made, the unsupported-version text too (`OrcaCLIReviewTests`).
  - S-03 / R3-4 home spellings → homes with `.`/`..` segments refused, repeated and trailing slashes removed, `systemDefaultHome` spelled the same way; N6 an account in the System default's folder is skipped (`OrcaSyncReviewTests`, `OrcaRound2Tests`, `OrcaRound3Tests`).
  - L2 / N5 log lines repeating every poll → logged once per problem; L3 the pointer follows a moved active home; L4 a cancelled check keeps the last state; S-05 a test left a 30 s stray process (now 3 s).
  - R3-1 (unconfirmed: closing the read ends during a running handler could crash) → its probe (150 grace endings with a writer still writing) passed on the code as it was, so it was dropped; the probe stays as a regression guard.
- **Tickets:** L1 an account and its profile are two Vault writes (no transaction API in F1's Vault); S-04 the real `authToken` shape is unknown, so add it to S10's checks to be sure redaction covers it; R3-2 cancelling `sync`/`poll` no longer stops a queued read's apply (no caller cancels yet; F8 should skip the apply when cancelled); N7 the stuck-call gate is process-wide, keyed by executable path; `TerminatingProcessRunner` belongs in Core (F1 ticket M8); a Switchboard-owned profile has no way to be in the System default's folder check when Orca omits `systemDefaultHome`; the internal `failActiveStateSavesForTesting` seam stays in `OrcaSync` (like F1's step hook).
- **Drift and manual checks:** every Deviations line in the state file: the new `contract/backends.md` instead of editing F1's `provider-behaviour.md`; `TerminatingProcessRunner` in `Backends/`; the brief's F1/F4 slip; lint-only test edits re-proven red at Base; the S-05 test change re-proven red at Base; new test files per round; `OrcaSelection` added to the Public Surface; the round-1 stuck-call test replaced by two round-2 tests after N2 changed that behaviour on purpose; usage code moved to `OrcaSyncUsage.swift`. No `manual` ACs.
- **Security:** no secrets in the diff (test tokens are built at run time); `orca-runtime.json` and `authToken` are never read (source scan in `OrcaSecretTests`); only SIGTERM is ever sent; no new dependency, so no dependency audit was needed.
- **Lessons filed:** none in `knowledge/` or `docs/sdlc/recurring-defects.md` (outside F4's owned paths). Proposed for the coordinator, as recurring-defect lines: "An actor method with an `await` between reading state and writing it interleaves with a second call (re-entrancy) and duplicates rows; queue the whole read-modify-write. High." and "A decoder that maps an absent JSON key and an explicit `null` to the same optional reads a missing field as a default (System default) and acts on it. High."
