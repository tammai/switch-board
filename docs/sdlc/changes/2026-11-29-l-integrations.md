# Integrations (F5)

## Why

**Request (verbatim):** Build feature F5 (Integrations) of the Switchboard project, unattended, in this worktree (branch based on integration/phase-1). […] Deliverable: feature F5 exactly as its row and note describe, run as one sdlc change per Worker rule 1, ending in a commit on this worktree's branch with a clean working tree. You may edit only the paths in the F5 "Owns" column plus your own sdlc records (Worker rule 4). Every install and uninstall runs on an injected temp home; the real shell rc, Claude settings and VS Code settings are never touched. (The dispatched brief said "F1" in its body by a template error; the coordinator corrected it to F5, msg_4a5b23851f3a.)

The spec is `docs/04-implementation-plan.md` §3 (F5 row and its Feature note, §4a tickets) with `docs/SPEC.md` §4, §4e, §5, §7, `docs/03-playbook.md` "User config edits", `docs/schema.md` and constitution I–VI. F5 builds the four opt-in edits that make profile routing reach the user's tools: the `claude` shell function (existing shells follow a switch), the VS Code extension's environment, the statusLine feed that gives usage without polling (F3 reads it), and the session hooks that tell F7 which sessions run and whether they are busy. The formats it writes are in `contract/integrations.md`.

**The user's words:** None asked (unattended run, Worker rule 2).

## Decisions

| Decision | Ruled out | Why |
|---|---|---|
| The rc blocks only source a Switchboard-owned script (`~/.switchboard/shell/claude.sh` / `.fish`); the function lives there | The whole function inside the block | The block body never changes between versions, so hand-edit detection stays exact and an app update needs no rc edit. |
| One `claude.sh` for zsh and bash (`function claude { … }`, bash 3.2-compatible), a separate `claude.fish` | One file per shell; POSIX `claude() {}` | zsh and bash share the syntax used; the `function` keyword avoids alias expansion of the name at definition time. |
| bash: `~/.bashrc` and `~/.bash_profile` only when they exist; zsh: `~/.zshrc` always; fish: a `conf.d` drop-in only when `~/.config/fish/` exists | Creating every shell's rc | macOS's default shell is zsh; creating rc files for shells the user doesn't use would be clutter. |
| Invalid pointer or missing profile folder → the function refuses (stderr line, exit 1), never falls back to System default | Running as System default | Constitution IV: an unknown shape never selects an account; running on the wrong login spends the wrong limits. The message names `command claude` as the way round it. |
| Scripts use only `/bin/sh` and base macOS tools (`plutil` for JSON, `shasum`, `stat`, `ps`, `mktemp`) | python3, osascript, a helper binary | python3 needs the Command Line Tools; JXA costs ~150 ms per prompt; a helper binary needs a new target in `project.yml` (F1's). `plutil` reads and writes real JSON (nulls included, tested), so no value is pulled out with a regex. |
| Session file holds an allow-list of fields, built with `plutil -insert` | Storing the hook payload verbatim | The `UserPromptSubmit` payload carries the prompt; titles are memory-only (playbook), so the prompt must never reach disk. |
| `SessionEnd` removes the session file | Writing `state: ended` | Nothing accumulates; F7 reads a missing file as a clean end and a stale file with a dead pid as a crash. |
| Feed and session files are atomically renamed but not fsynced | fsync from shell (`/bin/sync` flushes every disk) | Both are caches rewritten every few seconds; a torn file after a power loss reads as no data (contract I3.4). The recurring defect concerns persisted data. |
| Pinned originals (`integrations/originals/<key>/`), one per user file, outside the 20 rotating backups | Relying on the install backup | VS Code's entry is rewritten on every switch; after 20 switches the install backup would be gone and uninstall could no longer restore the exact bytes (F5 note: "Uninstall restores each file byte for byte"). |
| Uninstall of a JSON integration removes Switchboard's value, then writes the pinned original's bytes back when the JSON is equal | Restoring the backup blindly | Two integrations share `~/.claude/settings.json` and the user may edit it in between; JSON equality proves nothing else changed, in any uninstall order. |
| Each integration keeps its own record file in app support (phase, paths, bodies, values written) | The Vault `integration` table | Uninstall needs block bodies, the user's original statusLine and in-flight values, which `contract/schema.sql` (F1's) has no columns for; the record is written before edits so a kill mid-install is recoverable. The Vault table stays for F8 to mirror if it wants. |
| Hooks and statusLine go into `~/.claude/settings.json` only | Every profile's settings | Profiles share it through F2's symlink (SPEC §4 shared setup); SafeFS writes through the link. A profile with its own settings file is a [verify S9] point. |
| VS Code: install refuses a user-set `CLAUDE_CONFIG_DIR` entry and JSONC files | Overwriting or stripping comments | The user's own value wins (playbook); rewriting a file with comments would drop them. |
| New contract file `contract/integrations.md` | A section in `contract/provider-behaviour.md` | That file is F1's, and F2–F4 run in parallel: a separate file can't conflict. Recorded as a deviation. |
| A small `OptInIntegration` protocol with four conformers | Four unrelated types | F8's Settings lists the four toggles and calls the same three methods on each. |

**Proposals not asked for:** None.

## Acceptance criteria

- **AC-001** F5 note "the `claude` shell function for zsh, bash and fish", playbook "marked block … back up": Given a temp home with `.zshrc`, `.bashrc` (and `.config/fish/`), when the shell integration is installed, then each rc holds exactly one marked block sourcing Switchboard's script (fish: a `conf.d` file), `.bash_profile` that didn't exist is not created, a missing `.zshrc` is created; uninstall restores every file byte for byte and removes the files it created.
- **AC-002** SPEC §4 "re-reads the pointer on every launch": Given the installed block in zsh and in bash, when `claude a 'b c'` runs with the pointer naming a profile, then the stub `claude` sees that `CLAUDE_CONFIG_DIR` and both arguments; after the pointer changes in the same shell the next launch sees the new folder; an empty or missing pointer launches with no `CLAUDE_CONFIG_DIR`.
- **AC-003** playbook "a user-set `CLAUDE_CONFIG_DIR` wins", §4a ticket "quote the pointer's content, never evaluate it": Given a user-set `CLAUDE_CONFIG_DIR`, the stub sees the user's value; given a pointer holding `$(…)`, backticks, `;` or quotes inside a real folder name, the stub sees that exact path and nothing is executed; given a relative, multi-line or missing-folder pointer, `claude` is not started and the function exits 1 with a message.
- **AC-004** SPEC §4 VS Code: Given VS Code settings with other keys and the user's own env entries, when installed and then applied to another profile and to System default, then the one `CLAUDE_CONFIG_DIR` entry follows the target (gone for System default) and every other key and entry stays; a user-set `CLAUDE_CONFIG_DIR` entry or a settings file with comments is refused without writing.
- **AC-005** F5 note "Uninstall restores each file byte for byte": Given VS Code settings and Claude settings in the user's own formatting, when integrations are installed, VS Code is switched 25 times, and everything is uninstalled (statusLine and hooks in either order), then each file holds its original bytes; a settings file that didn't exist is removed again.
- **AC-006** SPEC §5 statusLine "then runs your own statusLine command unchanged": Given a user statusLine `{"type":"command","command":…,"padding":2}`, when installed, then the command is the wrapper chaining the user's command and `padding` stays; a statusLine of another shape is refused; uninstall puts the user's value back.
- **AC-007** SPEC §5 "writes them per config dir to `~/.switchboard/usage/` (atomic, ≤ every 15 s)": Given a payload with `rate_limits`, when the wrapper runs under a profile's `CLAUDE_CONFIG_DIR` and under none, then each config dir's feed file (named by the hash F3 computes) holds `rate_limits` verbatim; a second run within 15 s doesn't rewrite it; a payload without `rate_limits` writes nothing; the user's command gets the same stdin and its stdout and exit status are the wrapper's.
- **AC-008** SPEC §4e "hooks … that Switchboard adds (opt-in)", playbook "existing hooks stay alongside": Given Claude settings with the user's own hooks for some events, when session hooks are installed, then each of the five events has the user's groups first and Switchboard's group after; uninstall removes only Switchboard's groups; a Switchboard group edited by hand is refused.
- **AC-009** SPEC §4f "state: working · idle · needs you": Given the hook script, when it receives `SessionStart`, `UserPromptSubmit`, `Notification`, `Stop` and `SessionEnd` payloads for one session, then `~/.switchboard/sessions/<id>.json` holds state `idle`, `working`, `needs_you`, `idle` with `startedAt` kept, cwd, transcript path and config dir, and is removed at `SessionEnd`; the prompt text is never written.
- **AC-010** constitution II and untrusted input reaching a file path: Given a payload whose `session_id` is `../../x`, empty, or not a string, or an unknown event, or invalid JSON, when the hook runs, then no file is written outside or inside the sessions folder, nothing is printed and the exit status is 0.
- **AC-011** playbook "if the user changed the block by hand → don't overwrite": Given an installed integration, when its block or value is edited by hand, then `status` is `needsAttention`, uninstall refuses with `editedByHand` and the file is unchanged; given no install, `status` is `notInstalled`; an install interrupted after its record was written is finished by uninstall.

## Acceptance tests

| AC | Test | Run |
|---|---|---|
| AC-001 | mac/SwitchboardTests/Integrations/ShellHookTests.swift › ShellHookInstallTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/ShellHookInstallTests'` |
| AC-002 | mac/SwitchboardTests/Integrations/ShellFunctionTests.swift › ShellFunctionRoutingTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/ShellFunctionRoutingTests'` |
| AC-003 | mac/SwitchboardTests/Integrations/ShellFunctionTests.swift › ShellFunctionSafetyTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/ShellFunctionSafetyTests'` |
| AC-004 | mac/SwitchboardTests/Integrations/VSCodeEnvTests.swift › VSCodeEnvTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/VSCodeEnvTests'` |
| AC-005 | mac/SwitchboardTests/Integrations/ExactRestoreTests.swift › ExactRestoreTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/ExactRestoreTests'` |
| AC-006 | mac/SwitchboardTests/Integrations/StatusLineTests.swift › StatusLineInstallTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/StatusLineInstallTests'` |
| AC-007 | mac/SwitchboardTests/Integrations/StatusLineTests.swift › StatusLineWrapperTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/StatusLineWrapperTests'` |
| AC-008 | mac/SwitchboardTests/Integrations/SessionHooksTests.swift › SessionHooksInstallTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionHooksInstallTests'` |
| AC-009 | mac/SwitchboardTests/Integrations/SessionHooksTests.swift › SessionHookScriptTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionHookScriptTests'` |
| AC-010 | mac/SwitchboardTests/Integrations/SessionHooksTests.swift › SessionHookInputTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SessionHookInputTests'` |
| AC-011 | mac/SwitchboardTests/Integrations/IntegrationStatusTests.swift › IntegrationStatusTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/IntegrationStatusTests'` |

## Definition of Done

- [x] Finished items are ticked in docs/01-plan.md — n/a: the coordinator records it at merge (Worker rule 4)
- [x] Decisions are logged in docs/log.md — n/a: the coordinator records it at merge (Worker rule 4); every decision is in ## Decisions above
- [x] Behaviour changes land in contract/ first — contract/integrations.md (I0–I4) and contract/fixtures/integrations/ written with the code and updated with every review fix

## Must never break

- No test or command reads or writes the real `~/.zshrc`, `~/.bashrc`, `~/.claude`, VS Code settings or `~/.switchboard`: every path hangs off an injected `FileSystemRoot`, and the shell tests run with `HOME` set to a temp folder.
- A block or value the user edited is never overwritten; anything outside Switchboard's block, entry or key is never changed.
- The pointer's content is never evaluated by a shell.
- The hook never blocks Claude: it prints nothing and exits 0 whatever it receives; the wrapper's output and exit status are the user's command's.
- No prompt text or token reaches a file Switchboard writes.

## Failure modes

- Kill mid-install or mid-switch → the record is written first (I0.6, I2.4); AC-011 covers an interrupted install.
- rc or settings file is a symlink (dotfile manager) → SafeFS writes the target (C3.3); pins record the target.
- File missing before install → created, then removed by uninstall (AC-001, AC-005).
- VS Code settings with comments → refused (AC-004).
- Unknown statusLine shape → refused (AC-006).
- Untrusted hook payload reaching a file path → AC-010.
- Pointer content with shell metacharacters → AC-003.
- 20-backup rotation between install and uninstall → AC-005.
- Concurrent use: one app process edits integrations at a time (the menu bar app serialises them); the hook and wrapper only write their own files through a rename, so concurrent sessions can't tear one.

## Out of scope

- Wiring the toggles into Settings and calling `apply` on switch (F8, F6); reading the feed (F3) and session files (F7).
- `ZDOTDIR`, other VS Code flavours (Insiders, Cursor), a profile with its own `settings.json`, aliases named `claude` defined after the block: [verify S8/S9] points for the held spikes.
- Running the fish function: fish is not installed on this machine and installing tools is not allowed (Worker rule 5); its test runs only where fish exists.
- Per-session statusLine data (model, context, cost) for F7: the wrapper records `rate_limits` only, as the F5 note says.

## Review

- **Recommended and chosen:** code and security. Security fired because Risk is high, the diff touches `areas.sensitive` (`Integrations`) and untrusted hook input reaches a file path. Code fired because the track is L, Risk is high and Public Surface isn't none. Chosen by the trigger table (L, self-chosen, unattended run).
- **Verdicts** (reports in `.sdlc/.work/findings/2026-11-29-l-integrations/`):
  - code-reviewer: r1 FAIL — H1, H2, H3, H4, M1, M2; r2 FAIL — R2-H1; r3 FAIL — R3-H1; r4 → PASS.
  - security: r1 FAIL — SEC-001, SEC-002, SEC-003; r2 → PASS (its medium R2-1 then fixed test-first).
  - Rounds stayed within the configured cap of 5. No finding was waived.
- **Fixed (high and bug findings), each test-first (`ReviewFindingTests.swift`, `ReviewRound2Tests.swift`):**
  - H1 / SEC-001: the session hook spooled the whole payload, prompt included, to a temp file. Both scripts now keep the payload in memory and pipe it to `plutil … -`. A temp file only ever holds the allow-listed fields, and a trap removes it (kill-mid-payload test).
  - H2 / SEC-003 / R2-L1 / R2-L2: owned scripts were written through a symlink. A symlink on the way from `~/.switchboard` down now refuses with `userOwned` before any script is written. Uninstall deletes nothing through one, and the scripts skip a symlinked `sessions` or `usage` folder.
  - H3: containers the user already had empty were removed. The record now keeps the keys the install created (`created`), and only those are removed when left empty.
  - H4: a statusLine without `type` was chained. Now `type` must be `"command"`.
  - M1 / R2-M1: a failed install whose undo also failed lost its record. The record now stays so uninstall can finish it (tested through SafeFS's `afterWrite` seam).
  - M2: the session id and event were checked after the shell stripped newlines. They are now checked exactly as plutil reads them, under `LC_ALL=C`. The NUL and non-ASCII cases are tested.
  - SEC-002 / R2-H1 / R3-H1: fish read the pointer unsafely. The first fix made fish refuse every pointer, and the second refused a pointer ending in a newline. fish now matches the raw content, sentinel included, and takes the regex group as the last output element.
  - Fixed in passing: M3 / SEC-006 (`command cat`), M4 (shell uninstall checks every block first), L8 (VS Code status accepts the pending value; `""` = System default), SEC-005 (the pointer is never printed), SEC-008 (quoted assignment), L6 (payload fixture used), F1 / F2 (block text and contract, fish indentation), R3-L1, R4-F1.
  - A hang that a round-2 test found: with stdin closed, `$(cat)` read its own pipe forever. Both scripts now start with `[ -e /dev/fd/0 ] || exec </dev/null`.
- **Tickets:**
  - M5: the hook spawns about 20 processes per event; measure the latency in S9.
  - M6 / [verify]: plutil's JSON null handling on macOS 14.0, the deployment target; seen working on this machine.
  - L1: a statusLine the user replaced can't be uninstalled; F8 needs a "forget" action.
  - L2: a kill between pin and record can orphan a pin; the next install replaces it.
  - L3: folders created for a missing file stay after uninstall.
  - L4 / SEC-004: pins and `record.original` hold copies of the user's settings outside rotation, like backups (SEC-009 in F1). A policy call for Tam.
  - L7: an interrupted install is tested for the shell only; feed failure paths and `set -u` are untested.
  - L9: an alias named `claude` beats the function [verify S8].
  - SEC-007: exact restore can race a Claude write to `settings.json` in the same instant.
  - R2-4 / R2-L4: temp files left by a SIGKILL aren't swept (they hold only allow-listed fields); sweep them in F3/F7.
  - R2-5: `makePrivateFolder` follows a symlinked app-support folder, the same pattern as F1's backups.
  - R3-L2: a partial read whose content ends in `x` could pass.
  - R4-L1: the wrapper with stdin closed and no user command is untested.
- **Drift and manual checks:**
  - Every Deviations line in the state file: the new `contract/integrations.md`; the brief's F1/F5 template error; lint-only test edits re-proven red at Base; two new review test files; the internal `store` / `safeFS` vars for the R2-M1 seam; extra public types.
  - No `manual` ACs.
  - The fish tests (`ShellFunctionTests.fishRunsWithThePointersProfile`, `FishFunctionTests`) are skipped on this machine because fish isn't installed. They are a held [verify S8] check for a machine with fish.
- **Security:** no secrets in the diff; the fixtures hold only fake paths and ids. No dependency was added, so no dependency audit applies.
- **Lessons filed:** none in `knowledge/` or `docs/sdlc/recurring-defects.md`, because they are outside F5's owned paths. Proposed for the coordinator:
  - recurring-defect lines for "a hook or wrapper spools an untrusted payload (with the prompt) to disk before filtering it" (High), "an owned file written through a symlink found in its place" (High), and "an uninstall that removes empty containers the user already had" (High);
  - a gotcha: fish `string` output always ends in a newline, so `string collect -N` keeps one, and `string match -r` prints the whole match before the groups;
  - a gotcha: `/bin/sh` with stdin closed hangs on `$(cat)`; guard with `[ -e /dev/fd/0 ]`.
