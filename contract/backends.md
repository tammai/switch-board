# Backends (contract)

Numbered, testable rules for `BackendResolver`, `OrcaBackend`, `NativeBackend`, `OrcaSync` and the Orca usage source.
Shapes come from `contract/orca.md` only; its **[verify S10]** points stay unverified here and fail safe
(constitution IV). Source: `docs/SPEC.md` §4c, §4d, §5; `docs/03-playbook.md` "Orca". Each rule names its test
(`mac/SwitchboardTests/Backends/<File>` › suite). Core rules (store, redaction, pointer) are
`contract/provider-behaviour.md` C1–C5.

## B1 Backend state (`BackendResolver`)
- **B1.1** States: `off` (setting *Use Orca when available* is off), `notInstalled` (no executable `orca` at the
  known places: `/Applications/Orca.app/Contents/Resources/bin/orca`, then `~/Applications/…`), `installedNotRunning`
  (with the reason), `running` (version, change signal). → `BackendResolverTests`
- **B1.2** `running` only when `orca status --json` exits 0 with `ok: true`, `result.app.running` and
  `result.runtime.reachable` both `true`, and `result.runtime.appVersion` parses as dotted numbers at or above the
  minimum supported version. The minimum is **1.4.281**, the only version observed **[verify S10]**. → BackendResolverTests
- **B1.3** Anything else is `installedNotRunning`, never `running`: non-zero exit, `ok: false`, stdout that isn't the
  envelope, a missing or mistyped field, app not running or runtime unreachable, an unparsable or older version, or
  no answer within the timeout (5 s). → BackendResolverTests
- **B1.4** The state is re-checked on every `resolve` call; callers call it on launch, on Orca launch or quit, before
  every switch (`backend(for:)` always re-checks), and after Orca updates. → BackendResolverTests

## B2 Running `orca`
- **B2.1** Every `orca` call has a timeout (default 5 s). When it expires the call fails with `timedOut` and the
  process gets SIGTERM (never SIGKILL); the caller is not held by a child that keeps the output pipe open. A call
  ends when `orca` itself has exited and its output has ended, or 1 s after the exit if something it started keeps
  the pipe open. While a call the caller gave up on (timed out or cancelled) is still running, a new call to the same
  executable fails with `timedOut` at once without starting `orca`, so stuck processes can't pile up one per poll. A
  cancelled check leaves the last state as it was.
  → `OrcaCLITimeoutTests`, `OrcaCLIReviewTests`
- **B2.2** A call succeeds only when the exit status is 0 **and** the envelope says `ok: true`; an error envelope
  yields its `code` and `message`, redacted (C2.1) where the error is made, so whatever shows them shows no token;
  an unsupported version's text is redacted the same way. → `OrcaBackendSelectTests`, `OrcaCLIReviewTests`
- **B2.3** Switchboard runs only `orca status --json`, `orca account list --json` and
  `orca account select --agent claude --account <id|system> --json`; never `account add` or `account rm`, never
  the RPC socket, and never reads `orca-runtime.json` (it holds `authToken`). → `OrcaSecretTests`

## B3 Switching (`OrcaBackend`, `NativeBackend`)
- **B3.1** `backend(for:)` returns `OrcaBackend` when the state is `running` and the account is Orca-owned or System
  default (Orca must leave its own account too, or the next sync would switch back); otherwise `NativeBackend`,
  whose select does nothing (the pointer write is the whole switch). → BackendResolverTests
- **B3.2** `OrcaBackend.select` passes Orca's account id (never the email, which several accounts may share) or
  `system`. An id that isn't a UUID is refused without running `orca`; a Switchboard-owned account is refused. Any
  failure (B2.2, B1.3's cases on `select`) throws, so the caller doesn't write the pointer (`contract/orca.md` §7).
  The success output beyond the envelope is not read **[verify S10]**. → OrcaBackendSelectTests

## B4 Sync (`OrcaSync`, one-way Orca → Switchboard)
- **B4.1** The account list is read from `orca account list --json`. The whole list must parse (envelope,
  `result.claude.accounts[]` with string `id`, `email` and an absolute single-line `home` without `.` or `..`
  segments); otherwise nothing is applied (no account is hidden because of a bad read). A home is stored in one
  spelling: repeated and trailing slashes removed. → `OrcaAccountListTests`, `OrcaSyncReviewTests`
- **B4.2** A new Orca account is added with owner `orca`, its Orca id, email, organisation, label = email (Orca has
  no label), and a Claude Code profile at its `home` as given; nothing else is copied. An Orca account that is the
  same login as System default is still its own row. An account whose `home` is `systemDefaultHome`, or a home
  another profile already has, is not listed (logged once). → `OrcaSyncAccountTests`
- **B4.3** A changed email, organisation or `home` updates the row (the label follows the email only while it still
  equals the old email); an account missing from the list is hidden (`removedInOrca`, history kept) and shown again
  if it returns. A sync that finds no change writes nothing. → OrcaSyncAccountTests
- **B4.4** Active account: the host selection (`activeAccountIdsByRuntime.host` when that key is there, else
  `activeAccountId`; an explicit `null` = System default; neither key = unknown, which changes nothing and is no
  baseline). The first known selection after `OrcaSync` starts is the baseline and changes nothing (reconciling an
  older selection is the switch provider's latest-change-wins push). A later change that differs from Switchboard's
  active Code account writes the pointer (the account's `home`, or empty for System default) and then the active
  state with `changedBy: orca`, and reports `activeChanged`; only both writes together count as applied, so a failure
  of either is retried on the next read, and when the state can't be stored the pointer is put back to the stored
  account. An id that isn't a known Orca account changes nothing (logged once per id).
  When Orca moves the `home` of the active Code account, the pointer follows it (retried until it succeeds while that
  account stays active). Each read is queued with its apply and they run one at a time, in call order, so polling
  and triggers never overlap and a slow read is never applied after a newer one. → `OrcaSyncActiveTests`, `OrcaSyncReviewTests`
- **B4.5** No field marks an account as needing sign-in (`contract/orca.md` §3); `failureKind: "stale-token"` makes
  usage `unknown` and leaves the profile status alone **[verify S10]**. → `OrcaUsageTests`
- **B4.6** Change signal: the RPC `accounts.subscribe` path is off for every version until S10 verifies it, so the
  change signal is `polling`: `orca account list --json` every `orcaPollSec` (default 30 s). Triggers within 2 s are
  debounced into one read. → `OrcaSyncScheduleTests`
- **B4.7** Once a `CodeProvider` has run an `OrcaSync` (`syncOrca`, `pollOrca` or `reconcileWithOrca`), it owns that
  sync: `OrcaSync.sync(using:)` then throws `ownedByCodeProvider`, `trigger` and `poll` read nothing, each logged
  once, and another `CodeProvider` can't run it (contract K1.6). The first claim returns only after every sync
  already queued has applied, and drops a pending trigger. `apply(_:)` reads no Orca and stays open.
  → `Wiring/TicketTests` › OrcaSyncOwnerTests, `Wiring/ReviewR1Tests` › OrcaSyncClaimDrainTests

## B5 Orca usage source
- **B5.1** Usage comes only from the unfiltered `orca account list --json` → `result.rateLimits`. `claude` is matched
  by `usageMetadata.authProvenance` (`system` → System default, `profile:<id>` → that Orca account), never by
  position; each `inactiveClaudeAccounts[]` entry by `accountId`, refused when its `authProvenance` names another
  account. Two blocks for one account → neither is used. → OrcaUsageTests
- **B5.2** Mapping: `session` → 5-hour, `weekly` → 7-day, `fableWeekly` → scoped weekly (`model: "fable"`),
  `extraUsage` → extra usage when not `null`, `planType` → the account's plan. A `null` window or a percentage outside
  0–100 is unknown, not 0. Times are epoch seconds or milliseconds (above 10¹¹ = ms) or ISO 8601. `fetchedAt` is the
  block's `updatedAt`. → OrcaUsageTests
- **B5.3** Status: `ok` → fresh; `error` → stale with Orca's numbers; `error` with `failureKind: "stale-token"` →
  unknown with no numbers; any other value or an unparsable block → unknown with no numbers. → OrcaUsageTests
- **B5.4** A reading whose `updatedAt` and status equal the account's latest Orca snapshot is not stored again, nor
  an `unknown` reading when that latest snapshot is already `unknown`. An unparsable block has no `updatedAt`; its
  `fetchedAt` is the time of the read. → OrcaUsageTests
- **B5.5** The usage chain reads these stored readings through `OrcaUsageProvider` (contract U4.1); it never runs
  `orca` itself. → `Wiring/UsageWiringTests` › OrcaUsageProviderTests
