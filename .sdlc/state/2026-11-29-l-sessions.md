# 2026-11-29-l-sessions
Status: done
Process: 3
Change: docs/sdlc/changes/2026-11-29-l-sessions.md   (this feature's record for people)
Track: L   (sized up because: registry, restart planner, platform protocols and actions are distinct parts; footprint: 25 files)
Risk: high   (untrusted hook-file text reaches a shell command and AppleScript; signals to user processes)
Top model: opus   (fable only if the user chose it)
Commands: test: (none recorded)
Started: 2026-11-29
Base: dd70b64
Owner: 
Tool: claude-code
Verified: dd70b64 tree 519c202891c9752a2fa0dd504457d0afdde03d0b
Current: Stage 4 – Ship

## Stages
- [x] 1 Define   — the change file, the plan sections below
- [x] 2 Build
- [x] 3 Review   — the change file's ## Review
- [ ] 4 Ship     — PR: (Learn: knowledge, recurring-defects.md)

## How the build runs
inline, one part: one module, shared fakes

## Handoff
- F5 hook file format: contract/integrations.md I4.4; claudePid is the hook's PPID [verify S9]
- realPath(_:) in mac/SwitchboardShared/Profiles/ClaudeKeychainNaming.swift:52 is internal and reusable
- FakeClock.sleep advances instantly: wait loops must be bounded by time, not iterations

## Tasks
1. **Contract** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-009 AC-010 AC-011
   - Files: `contract/sessions.md`
2. **Platform protocols and thin real implementations** — AC-003 AC-005 AC-010
   - Files: `mac/SwitchboardShared/Platform/ProcessScanner.swift`, `mac/SwitchboardShared/Platform/ProcessSignaller.swift`, `mac/SwitchboardShared/Platform/TerminalController.swift`
3. **Registry** — AC-001 AC-002 AC-003
   - Files: `mac/SwitchboardShared/Sessions/RunningSession.swift`, `mac/SwitchboardShared/Sessions/SessionHookFile.swift`, `mac/SwitchboardShared/Sessions/SessionRegistry.swift`
4. **Restart planner, restarter and move** — AC-004 AC-005 AC-006 AC-007 AC-008
   - Files: `mac/SwitchboardShared/Sessions/RestartPlanner.swift`, `mac/SwitchboardShared/Sessions/SessionRestarter.swift`, `mac/SwitchboardShared/Sessions/GracefulExit.swift`, `mac/SwitchboardShared/Sessions/ResumeCommand.swift`
5. **Stop, focus, copy resume command** — AC-009 AC-010 AC-011
   - Files: `mac/SwitchboardShared/Sessions/SessionActions.swift`
6. **Tests** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-009 AC-010 AC-011
   - Files: `mac/SwitchboardTests/Sessions/SessionTestSupport.swift`, `mac/SwitchboardTests/Sessions/SessionFileTests.swift`, `mac/SwitchboardTests/Sessions/SessionLifecycleTests.swift`, `mac/SwitchboardTests/Platform/ProcessScanTests.swift`, `mac/SwitchboardTests/Sessions/RestartPlannerTests.swift`, `mac/SwitchboardTests/Sessions/SessionRestartTests.swift`, `mac/SwitchboardTests/Sessions/SessionReRestartTests.swift`, `mac/SwitchboardTests/Sessions/SessionAskTests.swift`, `mac/SwitchboardTests/Sessions/SessionMoveTests.swift`, `mac/SwitchboardTests/Sessions/SessionStopTests.swift`, `mac/SwitchboardTests/Platform/TerminalControllerTests.swift`, `mac/SwitchboardTests/Sessions/ResumeCommandTests.swift`

## Public Surface
- export `SessionRegistry` — AC-001
- export `RunningSession` — AC-001
- export `SessionRestarter` — AC-005
- export `SessionActions` — AC-009
- export `ProcessScanner` — AC-003
- export `ProcessSignaller` — AC-005
- export `TerminalController` — AC-010

## Test lock
- `mac/SwitchboardTests/Platform/ProcessScanTests.swift` sha256:11ccf86c7eb909e39e637ea62b92830705fcc46af3ad545e647117ef45033f6f
- `mac/SwitchboardTests/Platform/TerminalControllerTests.swift` sha256:65d2cc2322e6cc630bde38ce36f406b786dba083e08c02fbbf8c9f95daa253cc
- `mac/SwitchboardTests/Sessions/RestartPlannerTests.swift` sha256:aac1a34c39054fb68abe2754739ab13e03dacb39d813d01c670403872520926f
- `mac/SwitchboardTests/Sessions/ResumeCommandTests.swift` sha256:27ffcd1e3962e8c851b4e6944e936e9b70569930da24fbbdfdacb0b9e44d7186
- `mac/SwitchboardTests/Sessions/SessionAskTests.swift` sha256:6ee34ce4cff2d9697f60a364b80f6decbb0691e2dc296020e0ed0af51de0e460
- `mac/SwitchboardTests/Sessions/SessionFileTests.swift` sha256:00795d76cacc8476c05ef50604f29ac8dc6229f8af603d13fc64e84fa0e75872
- `mac/SwitchboardTests/Sessions/SessionLifecycleTests.swift` sha256:71bde40de1cb3fae818cfe179b2654b4d415c1a3b709a0bc965aec441c3acf4f
- `mac/SwitchboardTests/Sessions/SessionMoveTests.swift` sha256:3c93d680042414d8a5ba1d60f3bb6df42e30959a5c43d4e0f2f00df084566c97
- `mac/SwitchboardTests/Sessions/SessionReRestartTests.swift` sha256:8b7cd6bce9cc3385fdaebe51abb48b95fa6ebd5212d7b064a969f557230cf48b
- `mac/SwitchboardTests/Sessions/SessionRestartTests.swift` sha256:6b10a5e8567cca73ffce01a758b79f3fbda43be1f540345efc214a6679470fcb
- `mac/SwitchboardTests/Sessions/SessionStopTests.swift` sha256:4decf45901a66aa54c68231742a68d638b19cfaa880491e59f68a711abbad715

## Gate log
- 2026-11-29 Stage 1: pass — plan self-approved (L): every F7 row/note item maps to an AC (registry AC-001..003, planner AC-004..007, move AC-008, stop AC-009, focus AC-010, resume AC-011); no open questions; decisions settled by SPEC 4e/4f, playbook, constitution and the brief (target as parameter); nothing irreversible
- 2026-11-29 review: ran code + security (Code: L, risk high, public surface; Security: risk high, untrusted hook-file text reaches a shell command and AppleScript), self-chosen: L
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: fail — review r1: code FAIL CR-1 CR-2 CR-3 CR-4 CR-9; security FAIL SEC-001 SEC-002 SEC-003; fixing test-first with CR-5 CR-6 CR-7 CR-10/SEC-007 CR-11 CR-12 CR-13 CR-14 CR-15 SEC-004 SEC-005 SEC-006 in passing
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: fail — review r2: code FAIL R2-1; security FAIL SEC2-001 (one class: non-app hosts counted as other); fixing test-first with R2-2 R2-3 R2-4/SEC2-002 R2-5 R2-6 R2-7 R2-8 R2-9 SEC2-004 SEC2-005 CR-6 test in passing
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: pass — review r3: code PASS, security PASS; fixing medium M3-1/SEC3-001 (fresh row before the signal must pass the safety rules) test-first, with F3-1 naming; verify closes it
- 2026-11-29 Stage 2: pass — M3-1/SEC3-001 fixed test-first (aSessionThatBecomesOffLimitsDuringTheCheckIsNeverSignalled), verify PASS; round 3 reports already PASS
- 2026-11-29 Stage 3: pass

## Deviations
- 2026-11-29 contract/sessions.md What: new contract file outside F7's Owns list. Why: provider-behaviour.md is F1's and F6 edits contract/ in parallel; Worker rule 4 allows a new file that is the feature's in spirit (F5 did the same with integrations.md). Effect: the coordinator may link it from provider-behaviour.md at merge.
- 2026-11-29 test-change mac/SwitchboardTests/Sessions/SessionFileTests.swift What: allSatisfy(\.key) written as a closure (a Swift Testing macro can't expand a key path there), lines wrapped, a field renamed (at → time), the malformed-field switch turned into a table. Why: compile error and swiftlint --strict (line_length, identifier_name, cyclomatic_complexity); no assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Sessions/SessionLifecycleTests.swift What: allSatisfy(\.key) written as a closure (a Swift Testing macro can't expand a key path there), lines wrapped, a field renamed (at → time), the malformed-field switch turned into a table. Why: compile error and swiftlint --strict (line_length, identifier_name, cyclomatic_complexity); no assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Sessions/RestartPlannerTests.swift What: allSatisfy(\.key) written as a closure (a Swift Testing macro can't expand a key path there), lines wrapped, a field renamed (at → time), the malformed-field switch turned into a table. Why: compile error and swiftlint --strict (line_length, identifier_name, cyclomatic_complexity); no assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Sessions/SessionRestartTests.swift What: allSatisfy(\.key) written as a closure (a Swift Testing macro can't expand a key path there), lines wrapped, a field renamed (at → time), the malformed-field switch turned into a table. Why: compile error and swiftlint --strict (line_length, identifier_name, cyclomatic_complexity); no assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Platform/ProcessScanTests.swift What: one line wrapped. Why: swiftlint --strict line_length; no assertion changed.
- 2026-11-29 mac/SwitchboardShared/Sessions/ResumeCommand.swift mac/SwitchboardShared/Sessions/GracefulExit.swift What: helpers in their own files as the plan named them. Why: —. Effect: none.
- 2026-11-29 test-change mac/SwitchboardTests/Sessions/RestartPlannerTests.swift mac/SwitchboardTests/Sessions/SessionRestartTests.swift mac/SwitchboardTests/Sessions/SessionReRestartTests.swift mac/SwitchboardTests/Sessions/SessionAskTests.swift mac/SwitchboardTests/Sessions/SessionMoveTests.swift What: SessionRestarter's constructor gains root: testRoot. Why: review CR-3 (a ~/.claude target is System default) needs the home; no assertion changed.
- 2026-11-29 mac/SwitchboardTests/Sessions/ReviewRound1Tests.swift What: new test file for review round 1 (CR-1..CR-4, CR-7, CR-9..CR-13, SEC-001..SEC-007). Why: fix test-first; not named in a task. Effect: none on the ACs.
- 2026-11-29 Public Surface What: also public: ScannedProcess, PSProcessScanner, GracefulSignal, POSIXSignaller, TerminalKind, TerminalTab, FocusTarget, RelaunchTarget, ControlResult, AppleScriptTerminalController, SessionState, SessionPlace, SessionConfigDir, SessionSwitch, SessionSwitchReport, SwitchSessionsResult, SessionTarget, NotTouchedReason, RestartOutcome, StopOutcome. Why: the three real implementations are the composition root's (F8), the rest appear in the listed exports' signatures (review CR-5). Effect: F8 and F9 use them.
- 2026-11-29 TerminalController.prepare(_:) What: a fourth protocol method, checking the relaunch target before any signal. Why: review CR-4. Effect: F8's composition root passes AppleScriptTerminalController unchanged.
- 2026-11-29 test-change mac/SwitchboardTests/Sessions/SessionAskTests.swift What: SessionRestarter's constructor gains root: testRoot. Why: review CR-3; no assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Sessions/SessionMoveTests.swift What: SessionRestarter's constructor gains root: testRoot. Why: review CR-3; no assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Sessions/SessionReRestartTests.swift What: SessionRestarter's constructor gains root: testRoot. Why: review CR-3; no assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Sessions/SessionRestartTests.swift What: SessionRestarter's constructor gains root: testRoot. Why: review CR-3; no assertion changed.
- 2026-11-29 test-change mac/SwitchboardTests/Platform/ProcessScanTests.swift What: the 'other' host example is now an app bundle (kitty.app) and a Claude under sshd's own shell is place unknown (still remote). Why: review R2-1/SEC2-001: only an app bundle without a tty is a terminal emulator; a daemon host is unknown. The assertions follow the decided rule, not weakened.
- 2026-11-29 mac/SwitchboardTests/Sessions/SessionHostTests.swift mac/SwitchboardTests/Sessions/SessionSafetyTests.swift What: SessionHostTests is new for review round 2 (R2-1, R2-2, R2-6, R2-7, R2-8, R2-5, SEC2-001, SEC2-004, SEC2-005, CR-6); ReviewRound1Tests.swift was renamed SessionSafetyTests.swift (R2-9) and its two-files test now expects the R2-4/SEC2-002 rule. Why: fix test-first; not named in a task. Effect: none on the ACs.
- 2026-11-29 test-change mac/SwitchboardTests/Sessions/SessionReRestartTests.swift What: a /// comment on a private helper became //. Why: review F3-1 (doc comments only on exported API); no code or assertion changed.

## Open questions
-
