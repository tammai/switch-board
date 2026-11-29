# F7 Sessions: registry, restart planner, per-session actions

## Why

**Request (verbatim):** Build feature F7 (Sessions) of the Switchboard project, unattended, in this worktree (branch
based on integration/phase-1). Deliverable: feature F7 exactly as its row and note describe
(`docs/04-implementation-plan.md` §3, F7 row and its Feature notes paragraph). F6 (Code provider) is being built in
parallel: where a per-session move or a restart needs the target account's config dir, take it as a parameter; do
not depend on F6's types.

Spec: `docs/SPEC.md` §4e (running sessions on switch) and §4f (Sessions dashboard), `docs/03-playbook.md` (Running
sessions, Sessions dashboard), `docs/schema.md` (RunningSession), contract `integrations.md` I4.4 (the session file
F5's hooks write). This change gives F8 (popover, notifications, *On switch*) and F9 (Sessions dashboard) the
non-UI logic they call: who is running, in which state and where, and what Switchboard may do to each session.
The behaviour is written down as contract `contract/sessions.md` (SR1–SR4).

**The user's words:** None asked (unattended run, Worker rule 2).

## Decisions

| Decision | Ruled out | Why |
|---|---|---|
| A new contract file, `contract/sessions.md` (SR1–SR4) | Adding the rules to `contract/provider-behaviour.md` | That file is F1's and F6 edits `contract/` in parallel; F5 set the precedent with `integrations.md` (Worker rule 4, recorded as a deviation). |
| Side effects behind three `Platform/` protocols, each with one real thin implementation and a test fake: `ProcessScanner` (`ps`, `lsof` through `ProcessRunner`), `ProcessSignaller` (`kill(2)`), `TerminalController` (`osascript` and `open` through `ProcessRunner`) | Calling `kill`, `ps` or AppleScript from the session logic | Constitution III and the brief: signals, AppleScript and process scans run only through fakes in tests. One implementation each is justified by the fake. |
| The process scan reads only pid, parent pid, tty and the executable path (`ps -o pid=,ppid=,tty=,comm=`), plus `lsof` cwd for a scan-only row | Reading arguments or the environment (`ps -E`, `KERN_PROCARGS2`) to find the account of a session without hooks | Arguments carry prompts and environments carry tokens (`ANTHROPIC_API_KEY`); constitution II. So a scan-only row's account is unknown, a narrowing of SPEC §4f's "limited info (account, folder, where)". |
| Relaunch command `cd '<cwd>' && env CLAUDE_CONFIG_DIR='<target>' claude --resume '<id>'` (System default: `env -u CLAUDE_CONFIG_DIR`), for both *Restart automatically* and *Move to account* | Typing a bare `claude --resume <id>` and relying on the shell function (SPEC §4e) | The shell integration is opt-in, so a bare `claude` may not follow the pointer; `env` sets the account explicitly, bypasses any `claude` alias or function, and works in zsh, bash and fish. The target comes in as a parameter (`SessionTarget`), not from F6's types. |
| `osascript` gets the tty and the command as `argv` (`on run argv`), never spliced into script text | Escaping them into AppleScript string literals | No escaping to get wrong; the hook's `cwd` is payload data. Values with control characters are still refused before anything is typed (a newline would run early). |
| A session's place comes from the process tree (nearest Terminal / iTerm2 / VS Code / Orca app ancestor; `sshd`/`mosh-server` ancestor = remote; a Claude ancestor = Agent Teams) and is `unknown` when the scan can't see the pid | Trusting a missing flag as "not Orca" | Fail safe: a session whose place is unknown is never signalled, restarted or moved. |
| Crash detection: a hook file whose `claudePid` is gone (or is now another program, or on another tty) shows `ended_unexpectedly` for 60 s, then Switchboard deletes that file | Leaving stale files forever | The file is Switchboard's own cache; without the delete every app launch would show every old crash again. Deleted only as a regular file in a non-symlinked folder. |
| A switch landing while a restart waits for idle only retargets it; one landing after the signal restarts again once the relaunched session is idle, at most 3 restarts per session | Restarting again for every switch | Playbook: "Another switch during a restart → restart again (max 3), then leave it and report"; retargeting a session that hasn't been touched yet costs nothing. |
| *Stop* asks for confirmation for `working`, `needs_you` and `unknown` | Only `working` (playbook) | `needs_you` is mid-turn (waiting for a permission) and `unknown` can't be shown idle; fail safe. |
| (Review r1, CR-1/SEC-001) A value with a backslash, or a control, format or separator character, and a session id starting with `-`, is refused for the relaunch and copy commands | Escaping backslashes | fish reads `\'` and `\\` inside single quotes and sh doesn't, so no one quoting is safe for both; such paths are rare and refusal fails safe. |
| (Review r1, CR-2/CR-4/SEC-002/SEC-004) A place is known only from a host found through shells on Claude's own tty: Terminal/iTerm2 need a tty; VS Code family (Insiders, Cursor, Windsurf, VSCodium) is VS Code; a multiplexer, an editor or a nested pty, or no tty under an unknown app, is `unknown` | Nearest app ancestor, any app not recognised → `other` | What holds the tab once Claude exits must be a shell prompt, or the relaunch is typed into vim or tmux; `other` is restartable, so it must be earned. |
| (Review r1, CR-4) The relaunch target is checked with the terminal app (`prepare`) before any signal; a failure is `cantRelaunch` and stops nothing | Stopping first and reporting `relaunchFailed` | A session stopped with no way back is lost work; the check also surfaces a denied Automation permission. |
| (Review r1, CR-3) `SessionRestarter` takes the `FileSystemRoot` so a target given as `~/.claude` is System default | Trusting every caller to pass nil | Resuming with an explicit `CLAUDE_CONFIG_DIR=~/.claude` reads another Keychain item, so the session wouldn't be on System default. |
| (Review r1, CR-7) A *Move* job isn't retargeted by later switches; *Keep* and *Ask* switches leave jobs under way alone and don't list them | Any switch retargets any job | A move is the user's explicit choice for one session; a *Keep* switch must not report `kept` for a session another request is restarting. |
| Titles, git branch / worktree, model / context / cost are not built here | Building them now | Not in the F7 row; per-session statusLine data doesn't exist yet (I3's feed is per config dir, S11 holds it). Reported as out of scope. |

On L, the design: `Sessions/RunningSession.swift` (the in-memory row), `Sessions/SessionHookFile.swift` (I4.4
reader, fail-safe), `Sessions/SessionRegistry.swift` (actor: files + scan + profiles → rows; crash grace; pull-based
`updates(every:)` stream), `Sessions/RestartPlanner.swift` (pure classification against a target), `Sessions/SessionRestarter.swift`
(actor: *On switch*, *Ask* answers, per-session move; one job per session, registered before any await),
`Sessions/SessionActions.swift` (stop, focus, copy resume command), `Sessions/ResumeCommand.swift` (quoting,
control-character refusal), `Sessions/GracefulExit.swift` (SIGINT, 5 s, SIGTERM, 5 s, give up). Nothing here
writes the pointer, `ActiveState`, SQLite or any user file; the only file written is the deletion of a crashed
session's own cache file.

**Proposals not asked for:** None.

## Acceptance criteria

- **AC-001** SR1.2–SR1.3: given hook files in `~/.switchboard/sessions/`, the registry lists a valid one with its state, folder, transcript path, start and last-activity times, tty and account (absent config dir or `~/.claude` = System default; a profile matched by realpath; else unknown), and skips every malformed, mismatched, oversized or symlinked file and a symlinked folder.
- **AC-002** SR1.4–SR1.6: a session whose process is gone, reused by another program or on another tty shows `ended_unexpectedly` for 60 s, then disappears and its file is removed; a removed file drops its row at the next refresh; `updates(every: 1)` shows a new session one second after it starts; a failed scan keeps file states, marks nothing ended, adds no scan-only row and leaves the place unknown.
- **AC-003** SR2: the real scanner runs exactly `ps -axww -o pid=,ppid=,tty=,comm=` and `lsof -a -p <pid> -d cwd -Fn` through `ProcessRunner`, never asks for arguments or environment, and parses their output; Claude processes are recognised by name or `/claude/versions/`; a Claude process without a hook file is a scan-only row (`pid-<pid>`, state unknown, folder, tty); the place is Terminal / iTerm2 / VS Code / Orca / other from the nearest app ancestor, remote under `sshd`, Agent Teams under another Claude.
- **AC-004** SR3.1–SR3.2: on a switch, sessions in Orca, Agent Teams, remote or of unknown place are never signalled or typed into in any mode; VS Code sessions ask for a reload in every mode; *New sessions only* signals and types nothing and reports the others kept; sessions already on the target are left.
- **AC-005** SR3.3–SR3.5: *Restart automatically* waits until the session is idle (`needs_you` is busy) up to *Max wait*, else reports it busy without a signal; then SIGINT, SIGTERM after 5 s, nothing harder ever, "could not stop" without relaunch if it survives; then types the relaunch command for the target into the same Terminal.app / iTerm2 tab by tty, or opens a new window for other terminals; a folder or config dir holding a control character is refused before any signal.
- **AC-006** SR3.6: a switch landing while a session waits only retargets it; a switch landing after the signal restarts it again, at most 3 restarts, then reports `tooManySwitches`; two concurrent switches start one restart of a session, not two.
- **AC-007** SR3.7: *Ask each time* returns the restartable sessions and does nothing; a *Restart* answer to the latest switch restarts them, *Keep* reports them kept; an answer to an older switch, or a second answer, does nothing.
- **AC-008** SR4.1: *Move to account* restarts one session on the given config dir whatever *On switch* says and leaves the pointer untouched; an Orca session answers "Switch in Orca"; Agent Teams, remote, VS Code, unknown place and scan-only sessions are refused; unknown ids report not found.
- **AC-009** SR4.2: *Stop* exits an idle session gracefully without asking; `working`, `needs_you` and `unknown` need confirmation first; Orca, Agent Teams, remote and unknown-place sessions are never signalled.
- **AC-010** SR4.4: *Focus* brings a Terminal.app or iTerm2 tab forward by tty, VS Code by folder and Orca by app; the AppleScript controller passes the tty and command to `osascript` as arguments, maps its answer to done / not found / failed, and refuses a malformed tty or a command with a control character without running anything.
- **AC-011** SR4.3: *Copy resume command* gives the relaunch command for the session's own account (System default unsets the variable), quotes paths with spaces and quotes safely, and gives nothing for a scan-only row, an unknown account or a value with a control character.

## Acceptance tests

| AC | Test | Run |
|---|---|---|
| AC-001 | mac/SwitchboardTests/Sessions/SessionFileTests.swift › SessionFileTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionFileTests'` |
| AC-002 | mac/SwitchboardTests/Sessions/SessionLifecycleTests.swift › SessionLifecycleTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionLifecycleTests'` |
| AC-003 | mac/SwitchboardTests/Platform/ProcessScanTests.swift › ProcessScanTests, SessionPlaceTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/ProcessScanTests -only-testing:SwitchboardTests/SessionPlaceTests'` |
| AC-004 | mac/SwitchboardTests/Sessions/RestartPlannerTests.swift › RestartPlannerTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/RestartPlannerTests'` |
| AC-005 | mac/SwitchboardTests/Sessions/SessionRestartTests.swift › SessionRestartTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionRestartTests'` |
| AC-006 | mac/SwitchboardTests/Sessions/SessionReRestartTests.swift › SessionReRestartTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionReRestartTests'` |
| AC-007 | mac/SwitchboardTests/Sessions/SessionAskTests.swift › SessionAskTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionAskTests'` |
| AC-008 | mac/SwitchboardTests/Sessions/SessionMoveTests.swift › SessionMoveTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionMoveTests'` |
| AC-009 | mac/SwitchboardTests/Sessions/SessionStopTests.swift › SessionStopTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionStopTests'` |
| AC-010 | mac/SwitchboardTests/Platform/TerminalControllerTests.swift › SessionFocusTests, AppleScriptTerminalTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionFocusTests -only-testing:SwitchboardTests/AppleScriptTerminalTests'` |
| AC-011 | mac/SwitchboardTests/Sessions/ResumeCommandTests.swift › ResumeCommandTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/ResumeCommandTests'` |

## Definition of Done

- [x] Finished items are ticked in docs/01-plan.md — n/a: the coordinator records it at merge (Worker rule 4)
- [x] Decisions are logged in docs/log.md — n/a: the coordinator records it at merge (Worker rule 4); every decision is in ## Decisions above and in the state file's Gate log
- [x] Behaviour changes land in contract/ first — contract/sessions.md (SR1–SR4) written with the code and updated with every review fix

## Must never break

- No session is ever sent SIGKILL; only SIGINT and SIGTERM exist in the signal type (constitution VI).
- A session inside Orca, in Agent Teams, in a remote terminal, or whose place is unknown is never signalled, restarted or moved (constitution VI).
- A restart or move happens only while the hook state is `idle` (between turns), re-checked right before the signal.
- Nothing in F7 writes the pointer, `ActiveState`, SQLite, Claude data or any user file; the only write is removing a crashed session's own cache file in `~/.switchboard/sessions/`, never through a symlink.
- No prompt, argument, environment value or token is read by the scan, stored, or logged (constitution II).
- Tests never scan, signal, script or focus a real process or app (constitution III; the brief's hard limits).
- Text from the hook file (`cwd`, config dir) never reaches a terminal or AppleScript as code: it is single-quoted for the shell, passed to `osascript` as `argv`, and refused when it holds a control character.

## Failure modes

- Untrusted input: the hook file is built from Claude's hook payload (`cwd`, `transcript_path`) → AC-001 (strict shape), AC-005, AC-010, AC-011 (quoting, argv, control characters).
- Concurrent use: switches landing mid-restart and two switches at once → AC-006 (one job per session, registered before any await; recurring defect "actor re-entered mid-await").
- An absent key read as an explicit null (recurring defect) → AC-001 (`null` skips the file; absent `configDir` is System default).
- A pid reused by another program after the session died → AC-002 (gone unless the scan shows a Claude process on the same tty).
- The scan fails or can't see a pid → AC-002, AC-004 (place unknown, nothing touched).
- A process that ignores SIGINT and SIGTERM → AC-005, AC-009 (reported, never killed, not relaunched).
- An owned file reached through a symlink (recurring defect) → AC-001 (symlinked files and folder not read), AC-002 (deletion only of a regular file in a non-symlinked folder).
- Crash mid-write: none; F7 writes no files except one deletion.

## Out of scope

- Session titles from the transcript, git branch / worktree, model / context / cost (need S11's per-session statusLine data); F9 or a later change.
- The account of a scan-only session (would need another process's environment; see Decisions).
- Notification text ("Switched to Personal · 3 restarted · 1 still running") and the *Ask* notification: F8 formats them from `SessionSwitchReport`.
- Wiring the registry and restarter into the app, Settings and the switch flow: F8 (and F6's switch callback).
- Moving or focusing an Orca pane through Orca (S11); Orca sessions answer "Switch in Orca" and focus brings the Orca app forward.
- Recognising a Node-launched `claude` (`node …/cli.js`) in the scan [verify S9].

## Review

- **Recommended and chosen:** code and security. Security fired because Risk is high (untrusted hook-file text reaches a shell command typed into a terminal and AppleScript; signals go to user processes). Code fired because the track is L, Risk is high and Public Surface isn't none. Chosen by the trigger table (L, self-chosen, unattended run).
- **Verdicts** (reports in `.sdlc/.work/findings/2026-11-29-l-sessions/`):
  - code-reviewer: r1 FAIL — CR-1, CR-2, CR-3, CR-4, CR-9; r2 FAIL — R2-1; r3 → PASS (its medium M3-1 then fixed test-first).
  - security: r1 FAIL — SEC-001, SEC-002, SEC-003; r2 FAIL — SEC2-001; r3 → PASS (its medium SEC3-001, the same as M3-1, fixed test-first).
  - Rounds stayed within the configured cap of 5. No finding was waived.
- **Fixed, each test-first (`SessionSafetyTests.swift`, `SessionHostTests.swift`):**
  - CR-1 / SEC-001 / CR-12 / SEC-006: a backslash in a folder or config dir could break out of fish's single quotes and run commands. `ResumeCommand` now refuses backslashes, control, format and line/paragraph-separator characters, relative folders and config dirs (R2-8), and session ids starting with `-`.
  - CR-2 / SEC-002 / CR-4a / SEC-004 / R2-1 / SEC2-001 / R2-2 / SEC2-004 / SEC2-005: sessions in tmux, screen, dtach, abduco, vim, a nested pty, an unknown non-terminal app or a VS Code fork were restartable. A place is now known only through shells on Claude's own tty up to a host: Terminal / iTerm2 (its Application Support server too) need a tty, VS Code forks are VS Code, `other` only for an app-bundle host without a tty, Claude's own parent must be a non-login, non-csh shell; everything else is `unknown` and never touched. Remote is a case-insensitive prefix match.
  - CR-4b / SEC-003 / R2-5: a session could be stopped and then fail to relaunch. The relaunch target is now checked with the terminal app before any signal (`prepare`, without launching Terminal), giving `cantRelaunch`; the hook-file tty must be `ttys<digits>`.
  - M3-1 / SEC3-001: the fresh look before the signal now re-applies SR3.1, so a session that became off limits meanwhile is never signalled.
  - CR-3: a target given as the `~/.claude` path is System default (`SessionRestarter` takes the `FileSystemRoot`).
  - CR-9 / R2-3: a resumed session that never appears after a re-restart is `relaunchFailed`, not busy; SR3.5 says a first relaunch counts as restarted.
  - CR-7: a Move under way isn't retargeted by later switches; Keep and Ask switches leave restarts under way alone and don't list them.
  - SEC-005 / R2-4 / SEC2-002 / R2-6: claimants of a live pid are chosen among files on its tty; several claimants are all listed alive, flagged so they are never signalled, and none is deleted.
  - CR-10 / SEC-007: a crash file is removed only if re-reading it (no symlink followed) finds the same content; a rewrite restarts the 60 s.
  - In passing: CR-5 (surface recorded as a deviation), CR-6 (sshd-session in the contract and tested), CR-11 (lsof result cached), CR-13 (symlinked folder test), CR-14 / R2-9 / F3-1 (comments, suite names), CR-15 (wording), R2-7 (tty falls back to the scan's).
- **Tickets:**
  - SEC-008: SIGTERM goes to the pid 5 s after SIGINT without re-identifying it (pid reuse within 5 s).
  - CR-8 [verify S9]: if `claudePid` (the hook's PPID) turns out to be a short-lived shell, every hook session shows as ended and its file is removed after 60 s; probe in the r1 report.
  - SEC2-003: a wrapper script (`while :; do claude; done`) on the tab's tty counts as a prompt; can't be told apart without reading arguments.
  - SEC3-002 [verify S9]: an app-bundle background server (WezTerm mux server, JetBrains remote backend) could host a remote session that counts as `other`.
  - L3-1: a stale file sharing a live process and tty keeps that session flagged untouchable and leaves a ghost row (fails safe, by design).
  - CR-11 rest: each restart job refreshes (one `ps`) every 0.5 s.
  - SEC2-004 rest: *Copy resume command* may hold `!`, which a csh paste would expand (the user's own paste).
- **Drift and manual checks:** every Deviations line in the state file — the new `contract/sessions.md`; `ResumeCommand.swift` and `GracefulExit.swift` as their own files; lint and compile-only test edits and the `root:` constructor parameter, each re-proven red at Base; two new test files (`SessionSafetyTests.swift`, renamed from `ReviewRound1Tests.swift`, and `SessionHostTests.swift`); `TerminalController.prepare`; the wider public surface. No `manual` ACs. The new tests of each fix round were written before the fix; the round-3 one was seen failing first.
- **Trust anchor:** after Review began, five "Review r1" rows were added to `## Decisions` (no AC or test row changed). The coordinator said to keep them; this is not Tam's acceptance: **for Tam to accept or undo**.
- **Security:** no secrets in the diff; tests use only fake paths, pids and ids, and never scan, signal, script or focus a real process. No dependency was added, so no dependency audit applies.
- **Lessons filed:** none in `knowledge/` or `docs/sdlc/recurring-defects.md`, because they are outside F7's owned paths. Proposed for the coordinator:
  - recurring-defect lines: "Text typed into a terminal is quoted for sh only; fish reads `\'` and `\\` inside single quotes, so a backslash breaks out." (High); "A process is classified by a denylist of names (multiplexers, remote daemons); anything unlisted becomes actionable. Use an allowlist and fail to unknown." (High); "A destructive action (stop, delete) runs before checking that its follow-up (relaunch) can succeed." (Medium); "The last re-check before a destructive action tests only freshness (idle, pid), not the safety rules." (Medium).
