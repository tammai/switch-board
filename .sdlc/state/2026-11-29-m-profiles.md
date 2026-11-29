# 2026-11-29-m-profiles
Status: done
Process: 3
Change: docs/sdlc/changes/2026-11-29-m-profiles.md   (this feature's record for people)
Track: M   (sized up because: —; footprint: 13 files)
Risk: high   (secrets: reads Claude's Keychain items; untrusted account id reaches a file path)
Top model: opus   (fable only if the user chose it)
Commands: test: (none recorded)
Started: 2026-11-29
Base: fcdb053
Owner: 
Tool: claude-code
Verified: fcdb053 tree 22352378b335536fec901fbfc01f8021ee32c3da
Current: Stage 4 – Ship

## Stages
- [x] 1 Define   — the change file, the plan sections below
- [x] 2 Build
- [x] 3 Review   — the change file's ## Review
- [ ] 4 Ship     — PR: (Learn: knowledge, recurring-defects.md)

## How the build runs
inline, one part

## Handoff
- F1 API: FileSystemRoot (mac/SwitchboardShared/Core/FileSystemRoot.swift), KeychainClient/SecretValue (Core/Keychain.swift), Vault internal methods (Core/Vault.swift:51-90), FakeKeychain records lookups (mac/SwitchboardTests/Support/Fakes.swift:19)
- Vault.save throws VaultError.duplicateAccount on account_identity unique; adoption pre-checks so a refusal stores nothing (no delete/transaction API)
- Use realpath(3), not URL.resolvingSymlinksInPath (it maps /private/var to /var); TempHome paths are already resolved
- contract/provider-behaviour.md is F1's: F2 rules go in new contract/profiles.md (deviation)

## Tasks
1. **Contract P1-P5** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-009
   - Files: `contract/profiles.md`
2. **Keychain naming and credential lookup** — AC-004 AC-005 AC-006 AC-009
   - Files: `mac/SwitchboardShared/Profiles/ClaudeKeychainNaming.swift`, `mac/SwitchboardShared/Profiles/ProfileCredentialLookup.swift`, `mac/SwitchboardTests/Profiles/KeychainNamingTests.swift`, `mac/SwitchboardTests/Profiles/ProfileCredentialTests.swift`
3. **Identity reader** — AC-003
   - Files: `mac/SwitchboardShared/Profiles/ProfileIdentity.swift`, `mac/SwitchboardTests/Profiles/ProfileIdentityTests.swift`
4. **Home creation and share-links** — AC-001 AC-002
   - Files: `mac/SwitchboardShared/Profiles/ProfileSharing.swift`, `mac/SwitchboardTests/Profiles/ProfileHomeTests.swift`, `mac/SwitchboardTests/Profiles/ProfileSharingTests.swift`
5. **Adopt and status** — AC-007 AC-008 AC-009
   - Files: `mac/SwitchboardShared/Profiles/ProfileManager.swift`, `mac/SwitchboardTests/Profiles/ProfileAdoptTests.swift`, `mac/SwitchboardTests/Profiles/ProfileStatusTests.swift`

## Public Surface
- export `ProfileManager.adopt/status (module-internal)` — AC-007
- export `ProfileSharing.createHome/share (module-internal)` — AC-001
- export `ProfileCredentialLookup.find (module-internal)` — AC-005
- export `ProfileIdentityReader.read (module-internal)` — AC-003
- export `ClaudeKeychainNaming (module-internal)` — AC-004

## Test lock
- `mac/SwitchboardTests/Profiles/KeychainNamingTests.swift` sha256:444e37c11d2348e030a4a235a939c665e7510f9574810dcc2da17a7a4a7c47d0
- `mac/SwitchboardTests/Profiles/ProfileAdoptTests.swift` sha256:aa869870d01917345543301d63db25adea16e0fed505dfd5131d1e466c0a7d64
- `mac/SwitchboardTests/Profiles/ProfileCredentialTests.swift` sha256:371a7f822bad1c44d0e25f71ea2a60bb84a0958509748b4c64b4214686ed038f
- `mac/SwitchboardTests/Profiles/ProfileHomeTests.swift` sha256:70c40caaffd5561e721743890ee43a4ed4dfbb8142db95f129b70ec562405b82
- `mac/SwitchboardTests/Profiles/ProfileIdentityTests.swift` sha256:10f71e8fdaf8215d52525d3a4805dbce4c0b55add4eae0fd67d3e5c06a262578
- `mac/SwitchboardTests/Profiles/ProfileSharingTests.swift` sha256:becea06b66e2388014a40e0a1b9d5536d3ca11e54490b1ad1abc8ee261e33cb1
- `mac/SwitchboardTests/Profiles/ProfileStatusTests.swift` sha256:281c56c533f550b95ee63441e511372a862a2d2f5e245aac7afcb2dab77b0f6f

## Gate log
- 2026-11-29 Stage 1: pass — high-risk M plan stop: unattended Orca run (Worker rule 2), recommendation Approve taken; brief's F1 wording corrected to F2 by coordinator
- 2026-11-29 Stage 2: pass
- 2026-11-29 review: ran security (Risk high; areas.sensitive Profiles/**) and code (Risk high; Public Surface not none); high-risk M review choice: unattended run took the recommendation
- 2026-11-29 Stage 3: fail — review r1: code FAIL CR-1 CR-3 CR-5 (+bugs CR-2 CR-4 CR-6 CR-7 CR-8 CR-10 CR-11); security PASS (bugs SEC-003 SEC-004 fixed too)
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: fail — review r2: code FAIL R2-1 (+bugs R2-3 R2-4 R2-5 R2-7 R2-8 R2-10); tickets R2-2 R2-6 R2-9
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: pass — review r3: code PASS; fixing medium/low bugs R3-2 R3-3 R3-4 R3-5 R3-7 R3-8 test-first, closed by verify; tickets R3-1 R3-6
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: pass

## Deviations
- 2026-11-29 test-change mac/SwitchboardTests/Profiles/KeychainNamingTests.swift What: expected aliases use realpath(3) of the temp folder (adds a realPathOf helper). Why: TempHome resolves with Foundation, which keeps /var where the real path is /private/var, so the test expected the wrong realpath alias; the contract (P4.3) says realpath. Effect: none on the code.
- 2026-11-29 test-change mac/SwitchboardTests/Profiles/ProfileCredentialTests.swift What: the realpath alias and the items seeded under it use realPathOf. Why: same /var vs /private/var mistake in the test. Effect: none on the code.
- 2026-11-29 test-change mac/SwitchboardTests/Profiles/ProfileSharingTests.swift mac/SwitchboardTests/Profiles/ProfileHomeTests.swift What: one long line wrapped in each. Why: swiftlint line_length. Effect: none (lint only).
- 2026-11-29 contract/profiles.md What: new contract file outside F2's Owns column. Why: constitution IV wants the contract first, and contract/provider-behaviour.md is F1's file (Worker rule 4: a new file that is F2's in spirit is allowed with a recorded deviation). Effect: the coordinator may want provider-behaviour.md to link it.
- 2026-11-29 mac/SwitchboardTests/Profiles/ProfileAdoptEdgeTests.swift What: new test file (AC-007 edge cases: no credentials, existing account id). Why: the contract gained accountExists and the no-credentials refusal while the code was written; the locked test files stay unchanged. Effect: two more tests.
- 2026-11-29 test-change mac/SwitchboardTests/Profiles/ProfileHomeTests.swift What: one long line wrapped. Why: swiftlint line_length. Effect: none (lint only).
- 2026-11-29 mac/SwitchboardTests/Profiles/ProfileReviewFixTests.swift What: new test file for review round 1 (CR-1..CR-11, SEC-003, SEC-004), seen failing before the fixes (FIFO test excluded from the red run because the old code blocked on it). Why: fix test-first. Effect: 13 more tests. Also: Decisions gained four rows marked 'decided in Review' and contract/profiles.md P1-P5 were amended for the fixes.
- 2026-11-29 mac/SwitchboardTests/Profiles/ProfileRetryTests.swift What: new test file for review round 2 (R2-1, R2-3, R2-8), seen failing before the fixes; ProfileReviewFixTests.swift doc comment reworded (R2-10). Why: fix test-first. Effect: 3 more tests; the CR-1 decision row widened to R2-1; contract P1.2, P2.2, P4.4, P5.1, P5.3 amended.
- 2026-11-29 mac/SwitchboardTests/Profiles/ProfileConcurrencyTests.swift What: new test file for review round 3 bugs (R3-2 concurrent adoption, R3-3 unremovable empty folder, R3-4 case-variant chmod), seen failing first; ProfileManager became an actor with an explicit init. Why: fix test-first; round 3 passed (no high), its bugs are closed by verify without another round. Effect: 3 more tests; contract P5.2 and the change file's concurrency failure mode and case decision row amended.

## Open questions
-
