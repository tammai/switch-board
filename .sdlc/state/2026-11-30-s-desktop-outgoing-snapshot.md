# 2026-11-30-s-desktop-outgoing-snapshot
Status: done
Process: 3
Track: M   (footprint: 4 files)
Risk: high
Top model: opus
Base: 637700c
Owner: tammai.it@gmail.com
Tool: claude-code
Verified: 637700c tree 532d4ec52bc332721d5ae2272db03b099621061e
Current: Stage 4 – Ship

## Tasks
1. **Keep the replaced outgoing snapshot; skip it when signed out** — AC-001 AC-002
   - Files: `mac/SwitchboardShared/Providers/DesktopProvider.swift`, `mac/SwitchboardShared/Providers/DesktopLoginFiles.swift`, `contract/desktop.md`, `mac/SwitchboardTests/Providers/DesktopOutgoingSnapshotTests.swift`
2. **Plan and log** — AC-001
   - Files: `docs/log.md`, `docs/01-plan.md`

## Public Surface
- none

## Test lock
- `mac/SwitchboardTests/Providers/DesktopOutgoingSnapshotTests.swift` sha256:64054dab65d905443da6ae91fc9c5049868109deab18f1d4d1d649e8cdb5c38a

## Gate log
- 2026-11-30 Stage 1: pass
- 2026-11-30 Stage 2: pass
- 2026-11-30 review: ran security, code (Risk high; areas.sensitive), chosen by Tam
- 2026-11-30 Stage 3: fail — round 1: security SEC-001, code CR-1..3 high (design changed by Tam: per-account previous copy), CR-4, CR-6
- 2026-11-30 Stage 2: pass
- 2026-11-30 Stage 3: fail — round 2: security SEC-005 high, code CR-7..9 high: outgoing save moved last, recorded in outgoing.json, undone exactly by rollback and recovery
- 2026-11-30 Stage 2: pass
- 2026-11-30 Stage 3: fail — round 3: security PASS; code CR-14 high (undo not exact without a snapshot), lows CR-15..19
- 2026-11-30 Stage 2: pass
- 2026-11-30 Stage 3: pass — round 4 passed (code); fixing medium CR-20 and lows before Ship
- 2026-11-30 Stage 2: pass
- 2026-11-30 Stage 3: pass

## Deviations
- 2026-11-30 track and risk What: sized up from S/low to M/high. Why: Providers/ is areas.sensitive (sdlc-sensitive rule: at least M, always a security review) and Desktop login items are credentials. Effect: plan approval asked before the fix; security review after the build.
- 2026-11-30 test-change mac/SwitchboardTests/Providers/DesktopOutgoingSnapshotTests.swift What: AC-001 expects the previous copy in desktop-previous/<A>/ instead of the backup's snapshot/; AC-003..AC-005 and a backup-survival test added. Why: Tam chose a per-account previous copy after review CR-1..3, SEC-001.
- 2026-11-30 design and files What: outgoing save moves A's snapshot to desktop-previous/<A>/ (FileSystemRoot.desktopPreviousDir, DesktopLoginFiles, DesktopProvider swap/rollback/recovery). Why: Tam's choice after review. Effect: contract D2.3, D2.4, D3.2, D3.3, D3.5, D4.2 updated.
- 2026-11-30 docs/schema.md What: desktop-previous row. Why: new folder (D2.4). Effect: none in code.
- 2026-11-30 mac/SwitchboardShared/Core/FileSystemRoot.swift What: desktopPreviousDir. Why: the per-account previous copy (D2.4) Tam chose. Effect: one new folder under Application Support.
- 2026-11-30 mac/SwitchboardShared/Providers/DesktopPreviousSnapshots.swift What: the previous-copy functions in their own file. Why: DesktopLoginFiles.swift passed SwiftLint's 400-line limit. Effect: none in behaviour.
- 2026-11-30 test-change mac/SwitchboardTests/Providers/DesktopOutgoingSnapshotTests.swift What: AC-006..AC-009 tests and two helpers added. Why: review round 2 (CR-7..9, CR-11, SEC-005).
- 2026-11-30 mac/SwitchboardTests/Providers/DesktopReviewR2Tests.swift, mac/SwitchboardTests/App/AppDesktopReviewR2Tests.swift What: the journal-not-removed tests make Application Support read-only at .outgoingSaved instead of .activeSaved. Why: the outgoing save is now the swap's last step and writes there; the tests mean the last step before the journal is removed. Effect: same assertions.
- 2026-11-30 test-change mac/SwitchboardTests/Providers/DesktopOutgoingSnapshotTests.swift What: AC-006..009 tests added after AC-001..005's red. Why: review round 2.
- 2026-11-30 mac/SwitchboardTests/Providers/DesktopReviewR1Tests.swift, mac/SwitchboardTests/Providers/DesktopOutgoingUndoTests.swift What: SEC-002 test stops after the last item moved (.itemMoved(IndexedDB)) instead of .outgoingSaved; new review-fix tests. Why: .outgoingSaved now comes after copy-in; review round 3 (CR-14, CR-16, CR-17, CR-19). Effect: the pre-copy interrupted state is tested again.
- 2026-11-30 mac/SwitchboardTests/Providers/DesktopRecoveryTests.swift What: every-step kill tests also check A's snapshot and previous copy, with an older previous copy present. Why: review round 4 CR-23. Effect: stronger assertions only.

## Open questions
-
