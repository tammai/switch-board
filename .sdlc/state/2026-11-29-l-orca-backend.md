# 2026-11-29-l-orca-backend
Status: done
Process: 3
Change: docs/sdlc/changes/2026-11-29-l-orca-backend.md   (this feature's record for people)
Track: L   (sized up because: several distinct parts: resolver, CLI with timeout, backend, sync, usage source, fake orca CLI; footprint: 22 files)
Risk: high   (secrets (Orca runtime auth token must never be read), untrusted Orca output reaching argv and the pointer path, areas.sensitive Backends)
Top model: opus   (fable only if the user chose it)
Commands: test: (none recorded)
Started: 2026-11-29
Base: fcdb053
Owner: 
Tool: claude-code
Verified: fcdb053 tree b177f01decbad477ca1deccee021b713e6e77ff3
Current: Stage 4 – Ship

## Stages
- [x] 1 Define   — the change file, the plan sections below
- [x] 2 Build
- [x] 3 Review   — the change file's ## Review
- [ ] 4 Ship     — PR: (Learn: knowledge, recurring-defects.md)

## How the build runs
inline, one part: all parts share one module and one test target

## Handoff
- F1 API used as is: Vault (internal methods), Pointer, AppLog, ProcessRunner, WallClock, TempHome, FakeProcessRunner, FakeClock (docs/sdlc/changes/2026-11-29-l-core-foundation.md)
- Core/ProcessRunner.swift ignores cancellation (F1 ticket M8): Backends/TerminatingProcessRunner.swift adds SIGTERM on cancel; OrcaCLI races it against the timeout so a pipe-holding grandchild never holds the caller
- contract/orca.md is the only shape source; RPC stays off (needs authToken from orca-runtime.json, a secret this run may not read)
- F6 must do the latest-change-wins push before starting OrcaSync: OrcaSync treats its first read as a baseline (contract/backends.md B4.4)

## Tasks
1. **Contract: backends rules B1-B5** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-009 AC-010 AC-011
   - Files: `contract/backends.md`
2. **Fake orca CLI and test support** — AC-001 AC-003 AC-005 AC-011
   - Files: `mac/SwitchboardTests/Support/fake-orca`, `mac/SwitchboardTests/Support/FakeOrca.swift`
3. **OrcaCLI with timeout and TerminatingProcessRunner** — AC-003 AC-005
   - Files: `mac/SwitchboardShared/Backends/OrcaCLI.swift`, `mac/SwitchboardShared/Backends/TerminatingProcessRunner.swift`
4. **Models: version, status, account list, usage blocks** — AC-001 AC-002 AC-006 AC-009
   - Files: `mac/SwitchboardShared/Backends/OrcaModels.swift`
5. **BackendResolver, CodeBackend, OrcaBackend, NativeBackend** — AC-001 AC-002 AC-004 AC-005
   - Files: `mac/SwitchboardShared/Backends/BackendResolver.swift`, `mac/SwitchboardShared/Backends/CodeBackend.swift`
6. **Orca usage source** — AC-009
   - Files: `mac/SwitchboardShared/Backends/OrcaUsageSource.swift`
7. **OrcaSync: diff, active, usage, debounce, polling** — AC-006 AC-007 AC-008 AC-009 AC-010 AC-011
   - Files: `mac/SwitchboardShared/Backends/OrcaSync.swift`
8. **Tests** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-009 AC-010 AC-011
   - Files: `mac/SwitchboardTests/Backends/BackendResolverTests.swift`, `mac/SwitchboardTests/Backends/OrcaCLITimeoutTests.swift`, `mac/SwitchboardTests/Backends/OrcaBackendSelectTests.swift`, `mac/SwitchboardTests/Backends/OrcaAccountListTests.swift`, `mac/SwitchboardTests/Backends/OrcaSyncAccountTests.swift`, `mac/SwitchboardTests/Backends/OrcaSyncActiveTests.swift`, `mac/SwitchboardTests/Backends/OrcaUsageTests.swift`, `mac/SwitchboardTests/Backends/OrcaSyncScheduleTests.swift`, `mac/SwitchboardTests/Backends/OrcaSecretTests.swift`

## Public Surface
- export `BackendResolver, OrcaState, OrcaRuntime, ChangeSignal, OrcaRPC` — AC-001
- export `CodeBackend, OrcaBackend, NativeBackend, OrcaError` — AC-005
- export `OrcaCLI, TerminatingProcessRunner` — AC-003
- export `OrcaVersion, OrcaAccount, OrcaAccountList` — AC-006
- export `OrcaSync, OrcaSyncChange` — AC-007
- export `OrcaUsageSource, OrcaUsageReading, OrcaUsageOwner` — AC-009

## Test lock
- `mac/SwitchboardTests/Backends/BackendResolverTests.swift` sha256:44fd9e1f072a544061f1686a6eb4fbffbe12bd8f58da452ca3ca213368c6b5bb
- `mac/SwitchboardTests/Backends/OrcaAccountListTests.swift` sha256:5e98ae39c1ef5dcde5ff8604572a579d2b994c87da233f2609e8cb378d762377
- `mac/SwitchboardTests/Backends/OrcaBackendSelectTests.swift` sha256:ca7824f86ce9603cd20eb64df8180f8868ccce702f5d0a1ee22ea4c867bf1885
- `mac/SwitchboardTests/Backends/OrcaCLITimeoutTests.swift` sha256:5fe2e42d4da9f956281f960ce03b910bcf9a69c9ff37837139afa398491a3b38
- `mac/SwitchboardTests/Backends/OrcaSecretTests.swift` sha256:03f33fd8a0c632bc9b59e7ce261e29d966027a8d24f00ded083e1f18ab114147
- `mac/SwitchboardTests/Backends/OrcaSyncAccountTests.swift` sha256:6cef8f869da31a57d75d04af83192bc8b440b6af34a3bfc21480e5b06d082eeb
- `mac/SwitchboardTests/Backends/OrcaSyncActiveTests.swift` sha256:b7691e6b6cd4bf213002e95054ce0273ce10aed0415b878ff0f7093dc720dc3d
- `mac/SwitchboardTests/Backends/OrcaSyncScheduleTests.swift` sha256:1ab44da0b65b69093c46875889ed1bd45d9e577b5670451b69389258d53713e5
- `mac/SwitchboardTests/Backends/OrcaUsageTests.swift` sha256:6c2986c41117f5820f4f4be65069691b2f8bdb555d8c2d0c422f63bae29d4fac

## Gate log
- 2026-11-29 Stage 1: pass — plan self-approved (L): (1) every F4 note item maps to an AC (resolver AC-001/002/004, CLI select/list AC-005/006, RPC gate+polling+debounce AC-010, sync diff AC-007/008, needs-sign-in+usage AC-009, timeout ticket AC-003, fake orca all), each AC traces to contract/backends.md; (2) no open questions; (3) decisions settled by contract/orca.md, plan 1/4a and the playbook; (4) no proposals, no migration, nothing irreversible
- 2026-11-29 Stage 2: pass
- 2026-11-29 review: ran security and code (Risk high, areas.sensitive Backends; L, Public Surface not none), self-chosen: L
- 2026-11-29 Stage 3: fail — round 1 code FAIL H1 H2 M1, security PASS with mediums; fixing test-first
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: pass — round 2 code PASS; fixing medium and low bugs N1 N2 N3 N4 N5 N6 test-first, closed by verify
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: pass — round 3 code PASS; fixing R3-1 R3-3 R3-4 test-first, closed by verify
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: pass

## Deviations
- 2026-11-29 contract/backends.md What: new contract file for F4's rules instead of a section in contract/provider-behaviour.md. Why: provider-behaviour.md is F1's (Worker rule 4); a new file is F4's in spirit. Effect: the coordinator may fold it into provider-behaviour.md at merge.
- 2026-11-29 mac/SwitchboardShared/Backends/TerminatingProcessRunner.swift What: a cancellable runner in Backends/ instead of fixing Core/ProcessRunner.swift. Why: Core is F1's; F1 ticket M8 asks for the timeout where orca is called. Effect: ticket to move it into Core.
- 2026-11-29 brief What: built F4 although the dispatched brief's body said F1. Why: the coordinator's correction message (F1 is merged; the task is F4). Effect: none.
- 2026-11-29 test-change mac/SwitchboardTests/Backends/BackendResolverTests.swift What: removed a trailing comma and split one long line. Why: swiftlint --strict (trailing_comma, line_length). No assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Backends/OrcaAccountListTests.swift What: removed a trailing comma. Why: swiftlint --strict (trailing_comma). No assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Backends/OrcaSyncActiveTests.swift What: activeChanged(from:to:) renamed activeChanged(previous:current:). Why: swiftlint identifier_name refuses 'to'. Same assertions.
- 2026-11-29 test-change mac/SwitchboardTests/Backends/OrcaUsageTests.swift What: split one long signature line. Why: swiftlint line_length. No assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Backends/OrcaCLITimeoutTests.swift What: the pipe-holding child sleeps 3 s instead of 30 s. Why: security S-05, the test left a stray sleep process for 30 s after every run. The assertion (caller returns within 3 s on a 0.5 s timeout) is unchanged.
- 2026-11-29 mac/SwitchboardTests/Backends/OrcaSyncReviewTests.swift mac/SwitchboardTests/Backends/OrcaCLIReviewTests.swift What: new test files for review round 1 fixes (H1 H2 M1 M2 M3 S-03 L2 L3 L4). Why: fix rounds are test-first; the locked AC test files stay as recorded. Effect: they prove AC-003 AC-005 AC-006 AC-008 more strictly.
- 2026-11-29 mac/SwitchboardShared/Backends/OrcaModels.swift What: public OrcaSelection (systemDefault, account, unknown) and OrcaAccountList.selection added; activeAccountId kept as a computed view. Why: code H2, an absent selection key must not read as System default. Effect: Public Surface gains OrcaSelection (AC-008).
- 2026-11-29 mac/SwitchboardTests/Backends/OrcaRound2Tests.swift mac/SwitchboardShared/Backends/OrcaSyncUsage.swift What: new test file for round 2 fixes (N1 N2 N3 N4 N5 N6), and the usage part of OrcaSync moved to its own file. Why: fixes are test-first; swiftlint file_length and type_body_length. Effect: none on behaviour.
- 2026-11-29 mac/SwitchboardTests/Backends/OrcaCLIReviewTests.swift What: its round-1 stuck-call test (a background child holding the pipe counts as stuck) was replaced by OrcaRound2Tests aTimedOutOrcaThatIgnoresSIGTERMIsNotStartedAgain and aCallEndsWhenOrcaExitsThoughAChildKeepsThePipe. Why: code N2 changed that behaviour on purpose: a call now ends when orca exits; stuck means orca itself still runs. Effect: the same gate is proven with a really stuck orca.
- 2026-11-29 mac/SwitchboardTests/Backends/OrcaRound3Tests.swift What: new test file for round 3 (R3-1 probe, R3-4). Why: fixes are test-first. Effect: R3-1 probe passed on the code as it was, so R3-1 was dropped as unconfirmed; the probe stays as a regression guard.

## Open questions
-
