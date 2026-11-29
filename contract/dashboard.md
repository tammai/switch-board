# Sessions dashboard (contract)

What the Sessions tab and the pop-out Sessions panel show and do (F9). It builds on `sessions.md` (SR1–SR4: the
registry, *Move*, *Stop*, *Focus*, the resume command) and `app.md` (A4.3: the registry's stream feeds the tab and the
badge). The logic is `SessionsDashboard` (`mac/SwitchboardShared/App/`), an `@Observable` model without SwiftUI;
views only bind to it. Each rule names its test (`mac/SwitchboardTests/App/<File>` › suite).
Sources: `docs/SPEC.md` §4f, §6; `docs/03-playbook.md` (Sessions dashboard); `docs/DESIGN.md` §5, §8, §12.

## D1 Rows

- **D1.1** One row per registry row (SR1), every refresh. Account: the label of the account whose id the row names, with
  its identity colour; no id (a scan-only row, an unknown config dir) → `Unknown account`, no colour. Project: the
  last path component of `cwd`, with every control, format (e.g. right-to-left override) and line or paragraph
  separator character replaced by a space; no `cwd` → `Unknown folder`. Where: `Terminal`, `iTerm2`, `VS Code`, `Orca`, `Other`,
  `Unknown`, followed by ` · <tty>` when the row has a tty. Started and last activity as `HH:mm` (none when absent).
  → `SessionsDashboardTests` › SessionsRowTests
- **D1.2** State text and symbol (DESIGN §8): `Working` (`circle.fill`), `Idle` (`moon.zzz`), `Needs you`
  (`exclamationmark.bubble.fill`), `Ended unexpectedly` (`exclamationmark.triangle`), `No hooks` (`questionmark.circle`,
  a scan-only row). → SessionsRowTests
- **D1.3** Title, model, context and cost are never guessed: they need per-session data Switchboard doesn't read yet
  (sessions.md, S11), so they are empty. A scan-only row says `Started before session hooks were on: restart it for
  full details.` (SPEC §4f); any other row's empty cells say `Not available yet.` A scan-only row's hint is visible text,
  not only a tooltip. With *Show session titles* off the title column is not shown. → SessionsRowTests
- **D1.4** Accessibility label: `<project>, <state>, <account>, <where>` (DESIGN §12). → SessionsRowTests

## D2 Grouping, filter, search

- **D2.1** Group by account (default), project or state. Account groups follow the account list's order (System
  default first), then `Unknown account`. Project groups are keyed by the full `cwd` and titled by its folder name,
  sorted by that name, `Unknown folder` last. State groups: Needs you, Working, Idle, No hooks, Ended unexpectedly.
  Empty groups are not shown. Inside a group rows sort by project name, then id. → `SessionsDashboardTests` ›
  SessionsGroupingTests
- **D2.2** *Needs you* filter: only `needs_you` rows. Search: rows whose project name or (when titles show) title
  contains the text, ignoring case and diacritics; blank text matches all. Filter and search combine.
  → SessionsGroupingTests
- **D2.3** The "needs you" chip reads `Needs you · N` while the filter is off and `Only needs you · N` while it is
  on. The "needs you" count (badge and chip) is the number of `needs_you` rows, whatever the filter or search
  (SR1.7). The menu bar icon's badge uses the same count. → SessionsGroupingTests, `SessionsDashboardAppTests` ›
  SessionsDashboardAppTests

## D3 Which actions a row offers

- **D3.1** Orca rows: *Focus* and *Switch in Orca* only (playbook). *Switch in Orca* brings Orca forward (the app only,
  SR4.4) and says `Switch <project>'s account in Orca.`; Switchboard never moves or stops an Orca session.
  → `SessionsDashboardTests` › SessionsActionsOfferedTests
- **D3.2** Ended rows: *Copy resume command* (under D3.3's rule), *Open folder*, *Reveal transcript* only.
- **D3.3** Every other row: *Focus* when SR4.4 can focus its place (Terminal or iTerm2 with a tty, VS Code with a
  folder); *Move to account* when SR4.1 could restart it (not Agent Teams, remote, VS Code, unknown place; has a session
  id) and some listed account other than its own has a config dir that isn't missing; *Stop* when SR4.2 could stop it
  (not Agent Teams, remote, unknown place; has a pid); *Copy resume command* when SR4.3 gives one and the row's account is known (a
  config dir that matches no account is never put in a command); *Open folder* with a
  `cwd`; *Reveal transcript* with a transcript path. While a move or stop runs on a row, only the last three stay.
- **D3.4** Move targets: the listed accounts with a usable config dir (System default always; others with a Code
  profile whose status isn't `missing`), minus the row's own account (SR1.3's comparison).

## D4 Actions

- **D4.0** Every action first clears the previous result. An action on a row that is no longer listed says
  `That session is no longer running.`; on a row that no longer offers it, `<project>: <why>.` (`ended`,
  `a move or stop is already running`, or `not available for this session`); a move to an account that is no longer
  listed or has no usable config dir says `That account can't take sessions any more.` A move or stop left with no
  rows to act on says `No session to move.` / `No session to stop.` A row that a move or stop
  is running on is never moved or stopped again until that finishes, a confirmed stop included.
  → `SessionsReviewR1Tests` › SessionsReviewR1Tests
- **D4.1** *Focus* calls SR4.4; `notFound` → `<project>'s tab is gone.`, `refused`/`failed` →
  `<project> couldn't be brought forward.` → `SessionsDashboardActionTests` › SessionsActionTests
- **D4.2** *Move to account* runs SR4.1 for each chosen row that offers it (others are left out and named in the
  result), side by side, with *Max wait* from Settings; it never writes the pointer or the active account. Result:
  `Moved N to <label>.` for the restarted rows, then one `<project>: <why>.` per other row (D5).
  *Move everything on A to B* moves every row on account A that offers *Move*. → SessionsActionTests
- **D4.3** *Stop* runs SR4.2 for each chosen row that offers it. When any of them is not `idle`, nothing is signalled
  until the user confirms: `Stop <project>?` (one row) or `Stop N sessions?` with `<k> may be in the middle of a
  turn.`; *Cancel* signals nothing. A row that the stop call says needs confirmation after all (it started working)
  is asked again; cancelling that second question shows what that stop did and why rows were left, and confirming it counts the
  sessions the first round stopped too. Result: `Stopped N.` then one `<project>: <why>.` per other row. Never SIGKILL (SR3.4).
  → SessionsActionTests
- **D4.4** *Copy resume command* puts SR4.3's command on the pasteboard and says `Resume command copied.`; *Open folder*
  opens the folder in a Finder window, *Reveal transcript* selects the file in Finder; neither opens or runs the item
  itself. The path must be absolute; symlinks are resolved first; a folder that is a package (an app bundle) is
  selected in its parent folder instead of opened; a transcript must be a regular file. A path that isn't an existing
  folder, or file, says `<project>'s folder isn't there any more.` / `<project>'s transcript isn't there any more.`
  → SessionsActionTests
- **D4.5** Selection keeps only ids of rows still listed. ↩ focuses the single selected row; ⌘M (and a context menu
  on several rows) offers the move targets common to those rows that offer *Move*; ⌫ asks to stop the selected rows (D4.3). → `SessionsDashboardTests` ›
  SessionsSelectionTests

## D5 Result text per outcome

`restarted` moved · `stillBusy` `still busy after the wait, left on <account>` · `ended` `ended` · `alreadyOnTarget`
`already on <label>` · `notTouched(orca)` `runs in Orca: switch it there` · `agentTeam` `part of an Agent Team` ·
`remote` `in a remote terminal` · `vscode` `runs in VS Code: reload VS Code instead` · `unknownPlace`
`where it runs is unknown` · `noHooks` `started before session hooks were on` · `couldNotStop`
`didn't stop (never force-killed)` · `unsafeCommand` `its folder or account path can't be typed safely` ·
`cantRelaunch` `its tab couldn't be scripted, so it wasn't stopped` · `relaunchFailed`
`stopped but didn't resume: resume it by hand` · `tooManySwitches` `switched too often, left as it is` · `kept`
`kept` · `notFound` `no longer running`. → SessionsActionTests

## D6 Safety

- **D6.1** Showing, grouping, filtering, searching and selecting rows signal nothing, type nothing, focus nothing and
  write nothing; only an explicit action does. Opening the dashboard installs no integration (A1.2).
  → `SessionsDashboardAppTests` › SessionsDashboardAppTests
