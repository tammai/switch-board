# Sessions (contract)

How Switchboard sees running Claude Code sessions and what it may do to them (F7). Both apps implement these rules;
mac is the reference (`mac/SwitchboardShared/Sessions/`, side effects behind `mac/SwitchboardShared/Platform/`).
**[verify Sn]** marks a Claude Code, terminal or Orca behaviour a held Phase 0 spike must still confirm; code behind
such a rule fails safe. Each rule names the test that proves it (`mac/SwitchboardTests/Sessions/<File>` › suite).
Sources: `docs/SPEC.md` §4e–4f, `docs/03-playbook.md` (Running sessions, Sessions dashboard), `docs/schema.md`
(RunningSession), contract `integrations.md` I4 (the session file).

## SR1. Registry

- **SR1.1** Sessions come from the hook files `~/.switchboard/sessions/<sessionId>.json` (I4.4) plus a process scan
  (SR2). The list lives in memory only; nothing of it is stored in SQLite.
- **SR1.2** A hook file is used only when every rule holds; otherwise it is skipped (never guessed at): the sessions
  folder and the file are not symlinks; the file is a regular file of at most 64 KiB holding a JSON object;
  `version` is the integer 1; `sessionId` matches `^[A-Za-z0-9_-]{1,128}$` and equals the file name without
  `.json`; `event` is `SessionStart`, `UserPromptSubmit`, `Stop` or `Notification`; `state` is `idle`, `working` or
  `needs_you`; `updatedAt` is a number; `claudePid` is an integer above 1; `startedAt` (number), `cwd`,
  `transcriptPath`, `configDir` (absolute paths) and `tty` (`ttys` and digits) are absent or of that type. An
  explicit `null` is not the same as absent: it skips the file. → `SessionFileTests` › SessionFileTests,
  `SessionSafetyTests` › RegistryOwnershipTests
- **SR1.3** Account: `configDir` absent means System default (`system`); a `configDir` naming `~/.claude` is System
  default too; any other path maps to the account whose Code profile has that config dir, compared by `realpath`
  (unresolvable paths compare standardised). No match → account unknown. A scan-only row's account is unknown.
  → SessionFileTests
- **SR1.4** A hook session is alive while the scan shows its `claudePid` as a Claude process (SR2.2) on the same tty
  when both name one (its row's tty falls back to the process's). When several such files name one live pid, all of
  them are listed alive and none is ever signalled, restarted or moved (they can't be told apart: Agent Teams in one
  process [verify S9], or a stale file). A file whose process is gone (or whose pid now belongs to another program,
  or to a Claude on another tty) is shown as `ended_unexpectedly` for
  60 s from the refresh that first saw it gone (a file rewritten meanwhile starts the 60 s again), then dropped, and
  Switchboard then removes that file if it still holds what was seen (its own cache; never through a symlink). A
  file that disappears (`SessionEnd`) drops its row at the next refresh. → `SessionLifecycleTests` ›
  SessionLifecycleTests, RegistryOwnershipTests
- **SR1.5** The registry refreshes every second, so a session that starts or ends shows within 2 s.
  → SessionLifecycleTests
- **SR1.6** When the scan fails, hook sessions keep their file state, none is marked ended, no scan-only row appears,
  and their place is `unknown` (SR3.1 then leaves them alone). → SessionLifecycleTests
- **SR1.7** States: `working`, `idle`, `needs_you` (from the hook file), `ended_unexpectedly` (SR1.4) and `unknown`
  (a scan-only row: no hooks, so no state). The "needs you" count is the number of `needs_you` rows.

## SR2. Process scan [verify S9]

- **SR2.1** The scan lists every process's pid, parent pid, tty and executable path (`/bin/ps -axww -o
  pid=,ppid=,tty=,comm=`), and asks for a Claude process's working folder only when a row needs it (`/usr/sbin/lsof
  -a -p <pid> -d cwd -Fn`). It never reads a process's arguments or environment, so no prompt or token passes through
  it. A process's folder is looked up once and kept while the same pid runs the same executable. A line it can't
  parse is skipped. → `../Platform/ProcessScanTests` › ProcessScanTests, RegistryOwnershipTests
- **SR2.2** A Claude process is one whose executable's last path component is `claude`, or whose path contains
  `/claude/versions/` (the native installer). → ProcessScanTests
- **SR2.3** A Claude process with no hook file is a scan-only row: id `pid-<pid>`, no session id, state `unknown`,
  folder and tty from the scan, `fromProcessScanOnly`. → `../Platform/ProcessScanTests` › SessionPlaceTests
- **SR2.4** Place. The *host* is the first ancestor above Claude that is not a shell (`zsh`, `bash`, `sh`, `fish`,
  `dash`, `ksh`, `login`, with or without a leading `-`; csh and tcsh are not, as they expand `!` inside single
  quotes); every shell in between must be on Claude's own tty, else the place is `unknown`. Host path with
  `/Terminal.app/` → Terminal, `/iTerm.app/` or `/Application Support/iTerm2/iTermServer` → iTerm2 (both only when
  Claude has a tty); `/Visual Studio Code.app/`, `/Visual Studio Code - Insiders.app/`, `/Cursor.app/`,
  `/Windsurf.app/`, `/VSCodium.app/` → VS Code; `/Orca.app/` → Orca (`inOrca`). Any other host → other only when it
  is an absolute path inside an app bundle (`.app/Contents/`) with no tty of its own and Claude has a tty (a terminal
  emulator); every other host (a daemon such as tmux, screen, dtach or abduco, an editor such as vim, a nested pty)
  → `unknown`. Terminal, iTerm2 and other also need Claude's own parent to be one of those shells other than
  `login`, so what holds the tab once Claude exits is a shell prompt; else `unknown`. Any ancestor whose name starts
  with `sshd`, `mosh-server`, `etserver` or `etterminal` (any case) → `remote`; any ancestor that is itself a Claude
  process → `agentTeam`. A pid the scan doesn't show → place `unknown`. → SessionPlaceTests, `SessionSafetyTests` ›
  PlaceAllowlistTests, `SessionHostTests` › SessionHostTests

## SR3. On switch

- **SR3.1** Each session is classified against the switch's target config dir (`~/.claude` given as a path is System
  default): ended → not running; on the target
  already (same config dir by SR1.3's rule) → left; in Orca → left ("Orca moves it"); Agent Teams → left; remote →
  left; place unknown → left; VS Code → left, and the report asks to reload VS Code; no session id (scan-only) →
  kept, reported as needing a manual restart; else restartable. → `RestartPlannerTests` › RestartPlannerTests,
  `SessionSafetyTests` › SystemDefaultTargetTests
- **SR3.2** *New sessions only* (`keep`) signals and types nothing; restartable and scan-only sessions not on the
  target are reported kept. → RestartPlannerTests
- **SR3.3** *Restart automatically*: for each restartable session, wait until it is `idle`, re-checked every 0.5 s,
  up to *Max wait*; still `working` or `needs_you` then → left running and reported busy. A session that ends while
  waiting is reported ended. → `SessionRestartTests` › SessionRestartTests
- **SR3.4** Before any signal, everything that could refuse the restart is checked: the relaunch command (SR3.5),
  then the relaunch target, asked of the terminal app without focusing or typing (the tab by tty; for a new window,
  that Terminal.app answers if it is running, without launching it, which also surfaces a missing Automation
  permission; when it isn't running, the permission is first asked by the relaunch itself); a refusal reports `unsafeCommand`
  or `cantRelaunch` and stops nothing. Then the session is looked up again: still idle, same pid and same target, or
  it waits again; and SR3.1 is applied to that fresh row, so a session that became off limits meanwhile is left. Graceful exit: SIGINT; still alive after 5 s → SIGTERM; still alive 5 s later → reported "could not
  stop" and not relaunched. Only SIGINT and SIGTERM exist in the signal type: never SIGKILL. → SessionRestartTests,
  `SessionSafetyTests` › RelaunchCheckedFirstTests
- **SR3.5** Relaunch: `cd '<cwd>' && env CLAUDE_CONFIG_DIR='<target>' claude --resume '<sessionId>'` (System
  default: `env -u CLAUDE_CONFIG_DIR …`; no `cd` part when the folder is unknown), each value single-quoted, a quote
  written `'\''`. It goes into the same tab, found by tty, in Terminal.app or iTerm2, else into a new Terminal.app
  window. A value holding a control, format or line/paragraph-separator character or a backslash (fish reads `\'`
  and `\\` inside single quotes, so no quoting is safe for both fish and sh), a relative folder or target config dir,
  or a session id starting with `-` is never typed: the restart reports `unsafeCommand`. After a relaunch the session
  counts as `restarted` without waiting for it to show up; only a re-restart (SR3.6) waits for it, and one that
  never shows up then is reported `relaunchFailed`. [verify S9: `--resume` across config dirs needs shared history]
  → SessionRestartTests, `SessionSafetyTests` › UnsafeCommandValueTests
- **SR3.6** A switch that lands while a session waits to go idle only changes its target (no extra restart; a target
  equal to its current account ends the wait as "left"). A switch that lands after the signal restarts it again once
  the relaunched session is idle, at most 3 restarts in all; after the third it is left and reported
  (`tooManySwitches`). Concurrent switches never start two restarts of one session. Only a *Restart automatically*
  switch joins a restart under way; a *Keep* or *Ask* switch leaves it to finish on its own target and doesn't list
  that session. A *Move* under way is the user's choice for that session: later switches wait for it but never
  retarget it. → `SessionReRestartTests` › SessionReRestartTests, `SessionSafetyTests` › JobRulesTests
- **SR3.7** *Ask each time*: the switch returns the restartable sessions as a question. An answer applies only to the
  latest switch and only once; an answer to an older switch does nothing. *Restart* runs SR3.3–SR3.6; *Keep*
  reports them kept. → `SessionAskTests` › SessionAskTests

## SR4. Per-session actions

- **SR4.1** *Move to account*: the same rules as SR3.3–SR3.6, whatever *On switch* says; it never writes the pointer
  or the active account. In Orca → "Switch in Orca"; Agent Teams, remote, VS Code, unknown place or no session id →
  refused with that reason. → `SessionMoveTests` › SessionMoveTests
- **SR4.2** *Stop*: `working`, `needs_you` and `unknown` sessions need the user's confirmation; then SR3.4's graceful
  exit. In Orca, Agent Teams, remote or unknown place → refused. → `SessionStopTests` › SessionStopTests
- **SR4.3** *Copy resume command*: SR3.5's command for the session's own config dir; none for a scan-only row or an
  unknown account. → `ResumeCommandTests` › ResumeCommandTests
- **SR4.4** *Focus* [verify S11]: Terminal.app / iTerm2 by tty through `osascript` (the tty and command are passed as
  `argv`, never spliced into script text); VS Code by `open -a "Visual Studio Code" <cwd>`; Orca by `open -a Orca`
  (the app only: a pane can't be focused yet). Other places → unsupported. A tty that isn't `ttys<digits>` is
  refused. → `../Platform/TerminalControllerTests` › SessionFocusTests, AppleScriptTerminalTests
