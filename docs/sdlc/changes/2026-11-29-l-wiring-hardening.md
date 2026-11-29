# Wiring and hardening (F10)

## Why

**Request (verbatim, abridged):** Build feature F10 (Wiring and hardening) of the Switchboard project, unattended, in this worktree (branch based on integration/phase-1). Important: the branch you start from does NOT build. `make test` fails with: Filename "StatusLineFeed.swift" used twice […]. Fixing that is item (1) of your feature, so the sdlc baseline for this change is a red build: record that as the first line of your state's Handoff, and do the red step for your acceptance tests only after the build compiles again (make the rename its own first task). […] Deliverable: feature F10 exactly as its row and note describe (items 1, 2 and 3), run as one sdlc change per Worker rule 1 […]. Never touch mac/SwitchboardShared/Sessions, mac/SwitchboardShared/Platform or their tests. Keep existing public behaviour and existing tests passing; a test you must change needs the flow's reason and a fresh red.

The spec is the F10 row and its Feature note in `docs/04-implementation-plan.md` §3 (items 1, 2 and 3), the tickets in the Review sections of `docs/sdlc/changes/2026-11-29-l-{usage,orca-backend,integrations,code-provider}.md`, and the contracts `contract/usage.md`, `integrations.md`, `backends.md`, `code-provider.md`, `profiles.md`. Features F3–F6 were built in parallel and met badly at three seams: the branch doesn't build, the usage sources aren't connected, and five cross-feature tickets stay open. F8's composition root needs all three closed before it can wire the app.

**The user's words:** None asked (unattended run, Worker rule 2).

## Decisions

| Decision | Ruled out | Why |
|---|---|---|
| The rename is its own first commit (`3903558`): F3's reader becomes `StatusLineUsageProvider` in `Usage/StatusLineUsageProvider.swift`; F5's `StatusLineFeed` keeps its name and file. A test-helper clash the merge also exposed (`jsonObject` in both test support files) is renamed on the Usage side (`usageJSONObject`). That commit is this feature's Base | Renaming F5's side; doing the rename inside the feature's diff | F5's `StatusLineFeed.feedFile` is already the public API F8 and the wrapper's tests use. A Base that builds is what the red step (and `red --at Base`) need. |
| One owner of the feed path and key: `StatusLineFeed.feedFile(configDirPath:root:)` (Integrations). The key is the first 16 hex characters of sha256 over the UTF-8 bytes of the config dir exactly as Claude ran with it, trailing slashes removed, **no other normalisation** (no NFC, no `.`/`..` resolution); empty/unset = `<home>/.claude`. The reader looks a target up through it, passing the account's config dir in its standardised spelling (`standardizedFileURL.path`), the spelling `Pointer.write` gives Claude and the one stored for Orca homes | Hashing the NFC, standardised path (F3's old rule); teaching the shell wrapper NFC | `/bin/sh` can't NFC-normalise, so the wrapper can only hash the bytes it got. Every `CLAUDE_CONFIG_DIR` Switchboard causes comes from the pointer (standardised by `Pointer.write`) or from Orca's `home`, which `OrcaSync` stores in the spelling Orca injects; standardising the target in the reader gives the same bytes. A path stored in decomposed form now keys on its decomposed bytes, which is what Claude saw. Because Foundation file URLs hand back decomposed text while Orca's `home` and `$HOME` reach Claude as they are, the reader looks the key up for the standardised path in its own, NFC and NFD forms and reads the first file there (found in Build: `URL(fileURLWithPath:)` decomposes a composed path). |
| The reader keeps its `configDir` check (standardised, NFC, both sides): a file whose `configDir` names another folder is ignored | Trusting the file name | Unchanged U2.3; a collision or misplaced file stays harmless. |
| The Orca usage source becomes a `UsageProvider` (`OrcaUsageProvider`, source `.orca`) that answers with the account's newest stored Orca reading from the Vault; `OrcaSync` stays the only thing that reads Orca and stores those readings (B5.4). `UsageMonitor` doesn't store an `.orca` reading again | A provider that runs `orca account list` itself | Reading Orca outside `CodeProvider`'s queue is exactly what K1.6 forbids, and a second reader would double the `orca` calls. A stale stored Orca reading goes stale by the chain's U4.2 rule, so the chain moves on to the feed and the endpoint. |
| `KeychainUsageTokenProvider` (Usage) gives the endpoint its token: System default reads the default item `Claude Code-credentials`; any other account reads its profile item through F2's `ProfileCredentialLookup.find` (every alias, never the default item); the item's JSON is parsed by F3's `UsageToken.claudeCredentials`. A Keychain error or an unparsable item gives no token (the reading is `unknown`). **[verify S1/S3]** | Re-implementing the naming in Usage; falling back to the default item | P4.4 and constitution I: a profile never falls back to the default item. Fail closed: no token → no request. |
| `Vault.adopt(account:profile:releasing:)` writes the hidden rows' UUID release, the new account and its profile in one transaction; `ProfileManager.adopt` uses it (ADOPT-NO-TXN) | Ordering the writes differently | Any write failing after the UUID release (a refused label, a storage error) left hidden rows without their UUID; one transaction makes it all or nothing. |
| `Vault.newestSucceededSwitch(surface:)` answers the pending-push rule (K3.2) with one query instead of reading the newest 50 events (PENDING-WINDOW) | A larger window | Any window can be outrun by failed or Desktop events. |
| `URLSessionHTTPClient` never follows a redirect (a 3xx comes back as the response), gains `init(configuration:delegate:)`, and invalidates its session when released; `ProxyHTTPClient` becomes a namespace that builds the proxy configuration and returns a `URLSessionHTTPClient` with it. The refusal is proven on a real `URLSession` with a `URLProtocol` stub, no network | Keeping two copies of `send`; a delegate parameter that could re-enable redirects | CR-9 / SEC-001's sibling and SEC-011: one client, and a test that the real session uses the refusing delegate. A caller-supplied delegate is wrapped so redirects stay refused. |
| `KeychainClient.itemExists` has no default implementation: every conformer answers it without reading the secret; F2's test `FailingKeychain` gains its own (SEC-002 / SECRET-FALLBACK) | Keeping the default | The default read the secret to answer an existence question. |
| `OrcaSync` is claimed by the first `CodeProvider` that runs it (`syncOrca`, `pollOrca`, `reconcileWithOrca`); after that, `OrcaSync.sync(using:)` throws `OrcaSyncError.ownedByCodeProvider`, `trigger` and `poll` do nothing and log once, and a second `CodeProvider` can't claim it (its Orca steps do nothing and log). The provider passes a private token. Before any claim the methods work as before | Making the methods `internal` (F8's view models share the module); moving `OrcaSync` inside `CodeProvider` (changes every caller and test) | SHARED-OWNER: the pointer and the active state need one owner at runtime, and only a runtime check can stop a same-module caller. `apply(_:)` is not refused: it reads no Orca and is the seam reconcile and tests hand lists through (ticket below). |
| Contract first: U2.1/U2.3, U4.1, U4.3 and U3.3's client in `usage.md`; I3.4 in `integrations.md`; B4.6 in `backends.md`; K1.6, K3.2 and K5.3 in `code-provider.md`; P4.4's lookup user in `profiles.md` | — | Constitution IV. |

**Proposals not asked for:** None.

## Acceptance criteria

- **AC-001** — F10 note (1), U2.1/I3.4: Given a config dir path, `StatusLineFeed.feedFile` keys it on the first 16 hex characters of sha256 of its UTF-8 bytes with trailing slashes removed and nothing else changed (a decomposed spelling keys differently from the composed one), and `StatusLineUsageProvider` finds a target's file through that same function from the target's standardised path, in its own, composed and decomposed forms (a trailing slash or `.`/`..` segments in the target reach the same file; a file keyed on either Unicode form is read).
- **AC-002** — F10 note (1), "prove it end to end": Given the installed statusLine wrapper in a temp `HOME`, when it runs with a statusLine payload on stdin and `CLAUDE_CONFIG_DIR` set to a profile path as `Pointer.write` spells it (plain, with a space, with non-ASCII in composed and in decomposed form), or to a composed path set outside Switchboard (as Orca injects its `home`), or unset for System default, then `StatusLineUsageProvider` reads a fresh `statusline` reading for that account with the payload's figures and resets.
- **AC-003** — F10 note (2), U4.1/B5: `OrcaUsageProvider` (source `orca`) gives an account its newest stored Orca reading and nothing when only other sources' readings are stored; `UsageMonitor` doesn't store an Orca reading it read back.
- **AC-004** — F10 note (2), P4.4: `KeychainUsageTokenProvider` gives a profile's token from its own item found through any path alias (literal or realpath), System default's from `Claude Code-credentials`; a profile with only the default item, a Keychain error or an item that isn't Claude's credentials JSON gives no token; it never prints the token.
- **AC-005** — F10 note (2), U4.1 full order: Given `UsageMonitor` over the four real providers (Orca, statusLine, endpoint with the Keychain token provider, Desktop stub), a fresh Orca reading wins with no feed read effect and no request; with no Orca reading a fresh feed file wins with no request; with neither, exactly one endpoint request is sent with the account's own Bearer token from the fake Keychain.
- **AC-006** — ADOPT-NO-TXN, K5.3: Given a hidden account holding the same account UUID, when adoption fails at a later write (the new account is refused), then the hidden account keeps its account UUID and no new account or profile is stored; a successful adoption still releases the UUID and stores both.
- **AC-007** — PENDING-WINDOW, K3.2: Given a native switch to an Orca account followed by more than 50 newer failed Code and Desktop events, when Orca starts, then the switch is still pushed to Orca once.
- **AC-008** — CR-9/SEC-011, U3.3: `URLSessionHTTPClient` built with `init(configuration:delegate:)` (the path its default initialiser takes), with no delegate or with a delegate that would follow, returns a 3xx as the response and never requests the redirect target, while the delegate still gets its other calls; the usage poller's client for a proxy is a `URLSessionHTTPClient`.
- **AC-009** — SEC-002/SECRET-FALLBACK, K5.1: `KeychainClient` has no default `itemExists`, so no conformer can answer it by reading the secret; `ProfileCredentialLookup.existingService` reads no secret.
- **AC-010** — SHARED-OWNER, K1.6: After a `CodeProvider` has synced through an `OrcaSync`, calling that `OrcaSync`'s `sync(using:)` throws `ownedByCodeProvider` and `poll`/`trigger` read nothing from Orca and change nothing, while the provider's own `syncOrca` still applies Orca's changes; a second `CodeProvider` can't sync through it; before any claim, direct calls work as before.

## Acceptance tests

| AC | Test | Run |
|---|---|---|
| AC-001 | mac/SwitchboardTests/Usage/StatusLineFeedTests.swift › StatusLineFeedKeyTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/StatusLineFeedKeyTests'` |
| AC-002 | mac/SwitchboardTests/Wiring/StatusLineEndToEndTests.swift › StatusLineEndToEndTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/StatusLineEndToEndTests'` |
| AC-003 | mac/SwitchboardTests/Wiring/UsageWiringTests.swift › OrcaUsageProviderTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/OrcaUsageProviderTests'` |
| AC-004 | mac/SwitchboardTests/Wiring/UsageWiringTests.swift › KeychainUsageTokenProviderTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/KeychainUsageTokenProviderTests'` |
| AC-005 | mac/SwitchboardTests/Wiring/UsageWiringTests.swift › UsageFullSourceOrderTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/UsageFullSourceOrderTests'` |
| AC-006 | mac/SwitchboardTests/Wiring/TicketTests.swift › AdoptTransactionTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AdoptTransactionTests'` |
| AC-007 | mac/SwitchboardTests/Wiring/TicketTests.swift › PendingPushWindowTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/PendingPushWindowTests'` |
| AC-008 | mac/SwitchboardTests/Wiring/HTTPClientRedirectTests.swift › HTTPClientRedirectTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/HTTPClientRedirectTests'` |
| AC-009 | mac/SwitchboardTests/Wiring/TicketTests.swift › KeychainExistsRequiredTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/KeychainExistsRequiredTests'` |
| AC-010 | mac/SwitchboardTests/Wiring/TicketTests.swift › OrcaSyncOwnerTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/OrcaSyncOwnerTests'` |

## Definition of Done

- [x] Finished items are ticked in docs/01-plan.md — n/a: the coordinator records it at merge (Worker rule 4)
- [x] Decisions are logged in docs/log.md — n/a: the coordinator records it at merge (Worker rule 4); every decision is in ## Decisions above and in ## Review
- [x] Behaviour changes land in contract/ first — `contract/usage.md` (U2.1, U2.3, U3.3, U4.1, U4.3), `integrations.md` (I3.4), `backends.md` (B4.7, B5.5), `code-provider.md` (K1.6, K3.2, K5.1, K5.3), `profiles.md` (P4.4), written with the code and updated with every review fix

## Must never break

- A managed profile never reads the default Keychain item; Switchboard never writes, refreshes or deletes a token, and no token reaches a log, SQLite, a reading's `raw` text or test output.
- No request to anything but the usage endpoint; a redirect is never followed; tests never reach the network, the real home, the real Keychain or the real `orca`.
- The statusLine wrapper's output and exit status stay the user's command's; the feed format (`version`, `configDir`, `writtenAt`, `rate_limits`) is unchanged.
- The pointer and the active Code state keep one owner (`CodeProvider`'s queue); `OrcaSync` used before any claim behaves exactly as before.
- Every existing test keeps passing; F7's `Sessions/` and `Platform/` are untouched.

## Failure modes

- Untrusted input reaching a file path: the feed key is a hex digest, never the path itself (AC-001); the reader still refuses non-regular files (U2.3, existing tests).
- Paths in other spellings (trailing slash, dot segments, NFC/NFD, a space): AC-001, AC-002.
- A crash or refused write mid-adoption: AC-006 (one transaction).
- Concurrent use: OrcaSync called around the provider's queue (AC-010); usage refreshes stay serialised by `UsageMonitor` (existing tests).
- Keychain locked or erroring: AC-004 (no token, no request).
- Persisted data: no schema change; the new Vault methods read and write existing tables.

## Out of scope

- The app's composition root, scheduling and coalescing of refreshes (F8).
- The Desktop-token source beyond its stub (S5) and the real Keychain prompt behaviour (S1).
- Making `OrcaSync.apply` refuse after a claim, and the other open tickets not named in the F10 note (they stay tickets).
- `Sessions/`, `Platform/` (F7).

## Review

- **Recommended and chosen:** security and code. Security fired because Risk is high (Claude Code's OAuth token read from the Keychain; feed files reaching a file path) and the diff touches `areas.sensitive` (Keychain, Profiles, Integrations, Providers, Backends). Code fired because the track is L, Risk is high and Public Surface is not none. Chosen by the trigger table (L, self-chosen, unattended run).
- **Verdicts** (reports in `.sdlc/.work/findings/2026-11-29-l-wiring-hardening/`):
  - security → `security-r1.md` → PASS. SEC-001 (medium, unconfirmed) was confirmed by a probe and fixed test-first. SEC-002 (low) was fixed.
  - code-reviewer → `code-reviewer-r1.md` → FAIL — CR-1, CR-2. `code-reviewer-r2.md` → PASS: every round-1 finding is gone and no fix added a bug. Its fix-in-passing items R2-1 (contract line wraps) and R2-4 (review ids in test doc comments) were fixed, then `verify.py` passed again.
  - Two rounds, within the configured cap of 5. No finding was waived.
- **Fixed, each test-first (`mac/SwitchboardTests/Wiring/ReviewR1Tests.swift`):**
  - **CR-1 / SEC-001 (high):** `RedirectRefusal` passed every delegate call on to the caller's delegate. A delegate could set a following task delegate in `didCreateTask`, accept any server certificate, or swap a delayed request. It is now an allowlist: only `urlSession(_:task:didFinishCollecting:)` reaches the caller. Test: `RedirectDelegateAllowlistTests`.
  - **CR-2 (medium bug):** the feed reader used the first candidate file it found, and a candidate naming another folder hid the next one. It now reads every candidate: the newest fresh reading wins, else the first `unknown`. Test: `FeedCandidateTests`.
  - **CR-3 (unconfirmed, then confirmed):** a config dir whose text mixes Unicode forms can't be rebuilt from a file URL. `UsageTarget.configDirPath` (the stored text) is now looked up first.
    - Probing it showed Foundation's `Process` decomposes environment values. The round-1 "composed" end-to-end test was therefore sending decomposed bytes. It now builds the bytes inside `sh` and was re-proven red at Base.
  - **CR-4 (unconfirmed, fixed):** the first `OrcaSync.claim` didn't wait for a sync already queued. It now drains the queue and drops a pending trigger. Test: `OrcaSyncClaimDrainTests`.
  - **CR-5 (unconfirmed, confirmed by probe):** `Vault.adopt` saved stale copies of hidden rows. It now releases UUIDs with `UPDATE … WHERE id = ? AND removed_in_orca = 1` inside the transaction, so a row restored since it was read stays restored and the adoption fails as `duplicateAccount`.
  - **CR-7 (test gap):** a rollback inside the transaction is now tested. Test: `AdoptTransactionRaceTests`.
  - **SEC-002:** the claim token is `private` to `CodeProvider.swift`.
  - **FP-1–FP-3, R2-1, R2-4:** fixed. FP-4 is recorded in Deviations.
- **Decisions made in Review:**

  | Decision | Ruled out | Why |
  |---|---|---|
  | A caller's delegate gets the task metrics only | Forwarding every selector except the redirect | Most other delegate calls can move a request or change trust; an allowlist is the only closed fix. |
  | The reader hashes the stored config-dir text first, then the URL's own, NFC and NFD forms, and keeps the newest fresh reading | First file wins | One account can have two live feeds, one per Unicode form, written by different launchers. |
  | `Vault.adopt` releases UUIDs by id and only while the row is still hidden | Saving the rows read earlier | A row restored in the meantime must not be hidden again. |
- **Tickets:**
  - CR-6: once a sync is claimed, the debounced `trigger` path (B4.6) is closed and a claim is never released. F8 needs `CodeProvider.triggerOrcaSync`, or B4.6 should say that triggers go through the provider.
  - CR-8: with no usable token, every refresh reads the Keychain again (the poller sets no `lastAttempt`). This matters for S1's prompt behaviour.
  - CR-9: `KeychainExistsRequiredTests` scans the source text, a lint-style guard.
  - R2-2: `StatusLineUsageProvider.fileURL` is now used only by tests.
  - R2-3: no test shows that a claim drops a pending trigger. Behaviour is the same either way.
  - `OrcaSync.apply` stays open after a claim (Out of scope).
  - CR-3 takes effect only when F8 fills `UsageTarget.configDirPath` from `CodeProfile.configDir`.
  - From F3: SEC-008 (the per-proxy client cache never evicts) and SEC-009 (the body is read whole before its size check) are still open.
- **Closed tickets:**
  - ADOPT-NO-TXN and PENDING-WINDOW (F6).
  - CR-9 / SEC-001's sibling and SEC-011 (F3): one client that refuses redirects, proven on a real `URLSession`.
  - SEC-002 / SECRET-FALLBACK (F6).
  - SHARED-OWNER's "`OrcaSync.poll`/`trigger`/`sync` are public ways around the queue" (F6).
  - "`ProfileCredentialLookup.find` has only test callers" (F6).
- **Drift and manual checks:** every `## Deviations` line in the state file:
  - Base is the rename commit `3903558`, not the red `3d616b8`.
  - Test changes, each re-proven red at Base: `StatusLineFeedTests` (the old NFC-key tests replaced), `StatusLineEndToEndTests` (composed bytes built in sh), `HTTPClientRedirectTests` (lint only), F2's `FailingKeychain` gains `itemExists`.
  - The change file's one-key decision, AC-001 and AC-002 were amended in Build (the both-forms lookup).
  - New files: `Backends/OrcaSyncOwner.swift` and `Wiring/ReviewR1Tests.swift`.
  - `UsageTarget.configDirPath` (CR-3).
  - Task 3 names the deleted red-step stub file.
  - No `manual` ACs.
  - **Trust-anchor notice, for Tam to accept or undo:** the decision row, AC-001 and AC-002 changed after Define (Build), and this section adds Review decisions.
- **Security:** no secret is in the diff (test tokens are assembled at run time). No dependency was added, so no dependency audit applies. Tests use a temp home, the fake Keychain, the fake `orca`, a fake HTTP client and a `URLProtocol` stub; none reaches the network.
- **Lessons filed:** none in `knowledge/` or `docs/sdlc/recurring-defects.md`, because both are outside F10's paths (Worker rule 4). Proposed for the coordinator:
  - A gotcha: Foundation decomposes non-ASCII text in file-URL paths (`URL(fileURLWithPath:).path`) and in `Process` environment values, so bytes compared with what a shell or another app got must not go through either. A test that needs composed bytes in a child process builds them in `sh`.
  - A recurring-defect line: "A wrapper delegate that forwards every selector it doesn't handle hands the caller every decision it meant to keep (redirects, trust); forward an allowlist. High."
  - A recurring-defect line: "A transaction that saves whole rows read before earlier awaits undoes concurrent updates; write only the changed column, conditionally. Medium."
