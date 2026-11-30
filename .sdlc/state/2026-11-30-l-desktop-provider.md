# 2026-11-30-l-desktop-provider
Status: done
Process: 3
Change: docs/sdlc/changes/2026-11-30-l-desktop-provider.md   (this feature's record for people)
Track: L   (sized up because: several distinct parts: contract, file engine, provider actor, recovery, app wiring and UI; footprint: 18 files)
Risk: high   (copies Claude Desktop login files (secrets) and writes into Claude's data folder)
Top model: opus   (fable only if the user chose it)
Commands: test: (none recorded)
Started: 2026-11-30
Base: ca5b4a3
Owner: tammai.it@gmail.com
Tool: claude-code
Verified: ca5b4a3 tree 89a85d549cfa36d5d91aed5788eafade9f7d1b38
Current: Stage 4 – Ship

## Stages
- [x] 1 Define   — the change file, the plan sections below
- [x] 2 Build
- [x] 3 Review   — the change file's ## Review
- [ ] 4 Ship     — PR: (Learn: knowledge, recurring-defects.md)

## How the build runs
inline in this session

## Handoff
- SafeFS file pipeline and backups: mac/SwitchboardShared/Core/SafeFS.swift:331, SafeFSBackups.swift:401; Desktop backups get their own folder and retention (10), not SafeFS.backup
- Vault already stores desktop_login and active_state(surface desktop): Core/Vault.swift:103, VaultRecords.swift:70
- App composition: App/AppDependencies.swift (add desktopApp dependency + live impl in Switchboard/Platform), AppModelSwitch.swift for switch + notifications
- Code switching must stay untouched; Desktop never reads or writes the pointer

## Tasks
1. **Contract: contract/desktop.md, docs/schema.md backups row, SPEC 4b pointer** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-009 AC-010 AC-011 AC-012
   - Files: `contract/desktop.md`, `docs/schema.md`, `docs/SPEC.md`
2. **Login-item engine: shape check, move/copy/compare trees, Desktop backups + retention, snapshot replace** — AC-004 AC-005 AC-011
   - Files: `mac/SwitchboardShared/Providers/DesktopLoginFiles.swift`, `mac/SwitchboardShared/Core/FileSystemRoot.swift`
3. **DesktopProvider actor: switch, save login, sign in another, quit/open via DesktopAppControlling, journal + launch recovery, errors** — AC-001 AC-002 AC-003 AC-006 AC-007 AC-008 AC-009 AC-010
   - Files: `mac/SwitchboardShared/Providers/DesktopProvider.swift`, `mac/SwitchboardShared/Providers/DesktopApp.swift`, `mac/SwitchboardShared/Core/Vault.swift`
4. **App wiring and UI: dependency, AppModel desktop actions, notifications, Accounts row and footer, live NSRunningApplication controller** — AC-012
   - Files: `mac/SwitchboardShared/App/AppDependencies.swift`, `mac/SwitchboardShared/App/AppModel.swift`, `mac/SwitchboardShared/App/AppModelDesktop.swift`, `mac/SwitchboardShared/App/AppNotifications.swift`, `mac/SwitchboardShared/App/Presentation.swift`, `mac/Switchboard/UI/AccountsView.swift`, `mac/Switchboard/Platform/ClaudeDesktopApp.swift`, `mac/Switchboard/SwitchboardApp.swift`
5. **Tests** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-009 AC-010 AC-011 AC-012
   - Files: `mac/SwitchboardTests/Providers/DesktopSwitchTests.swift`, `mac/SwitchboardTests/Providers/DesktopQuitTests.swift`, `mac/SwitchboardTests/Providers/DesktopRestoreTests.swift`, `mac/SwitchboardTests/Providers/DesktopShapeTests.swift`, `mac/SwitchboardTests/Providers/DesktopRecoveryTests.swift`, `mac/SwitchboardTests/Providers/DesktopSaveLoginTests.swift`, `mac/SwitchboardTests/Providers/DesktopSecretTests.swift`, `mac/SwitchboardTests/App/AppDesktopTests.swift`, `mac/SwitchboardTests/Support/FakeDesktopApp.swift`
6. **Plan and log** — AC-001
   - Files: `docs/01-plan.md`, `docs/log.md`

## Public Surface
- export `DesktopAppControlling` — AC-002

## Test lock
- `mac/SwitchboardTests/App/AppDesktopTests.swift` sha256:133fe2d3ec6b1f6e021c19c2e25b4cebb7cc3c4f86bd03d5fc2140ac20c9c0ac
- `mac/SwitchboardTests/Providers/DesktopQuitTests.swift` sha256:32d94f864954b60ba37c1cbe95a8b6625809bfbf62fe74e46dd6217cfccab33e
- `mac/SwitchboardTests/Providers/DesktopRecoveryTests.swift` sha256:5bd898ed9359f5e073ac83018d2c70db9f37547988cb65ef42197d735c0d43a1
- `mac/SwitchboardTests/Providers/DesktopRestoreTests.swift` sha256:666eb13058b18bca58c8cad7100e11db04eee056129480ad8de48621f76259da
- `mac/SwitchboardTests/Providers/DesktopSaveLoginTests.swift` sha256:4dd28962dfdf51c381ba4d142035b0ffcba3a9ec6c93568dcaf585c42add4d2a
- `mac/SwitchboardTests/Providers/DesktopSecretTests.swift` sha256:007070ec297dda74ffafe0129d5bfcfb18d20fe1efbfbaf82c434b8183564779
- `mac/SwitchboardTests/Providers/DesktopShapeTests.swift` sha256:82989d695c2d0e9eb63989e6ed1549dbc8ec8ef1fae3bc1b7b56a9e84f124c69
- `mac/SwitchboardTests/Providers/DesktopSwitchTests.swift` sha256:1258490f21adff20ca894dbabf791d078af098b26f8148a7d1f66061793fc3e0

## Gate log
- 2026-11-30 Stage 1: pass — plan approved by Tam (Approve plan)
- 2026-11-30 Stage 2: pass
- 2026-11-30 review: ran security, code, UI (Risk high + areas.sensitive; L; areas.ui), self-chosen: L
- 2026-11-30 Stage 3: fail — round 1: security SEC-001..004, code CR-001..010,012,013, UI UI-001..004 to fix
- 2026-11-30 Stage 2: pass
- 2026-11-30 Stage 3: fail — round 2: security SEC-010, SEC-011 high; code and UI pass; low/medium bugs fixed in the same round
- 2026-11-30 Stage 2: pass
- 2026-11-30 Stage 3: pass — round 3 passed; fixing medium SEC-012 before Ship
- 2026-11-30 Stage 2: pass
- 2026-11-30 Stage 3: pass

## Deviations
- 2026-11-30 test-change mac/SwitchboardTests/Providers/Desktop*Tests.swift, mac/SwitchboardTests/App/AppDesktopTests.swift What: typealias H renamed Kit, two long lines wrapped, Data-to-String via String(bytes:encoding:); no assertion changed. Why: SwiftLint --strict (type_name, line_length, optional_data_string_conversion).
- 2026-11-30 test-change mac/SwitchboardTests/Support/FakeDesktopApp.swift What: open() records the call without making the fake Claude running. Why: a switch opens Claude, so every later switch in a test needed confirmation; tests that need Claude running set it. Effect: none on assertions.
- 2026-11-30 mac/SwitchboardTests/App/AppHarness.swift, mac/SwitchboardTests/App/LaunchSafetyTests.swift, contract/app.md What: harnesses pass the fake Desktop app; A1.2 names the D4.2 exception. Why: AppDependencies gained desktopApp; launch recovery writes into Claude's folder. Effect: none beyond that.
- 2026-11-30 test-change mac/SwitchboardTests/App/AppDesktopTests.swift What: lint-only edits (typealias H renamed Kit, long lines wrapped, Data-to-String conversion); no assertion changed. Why: SwiftLint --strict.
- 2026-11-30 test-change mac/SwitchboardTests/Providers/DesktopQuitTests.swift What: lint-only edits (typealias H renamed Kit, long lines wrapped, Data-to-String conversion); no assertion changed. Why: SwiftLint --strict.
- 2026-11-30 test-change mac/SwitchboardTests/Providers/DesktopRecoveryTests.swift What: lint-only edits (typealias H renamed Kit, long lines wrapped, Data-to-String conversion); no assertion changed. Why: SwiftLint --strict.
- 2026-11-30 test-change mac/SwitchboardTests/Providers/DesktopRestoreTests.swift What: lint-only edits (typealias H renamed Kit, long lines wrapped, Data-to-String conversion); no assertion changed. Why: SwiftLint --strict.
- 2026-11-30 test-change mac/SwitchboardTests/Providers/DesktopSaveLoginTests.swift What: lint-only edits (typealias H renamed Kit, long lines wrapped, Data-to-String conversion); no assertion changed. Why: SwiftLint --strict.
- 2026-11-30 test-change mac/SwitchboardTests/Providers/DesktopSecretTests.swift What: lint-only edits (typealias H renamed Kit, long lines wrapped, Data-to-String conversion); no assertion changed. Why: SwiftLint --strict.
- 2026-11-30 test-change mac/SwitchboardTests/Providers/DesktopShapeTests.swift What: lint-only edits (typealias H renamed Kit, long lines wrapped, Data-to-String conversion); no assertion changed. Why: SwiftLint --strict.
- 2026-11-30 test-change mac/SwitchboardTests/Providers/DesktopSwitchTests.swift What: lint-only edits (typealias H renamed Kit, long lines wrapped, Data-to-String conversion); no assertion changed. Why: SwiftLint --strict.
- 2026-11-30 mac/SwitchboardShared/Providers/DesktopJournalFiles.swift, mac/SwitchboardTests/Providers/DesktopReviewR1Tests.swift, mac/SwitchboardTests/App/AppDesktopReviewR1Tests.swift What: journal and helper extension split out of DesktopLoginFiles.swift; round-1 review tests in their own files. Why: SwiftLint file/type length; tests for the round-1 findings. Effect: none on behaviour beyond the fixes.
- 2026-11-30 Public surface What: DesktopError and the FileSystemRoot Desktop paths made internal (CR-006); the app target uses public AppModel.switchDesktop/saveDesktopLogin/signInAnotherDesktopAccount/confirmDesktopAction/cancelDesktopAction, desktopConfirmation, isDesktopBusy, DesktopConfirmation, AccountRow.isDesktopActive/canSwitchDesktop, AppDependencies.desktopApp and AppModel.live(desktopApp:) besides DesktopAppControlling. Why: the plan listed only DesktopAppControlling. Effect: none.
- 2026-11-30 mac/SwitchboardTests/Providers/DesktopReviewR2Tests.swift, mac/SwitchboardTests/App/AppDesktopReviewR2Tests.swift, mac/SwitchboardTests/App/PresentationTests.swift, contract/app.md What: round-2 review tests; the spoken row now says 'active in Code' (A5.1 and its PresentationTests expectation updated). Why: UI R2-002, D6.1 names each surface. Effect: VoiceOver wording only.

## Open questions
-
