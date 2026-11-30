# 2026-11-30-m-global-shortcuts
Status: done
Process: 3
Change: docs/sdlc/changes/2026-11-30-m-global-shortcuts.md   (this feature's record for people)
Track: M   (sized up because: —; footprint: 12 files)
Risk: low
Top model: opus   (fable only if the user chose it)
Commands: test: (none recorded)
Started: 2026-11-30
Base: 625dc78
Owner: tammai.it@gmail.com
Tool: claude-code
Verified: 625dc78 tree 49adf9c4ac6da753b7e34f47b72c4c37e19eb2b0
Current: Stage 4 – Ship

## Stages
- [x] 1 Define   — the change file, the plan sections below
- [x] 2 Build
- [x] 3 Review   — the change file's ## Review
- [ ] 4 Ship     — PR: (Learn: knowledge, recurring-defects.md)

## How the build runs
inline: this session builds it, one part

## Handoff
- SwiftUI MenuBarExtra has no open API: the popover is opened by clicking the status item button found in NSApp.windows (class name contains NSStatusBarWindow)
- KeyboardShortcuts 3.1.0 is swift-tools 6.2 with MainActor default isolation; link it to the Switchboard app target only
- Row order = AppModel.accounts (provider.accounts(): System default first, hidden excluded): mac/SwitchboardShared/App/AppModel.swift:168

## Tasks
1. **Contract and spec** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006
   - Files: `contract/app.md`, `docs/SPEC.md`, `docs/DESIGN.md`
2. **Shortcut list and switch-by-position in the shared model** — AC-001 AC-002 AC-003 AC-004 AC-005
   - Files: `mac/SwitchboardShared/App/GlobalShortcut.swift`, `mac/SwitchboardShared/App/AppModelSwitch.swift`, `mac/SwitchboardShared/App/AppNotifications.swift`, `mac/SwitchboardTests/App/AppShortcutTests.swift`, `mac/SwitchboardTests/App/GlobalShortcutListTests.swift`
3. **Register shortcuts, open popover and panel, Settings recorders** — AC-006
   - Files: `mac/project.yml`, `mac/Package.resolved`, `mac/Switchboard/Platform/GlobalShortcuts.swift`, `mac/Switchboard/SwitchboardApp.swift`, `mac/Switchboard/UI/SettingsView.swift`
4. **Plan and log** — AC-006
   - Files: `docs/01-plan.md`, `docs/log.md`

## Public Surface
- dependency `KeyboardShortcuts 3.1.0` — AC-006
- export `GlobalShortcut` — AC-005
- export `AppModel.switchCode(toListPosition:)` — AC-001

## Test lock
- `mac/SwitchboardTests/App/AppShortcutTests.swift` sha256:b803444ed4b746319b73c8f0ab399e00811bf867d894549f74e6e4423bdc3153
- `mac/SwitchboardTests/App/GlobalShortcutListTests.swift` sha256:726b640bb3bc93a6d92068e7ea1360cfef5d3e70b096049dc2570abae3244e36

## Gate log
- 2026-11-30 Stage 1: pass — plan not stopped for approval: low-risk M
- 2026-11-30 Stage 2: pass
- 2026-11-30 review: ran code, UI (Public Surface not none; diff touches areas.ui), not asked: low risk
- 2026-11-30 Stage 3: fail — round 1: code CR-1,2,3,6,7 and UI-001,002 to fix (medium/low bugs in this change)
- 2026-11-30 Stage 2: pass
- 2026-11-30 Stage 3: fail — round 2: code CR-8 high (silent drop after failed launch), CR-10,11,12 low to fix
- 2026-11-30 Stage 2: pass
- 2026-11-30 Stage 3: pass — round 3 passed; fixing low CR-15..18, CR-21 before Ship
- 2026-11-30 Stage 2: pass
- 2026-11-30 Stage 3: pass

## Deviations
- 2026-11-30 test-change mac/SwitchboardTests/App/AppShortcutTests.swift What: AC-004 expects notification id shortcut, not switch. Why: code review CR-3, No account N must not replace the last switch summary; contract A7.3 updated.
- 2026-11-30 mac/SwitchboardShared/App/AppModel.swift, mac/SwitchboardTests/App/AppShortcutReviewR1Tests.swift What: comment fix and review-fix tests. Why: code review CR-1, CR-2, CR-3, CR-7. Effect: a shortcut that can't switch always says why, under its own notification id.

## Open questions
-
