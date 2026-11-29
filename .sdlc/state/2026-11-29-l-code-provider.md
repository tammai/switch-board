# 2026-11-29-l-code-provider
Status: done
Process: 3
Change: docs/sdlc/changes/2026-11-29-l-code-provider.md   (this feature's record for people)
Track: L   (sized up because: several distinct parts: switch, Orca reconcile, add-account flow, three tickets; footprint: 18 files)
Risk: high   (secrets (Keychain existence query), areas.sensitive Providers/Profiles/Keychain, untrusted ids reaching the pointer and orca argv)
Top model: opus   (fable only if the user chose it)
Commands: test: (none recorded)
Started: 2026-11-29
Base: 6ed5ef8
Owner: 
Tool: claude-code
Verified: 6ed5ef8 tree 4198e45d1d5583ff524bc716b01a500331e472f6
Current: Stage 4 – Ship

## Stages
- [x] 1 Define   — the change file, the plan sections below
- [x] 2 Build
- [x] 3 Review   — the change file's ## Review
- [ ] 4 Ship     — PR: (Learn: knowledge, recurring-defects.md)

## How the build runs
inline, one part: one module and one test target

## Handoff
- OrcaSync (Backends/OrcaSync.swift applySelection) applies a selection change unless the target is already the active Code account: the Orca path stores ActiveState before orca account select
- OrcaSync's first read is a baseline; reconcile must not hand OrcaSync a stale list before a push (it would apply Orca's old selection)
- Vault.recentSwitchEvents orders by at desc then id: tests advance FakeClock between switches
- Ticket edits authorised: Core/Keychain.swift, Profiles/ProfileCredentialLookup.swift, Profiles/ProfileManager.swift (the existence check's caller), Tests/Support/Fakes.swift (FakeKeychain must implement the protocol)

## Tasks
1. **Contract K1-K6** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-009 AC-010 AC-011 AC-012 AC-013 AC-014
   - Files: `contract/code-provider.md`
2. **Keychain existence query and fake** — AC-011
   - Files: `mac/SwitchboardShared/Core/Keychain.swift`, `mac/SwitchboardTests/Support/Fakes.swift`
3. **Profiles: existence check, login comparison, hidden Orca re-add** — AC-011 AC-012 AC-013
   - Files: `mac/SwitchboardShared/Profiles/ProfileCredentialLookup.swift`, `mac/SwitchboardShared/Profiles/ProfileManager.swift`
4. **CodeProvider switch, accounts, status, observers** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-012 AC-014
   - Files: `mac/SwitchboardShared/Providers/CodeProvider.swift`
5. **Reconcile with Orca** — AC-009
   - Files: `mac/SwitchboardShared/Providers/CodeProviderOrca.swift`
6. **Add-account flow** — AC-010
   - Files: `mac/SwitchboardShared/Providers/AddAccountFlow.swift`
7. **Tests** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-009 AC-010 AC-011 AC-012 AC-013 AC-014
   - Files: `mac/SwitchboardTests/Providers/ProviderHarness.swift`, `mac/SwitchboardTests/Providers/CodeSwitchTests.swift`, `mac/SwitchboardTests/Providers/CodeSwitchOrcaTests.swift`, `mac/SwitchboardTests/Providers/CodeSwitchFailureTests.swift`, `mac/SwitchboardTests/Providers/OrcaReconcileTests.swift`, `mac/SwitchboardTests/Providers/AddAccountFlowTests.swift`, `mac/SwitchboardTests/Providers/ProfileTicketTests.swift`, `mac/SwitchboardTests/Providers/CodeProviderSecretTests.swift`

## Public Surface
- export `KeychainClient.itemExists(service:account:)` — AC-011

## Test lock
- `mac/SwitchboardTests/Providers/AddAccountFlowTests.swift` sha256:9075b28efbb90429004d56a01db718b1bfb0747cccc8beddcca01d4fa7e430aa
- `mac/SwitchboardTests/Providers/CodeProviderSecretTests.swift` sha256:451fc4dfef8a1fd959cfb82374371d23331592442a10dc880aea7b6c0c4c8727
- `mac/SwitchboardTests/Providers/CodeSwitchFailureTests.swift` sha256:05a4a3df08d4da528a2b97ec909c952993b73994be5072275943523c15982415
- `mac/SwitchboardTests/Providers/CodeSwitchOrcaTests.swift` sha256:4337e6abb52c84e1024ac380928a77c66caaf67b2f3c0fe995f07c0921265a6a
- `mac/SwitchboardTests/Providers/CodeSwitchTests.swift` sha256:b30268ab86b88c7fd00ffbb9703fbaa5f328eee24f7f7413dc64a9b885304eea
- `mac/SwitchboardTests/Providers/OrcaReconcileTests.swift` sha256:e82395df62c695cc976dfa52d0c9ee450a4346618c1401ba31cbad02ff5c9621
- `mac/SwitchboardTests/Providers/ProfileTicketTests.swift` sha256:290cb8a0108b162546d24d197733ef362560296ec8c9a76cd2ad5bb82bd1d810

## Gate log
- 2026-11-29 Stage 1: pass — plan self-approved (L): (1) every F6 note item and ticket maps to an AC (switch AC-001..008, latest-change-wins AC-009, add flow AC-010, tickets a/b/c AC-011..013, secrets AC-014), each traces to contract/code-provider.md K1-K6; (2) no open questions; (3) decisions settled by the plan, SPEC 4/4c/4d, playbook and F4's OrcaSync behaviour; (4) no proposals, no migration, nothing irreversible (no folder or Keychain deletion)
- 2026-11-29 Stage 2: pass
- 2026-11-29 review: ran security and code (Risk high, areas.sensitive Providers/Profiles/Keychain; L, Public Surface not none), self-chosen: L
- 2026-11-29 Stage 3: fail — round 1 code FAIL K3-PEND K3-LIST K1.4-RACE STATE-SPLIT NOTIFY-ORDER PRECHECK-ERR; security PASS with SEC-001 (medium) SEC-003 SEC-004; fixing test-first
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: fail — round 2 code FAIL R2-REPAIR-DIRECTION (high); medium bugs R2-REPAIR-SILENT R2-HIDDEN-ACTIVE and low R2-REFUSAL-WRITES fixed too; R2-OWNER-GAPS ticket
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: fail — round 3 code FAIL R3-OWED-POINTBACK (high); R3-OWED-STALE (medium) and R3-REPAIR-LOGSPAM (low) fixed by the same rule; R3-OWED-VOLATILE accepted (kill window)
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: pass — round 4 code PASS; fixing low bug R4-LOGONCE-NEVER-CLEARED test-first, closed by verify
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: pass

## Deviations
- 2026-11-29 test-change mac/SwitchboardTests/Providers/CodeSwitchTests.swift What: the A→B→System→A steps became a small Step struct instead of a 3-tuple. Why: swiftlint large_tuple (strict). No assertion changed.
- 2026-11-29 contract/code-provider.md What: new contract file for F6's rules (K1-K6, K5 amending P4.4/P5.2/P5.3). Why: provider-behaviour.md and profiles.md are F1's and F2's (Worker rule 4); new and F6's in spirit, as F2 and F4 did. Effect: the coordinator may fold it in at merge.
- 2026-11-29 mac/SwitchboardShared/Profiles/ProfileManager.swift mac/SwitchboardTests/Support/Fakes.swift What: edited besides the two files ticket (a) names. Why: ProfileManager is where the existence check runs (status, adopt), and tickets (b) and (c) are its status and duplicate rules; FakeKeychain must implement the new protocol method. Effect: F2's and F1's tests unchanged; recordedLookups still counts every lookup, recordedSecretReads added.
- 2026-11-29 mac/SwitchboardShared/Core/Keychain.swift What: KeychainClient.itemExists has a default implementation that reads the item. Why: F2's test-only FailingKeychain conforms with readGenericPassword only, and its file is F2's; the real client overrides it without returning data. Effect: a future read-only conformer stays correct but may read the secret.
- 2026-11-29 test-change mac/SwitchboardTests/Providers/CodeSwitchFailureTests.swift mac/SwitchboardTests/Providers/OrcaReconcileTests.swift What: observers read the outcomes() stream instead of observe callbacks; the Orca pointer-failure test now expects the state to stay on Orca's target and the repair to write the pointer (renamed ...KeepsOrcasStateAndIsRepairedLater). Why: code NOTIFY-ORDER (ordered delivery) and K1.4-RACE (putting the old state back left OrcaSync's applied selection stale); contract K1.4/K1.7/K1.9 changed first. Effect: AC-006 for the Orca path reads 'state stays on the target', the native path unchanged.
- 2026-11-29 mac/SwitchboardTests/Providers/ProviderReviewR1Tests.swift mac/SwitchboardShared/Providers/CodeProviderOrca.swift What: new test file for review round 1 fixes; repair and Orca sync code moved into CodeProviderOrca.swift; new internal API repairPointer, syncOrca, pollOrca, outcomes() (observe removed). Why: fixes are test-first; swiftlint type_body_length; one owner of pointer + state needs Orca syncs inside the provider queue. Effect: F8 polls Orca through CodeProvider.pollOrca, not OrcaSync.poll.
- 2026-11-29 test-change mac/SwitchboardTests/Providers/OrcaReconcileTests.swift What: the Orca-newer test reads the outcomes() stream instead of an observe callback. Why: code NOTIFY-ORDER (ordered delivery, contract K1.7). No other assertion changed.
- 2026-11-29 mac/SwitchboardTests/Providers/ProviderReviewR2Tests.swift mac/SwitchboardTests/Providers/ProviderReviewR1Tests.swift What: new test file for review round 2 (R2-REPAIR-DIRECTION, R2-REPAIR-SILENT, R2-HIDDEN-ACTIVE); the R1 test for a removed active account now expects Orca's selection followed. Why: fixes are test-first; R2-HIDDEN-ACTIVE changed K3.2 on purpose. Effect: putBack now goes through the store seam, so its failure is testable.
- 2026-11-29 mac/SwitchboardTests/Providers/ProviderReviewR3Tests.swift What: new test file for review round 3 (R3-OWED-POINTBACK, R3-OWED-STALE, R3-REPAIR-LOGSPAM). Why: fixes are test-first. Effect: while a rollback is owed every queued step stops (K1.1, K1.9).

## Open questions
-
