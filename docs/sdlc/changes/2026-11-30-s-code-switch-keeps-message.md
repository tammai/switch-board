# A Code switch keeps other popover messages

## Why

**Request (verbatim):** "Desktop bugs first (Recommended)" — the fourth finding of the stray review of merge
`625dc78`: a successful Code switch wipes the popover's Desktop messages.

**Bug:** `AppModel.switchCode` sets `message = nil` after every successful switch. The popover has one message line,
which other features also use: the D6.4 launch-recovery text ("A Claude Desktop switch was interrupted and couldn't
be undone…"), `restoreFailed`, the read and usage problems. These recovery messages are never posted as
notifications, so one Code switch hides why every later Desktop action fails. Proof:
`AppMessageTests.aCodeSwitchKeepsTheDesktopRecoveryMessage` fails today. Root cause: the success path clears the
shared line instead of only its own earlier failure, unlike every other writer (the Desktop switch, the read and
usage problems, the VS Code line each clear only their own).

## Decisions

| Decision | Ruled out | Why |
|---|---|---|
| A successful Code switch clears the message only when it is a Code-switch failure (`Couldn't switch to …`) | a separate message field per feature | The smallest change that matches how every other writer already behaves |

## Acceptance criteria

- **AC-001** contract A3.2: a successful Code switch leaves a Desktop recovery message in the popover, and still clears
  an earlier Code-switch failure.

## Acceptance tests

| AC | Test | Run |
|---|---|---|
| AC-001 | mac/SwitchboardTests/App/AppMessageTests.swift › AppMessageTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/AppMessageTests'` |

## Definition of Done

- [x] Finished items are ticked in docs/01-plan.md — Phase 2 fix line added and ticked
- [x] Decisions are logged in docs/log.md — the fix
- [x] Behaviour changes land in contract/ first — contract/app.md A3.2

## Must never break

- A Code-switch failure message is cleared by the next successful Code switch.

## Out of scope

- A successful *Save as* on Desktop still replaces the message line with its own confirmation (reported with this
  finding; it shows a newer, more relevant line and the recovery state is then resolved by the save's own checks).
- `Network/Cookies` (needs spike S4).

## Review

No review ran: no trigger fired (low risk; no sensitive, UI or migration path; no public surface). AC-001 red then green (verify.py).
