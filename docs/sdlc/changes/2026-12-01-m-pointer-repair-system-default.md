# Pointer repair follows System default again

## Why

**Request (verbatim):** "open app", then, asked about a bug its launch log showed, "Fix it now (Recommended)".

**Bug:** at the first real launch, the log read `Code pointer: the active account system has no usable profile;
pointer left`. PR #8 (`2026-11-30-l-doctor`, review fix CR-013) made `CodeProvider.pointerTarget(for:)` throw on a
store error and changed `repairNow` to `guard let target = (try? await pointerTarget(for: state)) ?? nil`. For System
default the target is `.some(nil)` (a valid target with no folder); `?? nil` collapses it to `nil`, which reads as
"no usable profile", so the repair never corrects a pointer while System default is active (contract K1.9). Proof:
`PointerRepairSystemDefaultTests` fails today. Root cause: flattening a double optional where `.some(nil)` carries
meaning; no test covered the repair with System default active.

## Decisions

| Decision | Ruled out | Why |
|---|---|---|
| `repairNow` reads the target with `do`/`catch` (a store error = no usable profile, as before PR #8) and keeps `.some(nil)` | changing `pointerTarget` to a three-case enum | The smallest fix; the doctor's `pointerHealth` already handles the double optional correctly |

## Acceptance criteria

- **AC-001** contract K1.9: with System default the stored active account and the pointer left at a profile, the
  repair writes the pointer back to System default and logs no "no usable profile" line.

## Acceptance tests

| AC | Test | Run |
|---|---|---|
| AC-001 | mac/SwitchboardTests/Providers/PointerRepairSystemDefaultTests.swift › PointerRepairSystemDefaultTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/PointerRepairSystemDefaultTests'` |

## Definition of Done

- [x] Finished items are ticked in docs/01-plan.md — Phase 4 fix line added and ticked
- [x] Decisions are logged in docs/log.md — the first launch and this fix
- [x] Behaviour changes land in contract/ first — n/a: restores contract K1.9 as written; no rule changed

## Must never break

- The repair still leaves the pointer alone for an account without a usable profile, and a store error still counts
  as no usable profile (as before PR #8).
- The doctor's pointer row (DR2.4) is unchanged.

## Out of scope

- Other findings from the first launch: none yet.

## Review

- **Recommended and chosen:** security and code, because `Risk: high` (`Providers/` is `areas.sensitive`); chosen by Tam with the fix ("Fix it now").
- **Verdicts:** security → `.sdlc/.work/findings/2026-12-01-m-pointer-repair-system-default/security-r1.md` PASS; code (built-in `code-review high --max-findings all`, my ratings) → `code-reviewer-r1.md` PASS.
- **Fixed:** the bug itself (AC-001, `PointerRepairSystemDefaultTests`); a redundant rename left in `repairNow` (CR-3).
- **Tickets:** with no Code active state stored, the doctor's pointer row says it follows System default without reading the pointer, and the repair leaves it (security SEC-001, code CR-1; pre-existing). The repair skips without a log line when the active state can't be read (CR-2, pre-existing).
- **Drift and manual checks:** none; found by Tam's first launch of the Debug build.
- **Security:** the only new write is an empty pointer while System default is the stored account, reached before any store read; owed rollbacks, store errors, removed-in-Orca and missing profiles still leave the pointer alone; no loop; no secrets in the log.
- **Lessons filed:** one line added to `docs/sdlc/recurring-defects.md` (flattening a meaningful `.some(nil)`).

