# 2026-11-29-l-integrations
Status: done
Process: 3
Change: docs/sdlc/changes/2026-11-29-l-integrations.md   (this feature's record for people)
Track: L   (sized up because: four distinct integrations plus shared install records; footprint: 22 files)
Risk: high   (untrusted hook input reaches a file path; edits of the user's shell rc, Claude and VS Code settings)
Top model: opus   (fable only if the user chose it)
Commands: test: (none recorded)
Started: 2026-11-29
Base: fcdb053
Owner: 
Tool: claude-code
Verified: fcdb053 tree c08f425412f262e35dcd22b992a73ec87bd40741
Current: Stage 4 – Ship

## Stages
- [x] 1 Define   — the change file, the plan sections below
- [x] 2 Build
- [x] 3 Review   — the change file's ## Review
- [ ] 4 Ship     — PR: (Learn: knowledge, recurring-defects.md)

## How the build runs
inline, one part: the four integrations share one module, one test target and the install-record helper

## Handoff
- SafeFS (mac/SwitchboardShared/Core/SafeFS.swift) is F1's and not editable here; its internal originalFile(_:in:), readData and Backup memberwise init are reachable from the same module
- Shell tests run /bin/zsh -f and /bin/bash --norc --noprofile through SystemProcessRunner with an explicit environment (HOME = temp, PATH = stub bin + /usr/bin:/bin:/usr/sbin:/sbin); SystemProcessRunner gives stdin /dev/null, so payloads are piped inside a /bin/sh -c command
- plutil needs a JSON seed like {"version":1}: a bare {} file is read as OpenStep and -insert fails
- fish is not installed here; the fish runtime test is enabled only when /opt/homebrew/bin/fish or /usr/local/bin/fish exists

## Tasks
1. **Contract and fixtures** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-009 AC-010 AC-011
   - Files: `contract/integrations.md`, `contract/fixtures/integrations/usage-feed.json`, `contract/fixtures/integrations/session.json`, `contract/fixtures/integrations/statusline-payload.json`
2. **Common protocol, records, pins, exact restore** — AC-005 AC-011
   - Files: `mac/SwitchboardShared/Integrations/OptInIntegration.swift`, `mac/SwitchboardShared/Integrations/IntegrationRecords.swift`, `mac/SwitchboardShared/Integrations/ExactRestore.swift`
3. **Shell function and rc blocks** — AC-001 AC-002 AC-003
   - Files: `mac/SwitchboardShared/Integrations/ShellHook.swift`, `mac/SwitchboardShared/Integrations/ShellScripts.swift`
4. **VS Code environment** — AC-004 AC-005
   - Files: `mac/SwitchboardShared/Integrations/VSCodeEnv.swift`
5. **statusLine wrapper and feed** — AC-006 AC-007
   - Files: `mac/SwitchboardShared/Integrations/StatusLineFeed.swift`, `mac/SwitchboardShared/Integrations/HookScripts.swift`
6. **Session hooks** — AC-008 AC-009 AC-010
   - Files: `mac/SwitchboardShared/Integrations/SessionHooks.swift`
7. **Tests** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-009 AC-010 AC-011
   - Files: `mac/SwitchboardTests/Integrations/IntegrationTestSupport.swift`, `mac/SwitchboardTests/Integrations/ShellHookTests.swift`, `mac/SwitchboardTests/Integrations/ShellFunctionTests.swift`, `mac/SwitchboardTests/Integrations/VSCodeEnvTests.swift`, `mac/SwitchboardTests/Integrations/ExactRestoreTests.swift`, `mac/SwitchboardTests/Integrations/StatusLineTests.swift`, `mac/SwitchboardTests/Integrations/SessionHooksTests.swift`, `mac/SwitchboardTests/Integrations/IntegrationStatusTests.swift`

## Public Surface
- export `OptInIntegration` — AC-011
- export `ShellHookIntegration` — AC-001
- export `VSCodeEnvIntegration` — AC-004
- export `StatusLineFeedIntegration` — AC-006
- export `SessionHooksIntegration` — AC-008
- export `StatusLineFeed.feedFile` — AC-007

## Test lock
- `mac/SwitchboardTests/Integrations/ExactRestoreTests.swift` sha256:59ca4c2b225b23e8481e935882df01faa29bf140d60307b466603f9e7834eb81
- `mac/SwitchboardTests/Integrations/IntegrationStatusTests.swift` sha256:1447f41fb49d2b9e49ee4b0a0a9a9de14e3efddabece4e364d10c14176359d37
- `mac/SwitchboardTests/Integrations/SessionHooksTests.swift` sha256:785ee7182ffe653c14cdd78a719a91ea0b271b71d4ef5c1206d71b9d19ed111a
- `mac/SwitchboardTests/Integrations/ShellFunctionTests.swift` sha256:dcf0873ec6fc1ca441a6d21ecc8e6751d053c6f2314ade7a71a12b4000dba5e0
- `mac/SwitchboardTests/Integrations/ShellHookTests.swift` sha256:f0b3a439ef91563e691729df291fca922587f6a25f48cada2a993278a9c139e3
- `mac/SwitchboardTests/Integrations/StatusLineTests.swift` sha256:d223a0cbffb6008ab81fc1cd9a5efeb812ede066cf5c8b4fe52c40e20f8d50c2
- `mac/SwitchboardTests/Integrations/VSCodeEnvTests.swift` sha256:8d7f47f3a525d11f1efb14c9473efa61f948a8504381abd1cae2245063390622

## Gate log
- 2026-11-29 Stage 1: pass — plan self-approved (L): every F5 note item and both §4a F5 tickets map to an AC; no open questions; decisions settled by the plan, SPEC, playbook and constitution (Decisions table); no proposal kept, nothing irreversible (every edit opt-in, backed up, uninstallable)
- 2026-11-29 Stage 2: pass
- 2026-11-29 review: ran code + security (Code: L, risk high, public surface; Security: risk high, areas.sensitive Integrations, untrusted hook input reaches a file path), self-chosen: L
- 2026-11-29 Stage 3: fail — review r1: code FAIL H1 H2 H3 H4 M1 M2; security FAIL SEC-001 SEC-002 SEC-003; fixing test-first with M3/SEC-006 M4 L8 SEC-008 F1 F2 L6 in passing
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: fail — review r2: code FAIL R2-H1 (fish read); security PASS; fixing R2-H1 with R2-M1, R2-L1/R2-3, R2-L2, R2-L3, R2-L5, R2-L6, R2-1 test-first
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: fail — review r3: code FAIL R3-H1 (fish count with trailing newline); fixing with R3-L1 and contract rewrap
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: pass

## Deviations
- 2026-11-29 contract/integrations.md What: new contract file outside F5's Owns list. Why: contract/provider-behaviour.md is F1's and F2-F4 edit contract/ in parallel; Worker rule 4 allows a new file that is the feature's in spirit. Effect: the coordinator may link it from provider-behaviour.md at merge.
- 2026-11-29 brief What: the dispatched task text said F1 in its body. Why: template error, corrected by the coordinator (msg_4a5b23851f3a). Effect: built F5 only.
- 2026-11-29 test-change ShellHookTests.swift ExactRestoreTests.swift StatusLineTests.swift SessionHooksTests.swift IntegrationStatusTests.swift What: line wraps, a renamed loop variable and dropped trailing commas. Why: swiftlint --strict (line_length, identifier_name, trailing_comma); no assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Integrations/ShellHookTests.swift What: line wraps, a renamed loop variable, dropped trailing commas. Why: swiftlint --strict (line_length, identifier_name, trailing_comma); no assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Integrations/ExactRestoreTests.swift What: line wraps, a renamed loop variable, dropped trailing commas. Why: swiftlint --strict (line_length, identifier_name, trailing_comma); no assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Integrations/StatusLineTests.swift What: line wraps, a renamed loop variable, dropped trailing commas. Why: swiftlint --strict (line_length, identifier_name, trailing_comma); no assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Integrations/SessionHooksTests.swift What: line wraps, a renamed loop variable, dropped trailing commas. Why: swiftlint --strict (line_length, identifier_name, trailing_comma); no assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Integrations/IntegrationStatusTests.swift What: line wraps, a renamed loop variable, dropped trailing commas. Why: swiftlint --strict (line_length, identifier_name, trailing_comma); no assertion changed.
- 2026-11-29 mac/SwitchboardTests/Integrations/ReviewFindingTests.swift What: new test file for review round 1 (H1-H4, M1-M4, L8, SEC-001-003, SEC-006). Why: fix test-first; not named in a task. Effect: none on the ACs.
- 2026-11-29 mac/SwitchboardTests/Integrations/ReviewRound2Tests.swift What: new test file for review round 2 (R2-H1 fish, R2-M1, R2-L1..L3, R2-L5, R2-L6, and a closed-stdin hang it found). Why: fix test-first; not named in a task. Effect: ShellHookIntegration.store and IntegrationStore.safeFS became internal vars so the R2-M1 test can set SafeFS's afterWrite seam.
- 2026-11-29 Public Surface What: IntegrationStatus, IntegrationError and the StatusLineFeed enum are public too, beside the exports listed. Why: the protocol's methods return and throw them, and F3 needs the feed path (review L5). Effect: F3, F6 and F8 use them.

## Open questions
-
