# 2026-11-29-l-wiring-hardening
Status: done
Process: 3
Change: docs/sdlc/changes/2026-11-29-l-wiring-hardening.md   (this feature's record for people)
Track: L   (sized up because: three seams and five tickets across F3-F6; footprint: 22 files)
Risk: high   (Keychain token reads (secrets), untrusted feed files reaching a file path, sensitive areas Profiles/Integrations/Providers/Backends/Keychain)
Top model: opus   (fable only if the user chose it)
Commands: test: (none recorded)
Started: 2026-11-29
Base: 3903558
Owner: 
Tool: claude-code
Verified: 3903558 tree c0f10fac8423dc2ba14b6ebf535125bb3293b061
Current: Stage 4 – Ship

## Stages
- [x] 1 Define   — the change file, the plan sections below
- [x] 2 Build
- [x] 3 Review   — the change file's ## Review
- [ ] 4 Ship     — PR: (Learn: knowledge, recurring-defects.md)

## How the build runs
inline in this session (Worker rule 2: no helpers); one commit at Ship after the Base commit 3903558

## Handoff
- Baseline red: integration/phase-1 at 3d616b8 did not build (Filename StatusLineFeed.swift used twice; two types named StatusLineFeed). Task 1 renamed F3's reader to StatusLineUsageProvider and committed it as 3903558, which is this feature's Base and builds green (520 tests, lint clean).
- The shell wrapper hashes CLAUDE_CONFIG_DIR raw with trailing slashes removed: mac/SwitchboardShared/Integrations/HookScripts.swift:30-36; Pointer.write standardises: mac/SwitchboardShared/Core/Pointer.swift:42
- Pending-push rule reads newest 50 events: mac/SwitchboardShared/Providers/CodeProviderOrca.swift:54-60; adoption writes: mac/SwitchboardShared/Profiles/ProfileManager.swift:118-127
- Never touch Sessions/ or Platform/ (F7 in parallel). URLProtocol stub must also deliver the 302 response after wasRedirectedTo or a refused redirect hangs until timeout.

## Tasks
1. **Rename the feed reader so the branch builds (Base commit 3903558)** — AC-001
   - Files: `mac/SwitchboardShared/Usage/StatusLineUsageProvider.swift`
2. **One feed key and format; contract U2 and I3.4** — AC-001 AC-002
   - Files: `mac/SwitchboardShared/Usage/StatusLineUsageProvider.swift`, `mac/SwitchboardShared/Integrations/StatusLineFeed.swift`, `contract/usage.md`, `contract/integrations.md`, `mac/SwitchboardTests/Usage/StatusLineFeedTests.swift`, `mac/SwitchboardTests/Wiring/StatusLineEndToEndTests.swift`
3. **Orca usage provider, Keychain token provider, full source order** — AC-003 AC-004 AC-005
   - Files: `mac/SwitchboardShared/Backends/OrcaUsageSource.swift`, `mac/SwitchboardShared/Usage/UsageToken.swift`, `mac/SwitchboardShared/Usage/UsageMonitor.swift`, `mac/SwitchboardShared/Usage/RedStubs.swift`, `contract/usage.md`, `contract/backends.md`, `contract/profiles.md`, `mac/SwitchboardTests/Wiring/UsageWiringTests.swift`
4. **Vault transaction for adoption** — AC-006
   - Files: `mac/SwitchboardShared/Core/Vault.swift`, `mac/SwitchboardShared/Profiles/ProfileManager.swift`, `contract/code-provider.md`, `mac/SwitchboardTests/Wiring/TicketTests.swift`
5. **Vault query for the pending-push rule** — AC-007
   - Files: `mac/SwitchboardShared/Core/Vault.swift`, `mac/SwitchboardShared/Providers/CodeProviderOrca.swift`, `contract/code-provider.md`
6. **URLSessionHTTPClient refuses redirects; proxy client reuses it** — AC-008
   - Files: `mac/SwitchboardShared/Core/HTTPClient.swift`, `mac/SwitchboardShared/Usage/ProxyHTTPClient.swift`, `mac/SwitchboardShared/Usage/UsageEndpointPoller.swift`, `contract/usage.md`, `mac/SwitchboardTests/Wiring/HTTPClientRedirectTests.swift`
7. **KeychainClient.itemExists required** — AC-009
   - Files: `mac/SwitchboardShared/Core/Keychain.swift`, `mac/SwitchboardTests/Profiles/ProfileCredentialTests.swift`, `contract/code-provider.md`
8. **OrcaSync claimed by its CodeProvider** — AC-010
   - Files: `mac/SwitchboardShared/Backends/OrcaSync.swift`, `mac/SwitchboardShared/Providers/CodeProvider.swift`, `mac/SwitchboardShared/Providers/CodeProviderOrca.swift`, `contract/code-provider.md`, `contract/backends.md`

## Public Surface
- export `StatusLineUsageProvider` — AC-001
- export `OrcaUsageProvider` — AC-003
- export `KeychainUsageTokenProvider` — AC-004
- export `Vault.adopt(_:profile:releasing:)` — AC-006
- export `Vault.newestSucceededSwitch(surface:)` — AC-007
- export `URLSessionHTTPClient.init(configuration:delegate:)` — AC-008
- export `ProxyHTTPClient.client(proxy:)` — AC-008
- export `KeychainClient.itemExists (no default)` — AC-009
- export `OrcaSyncError.ownedByCodeProvider` — AC-010

## Test lock
- `mac/SwitchboardTests/Usage/StatusLineFeedTests.swift` sha256:4512340996c2e96257a3bc53c8d8aee60a4c343c9d7f0c2faa08e013a4beed43
- `mac/SwitchboardTests/Wiring/HTTPClientRedirectTests.swift` sha256:fdc216fef353c3152c732532e9182918b76812c6a59420a874fd6328643ce5fe
- `mac/SwitchboardTests/Wiring/StatusLineEndToEndTests.swift` sha256:80c179ba8228d7ed7bc4bde76eb2ada8ef59b835375f74b75cbdef47429fd382
- `mac/SwitchboardTests/Wiring/TicketTests.swift` sha256:9978aba431b504a1062e2528f62ac9414c766425dfa5c90cd6824aa0a70c7e6b
- `mac/SwitchboardTests/Wiring/UsageWiringTests.swift` sha256:bef05e1ebeecf7c03e91fd849adc76f9ca76a9d69a1682b95a3c95322568728d

## Gate log
- 2026-11-29 Stage 1: pass — plan self-approved (L): every F10 item (1 rename/one key/contracts/e2e, 2 orca+token providers/full order, 3 five tickets) maps to AC-001..010; no open questions; decisions settled by the note, the tickets, the code and sh's limits; nothing irreversible (no schema change, no public API removed)
- 2026-11-29 Stage 2: pass
- 2026-11-29 review: ran security and code (Security: Risk high, areas.sensitive Keychain/Profiles/Integrations/Providers/Backends; Code: L, Risk high, Public Surface not none), self-chosen: L
- 2026-11-29 Stage 3: fail — round 1: security PASS (SEC-001 medium confirmed by probe, SEC-002 low), code FAIL CR-1 CR-2; fixing CR-1/SEC-001, CR-2, probing CR-3 CR-4 CR-5, CR-7 test, SEC-002, FP-1..3
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: pass

## Deviations
- 2026-11-29 Base: 3903558 (the rename commit, Task 1), not 3d616b8. What: the rename was committed before state.py new. Why: 3d616b8 doesn't build, so neither the red step nor red --at Base could run there. Effect: the feature's diff starts after the rename; the rename commit is part of this feature's branch history.
- 2026-11-29 test-change mac/SwitchboardTests/Usage/StatusLineFeedTests.swift What: removed StatusLineFeedTests.fileNameIsSixteenHexOfTheNFCPathHash and pathSpellingsHashTheSame (they stated F3's NFC key, which contradicts the one key of U2.1/I3.4) and replaced them with StatusLineFeedKeyTests; after the lock that suite's reader test became theReaderLooksUpTheSharedKeyOfBothUnicodeForms and the decomposed-read test covers both Unicode forms. Why: Build found URL(fileURLWithPath:) decomposes a composed path, so a feed keyed on Orca's composed home was missed; the reader now looks both forms up.
- 2026-11-29 test-change mac/SwitchboardTests/Wiring/StatusLineEndToEndTests.swift What: added aComposedConfigDirSetOutsideSwitchboardIsRead. Why: the same Unicode-form finding, proven end to end through the real wrapper.
- 2026-11-29 test-change mac/SwitchboardTests/Wiring/HTTPClientRedirectTests.swift What: class func -> static func in the URLProtocol stub. Why: swiftlint static_over_final_class; no behaviour change.
- 2026-11-29 test-change mac/SwitchboardTests/Profiles/ProfileCredentialTests.swift What: F2's FailingKeychain implements itemExists (throws the same status its read did through the removed default). Why: the protocol default is gone (SEC-002); the behaviour every test saw is unchanged.
- 2026-11-29 docs/sdlc/changes/2026-11-29-l-wiring-hardening.md What: the one-key decision row, AC-001 and AC-002 now name the reader's both-Unicode-forms lookup and a composed path set outside Switchboard. Why: found in Build (Foundation decomposes file URL paths). Effect: contract U2.3 says the same.
- 2026-11-29 test-change mac/SwitchboardTests/Wiring/StatusLineEndToEndTests.swift What: aComposedConfigDirSetOutsideSwitchboardIsRead now builds the composed CLAUDE_CONFIG_DIR inside sh (printf octal escapes). Why: review round 1 probing showed Foundation's Process decomposes environment values, so the test was sending decomposed bytes and proved nothing about a composed path.
- 2026-11-29 mac/SwitchboardShared/Backends/OrcaSyncOwner.swift and mac/SwitchboardTests/Wiring/ReviewR1Tests.swift What: new files in fix round 1 (OrcaSyncError and OrcaSyncOwner moved out of OrcaSync.swift; the round-1 review tests). Why: OrcaSync.swift passed swiftlint's 400-line file limit; review fixes get their own test file. Effect: Task 8 and the review round own them. Also: Task 3 lists mac/SwitchboardShared/Usage/RedStubs.swift, the red-step stub file deleted in Build (FP-4).
- 2026-11-29 mac/SwitchboardShared/Usage/UsageProvider.swift What: UsageTarget gains an optional configDirPath (the config dir's stored text). Why: code review CR-3, confirmed by a probe: a file URL can't carry a path that mixes Unicode forms, so its feed file was never found. Effect: F8 should fill it from CodeProfile.configDir; nil keeps the old lookup.

## Open questions
-
