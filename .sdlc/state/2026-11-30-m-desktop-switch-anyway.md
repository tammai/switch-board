# 2026-11-30-m-desktop-switch-anyway
Status: done
Process: 3
Change: docs/sdlc/changes/2026-11-30-m-desktop-switch-anyway.md   (this feature's record for people)
Track: M   (sized up because: —; footprint: 8 files)
Risk: high   (Desktop login items are credentials; Providers/ is areas.sensitive)
Top model: opus   (fable only if the user chose it)
Commands: test: (none recorded)
Started: 2026-11-30
Base: d9c148c
Owner: tammai.it@gmail.com
Tool: claude-code
Verified: d9c148c tree 4a6c235db37d1871af0e6cff9c98a166e97a19c7
Current: Stage 4 – Ship

## Stages
- [x] 1 Define   — the change file, the plan sections below
- [x] 2 Build
- [x] 3 Review   — the change file's ## Review
- [ ] 4 Ship     — PR: (Learn: knowledge, recurring-defects.md)

## How the build runs
inline: this session builds it, one part

## Handoff
- currentLoginNotSaved is thrown by checkSwitch (DesktopProvider) before and after the quit: mac/SwitchboardShared/Providers/DesktopProvider.swift checkSwitch
- The popover's confirmation dialog is generic (title, message, confirmTitle, action): mac/Switchboard/UI/AccountsView.swift:52; no view change needed

## Tasks
1. **Provider flag keepingUnsaved** — AC-001
   - Files: `mac/SwitchboardShared/Providers/DesktopProvider.swift`, `mac/SwitchboardTests/Providers/DesktopSwitchAnywayTests.swift`
2. **Switch Anyway question in the app model** — AC-002 AC-003
   - Files: `mac/SwitchboardShared/App/AppModelDesktop.swift`, `mac/SwitchboardTests/App/AppDesktopSwitchAnywayTests.swift`
3. **Contract, plan and log** — AC-001 AC-002 AC-003
   - Files: `contract/desktop.md`, `docs/01-plan.md`, `docs/log.md`

## Public Surface
- none

## Test lock
- `mac/SwitchboardTests/App/AppDesktopSwitchAnywayTests.swift` sha256:ad45a52cd929740e011b8978275a8cf6f1b4b033e1e96caca8a998db5109decc
- `mac/SwitchboardTests/Providers/DesktopSwitchAnywayTests.swift` sha256:f40f0f1ed47143d0991172196515ec363713904e7dbe47b917fab18b9c4c22de

## Gate log
- 2026-11-30 Stage 1: pass
- 2026-11-30 Stage 2: pass
- 2026-11-30 review: ran security, code (Risk high; areas.sensitive), chosen by Tam
- 2026-11-30 Stage 3: fail — round 1: security PASS; code CR-1 high (no reply warning), CR-3, CR-5 lows
- 2026-11-30 Stage 2: pass
- 2026-11-30 review: UI added in round 2 (the CR-5 fix touched areas.ui: AccountsView.swift), self-chosen by the trigger table
- 2026-11-30 Stage 3: pass — round 2 passed (code), UI passed; fixing CR-7..9, CR-11, UI-001,002,004,005 before Ship
- 2026-11-30 Stage 2: pass
- 2026-11-30 Stage 3: pass

## Deviations
- 2026-11-30 test-change mac/SwitchboardTests/App/AppDesktopSwitchAnywayTests.swift What: a test that the question warns of a stopped reply and the 10-backup limit and that Return doesn't confirm it. Why: review CR-1, CR-3, CR-5. The fix was applied in the same step as the test, so its failing-first proof is the red run at Base.
- 2026-11-30 mac/Switchboard/UI/AccountsView.swift What: the confirm button takes Return only when the question allows it (confirmIsDefault). Why: review CR-5. Effect: Switch Anyway? has no default button; other Desktop questions unchanged.
- 2026-11-30 no Save it first button What: the dialog's text points to Desktop › Save current Desktop login as instead of a button. Why: saving needs an account picked, which that menu does. Effect: differs from the option text Tam chose; ticket CR-4.
- 2026-11-30 test-change mac/SwitchboardTests/App/AppDesktopSwitchAnywayTests.swift What: a test with Claude running (one question, quit then open, backup folder named). Why: review CR-8, CR-11.

## Open questions
-
