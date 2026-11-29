# Integrations (contract)

The four opt-in integrations of F5 and the files they write. Both apps implement these rules; mac is the reference
(`mac/SwitchboardShared/Integrations/`). **[verify Sn]** marks a Claude Code or VS Code behaviour a held Phase 0 spike
must still confirm. Each rule names the test that proves it (`mac/SwitchboardTests/Integrations/<File>` › suite).
Fixtures: `contract/fixtures/integrations/`.

## I0. Common rules

- **I0.1** Every integration has `install`, `uninstall` and `status`. Nothing is installed unless the user turns it on;
  the app never installs one on launch.
- **I0.2** Every edit of a user file goes through `SafeFS` (contract C3): backup, atomic write, read-back check,
  marked block or owned value. A block or value that differs from what Switchboard last wrote is never overwritten:
  install and uninstall refuse (`editedByHand`) and leave the file as it is.
- **I0.3** Before an integration first edits a user file that no installed integration edits yet, Switchboard pins a
  copy of the file as it was (or records that it was absent) in
  `~/Library/Application Support/Switchboard/integrations/originals/<key>/` (a backup folder in the C3.9 format,
  0700; `<key>` = the first 16 hex characters of sha256 of the file's resolved path). Pins don't rotate with the 20
  ordinary backups, so uninstall can restore the exact bytes however many edits came between. When the last
  integration using the file is uninstalled, the pin is moved back into `backups/`, where it rotates like any backup.
- **I0.4** Uninstall restores each file byte for byte when nothing else in it changed since the install: a marked
  block is cut out exactly (C3.6); for a JSON file, once Switchboard's values are removed, a file whose JSON equals the
  pinned original gets the original bytes back (a file that didn't exist is removed again). When the user changed
  something else in the file, only Switchboard's part is removed and everything else is kept.
- **I0.5** A file Switchboard can't parse safely (VS Code `settings.json` with comments, invalid JSON) is never written:
  install refuses (`unsupportedFile`).
- **I0.6** Each integration's own record is
  `~/Library/Application Support/Switchboard/integrations/<name>.json` (0600, folder 0700), `name` one of `shell`,
  `vscode`, `statusline`, `hooks`. It is written before the first user-file edit (`phase: installing`) and after the
  last (`phase: installed`), so a kill mid-install leaves a record that uninstall can finish from. It holds paths,
  block bodies and the JSON values Switchboard wrote, never a token.
- **I0.7** `status` is `notInstalled`, `installed`, or `needsAttention(<reason>)` when the record exists but a file no
  longer holds what Switchboard wrote (edited by hand, removed, an install that was interrupted).
- **I0.8** Files Switchboard owns outright (the scripts below) are written atomically and removed on uninstall. A
  symlink in their place, or on the way to them from `~/.switchboard` down, is the user's: install refuses
  (`userOwned`) before writing any script, nothing is written through it, and uninstall deletes nothing through it.
- **I0.9** A JSON container the user already had (an empty `hooks` object, an empty event array, an empty
  `claudeCode.environmentVariables`) is theirs and stays; only keys the install created are removed when left empty.

## I1. Shell function (`shell`) [verify S8]

- **I1.1** Files: `~/.switchboard/shell/claude.sh` (zsh and bash) and `~/.switchboard/shell/claude.fish` (0644).
- **I1.2** Install adds a marked block to `~/.zshrc` (created if missing), to `~/.bashrc` and `~/.bash_profile` when
  they exist, and to `~/.config/fish/conf.d/switchboard.fish` when `~/.config/fish/` exists. The zsh/bash block body:
  ```sh
  # Switchboard: `claude` runs as the account chosen in the menu bar. Turn it off in Switchboard Settings.
  if [ -r "$HOME/.switchboard/shell/claude.sh" ]; then . "$HOME/.switchboard/shell/claude.sh"; fi
  ```
  The fish block body sources `claude.fish` the same way.
- **I1.3** The `claude` function, on every launch:
  1. A non-empty `CLAUDE_CONFIG_DIR` already in the environment (set by the user, or injected by Orca) wins: run
     `claude` unchanged.
  2. Pointer missing, or empty / only whitespace after one trailing newline is dropped: run `claude` with no
     `CLAUDE_CONFIG_DIR` (System default).
  3. Pointer content is one absolute path (starts with `/`, no LF or CR): run `claude` with `CLAUDE_CONFIG_DIR` set to
     it for that command only (the shell's own environment is unchanged).
  4. Anything else (unreadable, relative, several lines) or a path that isn't a folder: print one line to stderr
     naming the problem and `command claude` as the way round it, exit 1, and don't start `claude`.
  The pointer's content is data: it is quoted everywhere, never evaluated and never printed, and it is read with
  `command cat` so a user's own `cat` alias or function can't change it. A read that fails part way refuses (step 4).
  Arguments pass through unchanged and the exit status is `claude`'s.
- **I1.4** The function re-reads the pointer on every launch, so an open shell follows a switch.

## I2. VS Code environment (`vscode`) [verify S8]

- **I2.1** File: `~/Library/Application Support/Code/User/settings.json`, key `claudeCode.environmentVariables`,
  an array of `{"name": …, "value": …}`. Switchboard owns exactly one entry, `{"name": "CLAUDE_CONFIG_DIR", "value":
  <the active profile's path>}`; other entries are the user's and stay in place.
- **I2.2** Install writes the entry for the pointer's current target; each switch (`apply`) rewrites it; System
  default removes it (the key goes away when nothing else is in it and the install created it, I0.9). An invalid
  pointer is refused.
- **I2.3** A `CLAUDE_CONFIG_DIR` entry the user added, or a key that isn't an array of objects, is the user's:
  install refuses (`userOwned`).
- **I2.4** The record keeps the value last written and the one being written (`""` for System default), so a kill
  between the record and the file still recognises the entry, or its absence, as Switchboard's.

## I3. statusLine feed (`statusline`) [verify S6]

- **I3.1** File: `~/.switchboard/bin/switchboard-statusline` (0755, `/bin/sh`). Claude settings:
  `~/.claude/settings.json` key `statusLine` (profiles share it through their symlinked `settings.json`).
- **I3.2** No statusLine before → Switchboard writes `{"type": "command", "command": "'<wrapper>'"}`. An existing
  `{"type": "command", "command": <cmd string>, …}` (`type` present) is chained: every other key (`padding`) is kept and
  the command becomes `'<wrapper>' '<cmd>'` (each single-quoted for `/bin/sh`). Any other shape is the user's: install
  refuses (`userOwned`). Uninstall puts the user's original value back.
- **I3.3** The wrapper reads the statusLine payload from stdin. When it holds `rate_limits` and the feed file for this
  config dir is missing or at least 15 s old (by its modification time; a time in the future counts as old), it writes
  the feed file (never through a symlinked `~/.switchboard` or `usage` folder). The payload is read into memory and
  handed to `plutil` on stdin; it is never written to disk (a closed stdin reads as empty). Then it runs the user's
  command with `/bin/sh -c`, the same stdin, and exits with its status; without one it prints nothing. The feed step
  never prints and never changes the exit status.
- **I3.4** Feed file: `~/.switchboard/usage/<key>.json` (0600, folder 0700), written to a temp file in the same folder
  and renamed. `<key>` = first 16 hex characters of sha256 over the UTF-8 bytes of the config dir: the
  `CLAUDE_CONFIG_DIR` Claude ran with, or `$HOME/.claude` when it is unset or empty, with trailing slashes removed (no
  other normalisation). This is the one rule of contract U2.1 (`StatusLineFeed.feedFile`), which the usage reader
  also uses; `Wiring/StatusLineEndToEndTests` runs this wrapper and reads its file back through the reader.
  Content (fixture `usage-feed.json`):
  `{"version": 1, "configDir": <path>, "writtenAt": <epoch seconds>, "rate_limits": <the payload's value, verbatim>}`.
  The file is a cache rewritten every 15 s: it isn't fsynced, and a reader treats an unparseable file as no data.

## I4. Session hooks (`hooks`) [verify S9, S11]

- **I4.1** File: `~/.switchboard/bin/switchboard-session-hook` (0755, `/bin/sh`). Claude settings:
  `~/.claude/settings.json` key `hooks`. For each of `SessionStart`, `UserPromptSubmit`, `Stop`, `SessionEnd`,
  `Notification`, Switchboard appends one group `{"hooks": [{"type": "command", "command": "'<hook script>'"}]}` (no
  matcher) after the user's own groups, which stay as they are. Uninstall removes exactly those groups, then an event
  the install created and left empty, then `hooks` if the install created it and it is empty (I0.9). A group naming the
  hook script that differs from Switchboard's is refused (`editedByHand`).
- **I4.2** The hook reads the payload from stdin into memory (it carries the prompt, so it never touches disk; a
  closed stdin reads as empty) and writes `~/.switchboard/sessions/<sessionId>.json` (0600, folder 0700) through a temp
  file holding only the fields below, then a rename; a symlinked `~/.switchboard` or `sessions` folder is never written
  through. It never prints and always exits 0, so it can't block a prompt or a session.
- **I4.3** `session_id`, as plutil reads it (a trailing newline is not dropped), must match `^[A-Za-z0-9_-]{1,128}$`
  in the C locale, and `hook_event_name` must be exactly one of the five events; anything else writes nothing.
  `SessionEnd` removes the session's file.
- **I4.4** File content (fixture `session.json`), only these keys; the prompt, the notification text and every other
  payload field are never written:

  | Key | Value |
  |---|---|
  | `version` | 1 |
  | `sessionId` | payload `session_id` |
  | `event` | the hook event |
  | `state` | `SessionStart` → `idle`, `UserPromptSubmit` → `working`, `Stop` → `idle`, `Notification` → `needs_you` |
  | `updatedAt` | epoch seconds of this event |
  | `startedAt` | epoch seconds of `SessionStart`, kept from the previous file; absent for a session started before the hooks |
  | `cwd`, `transcriptPath` | payload `cwd`, `transcript_path` (absent when missing) |
  | `configDir` | the hook's `CLAUDE_CONFIG_DIR`; absent = System default |
  | `claudePid` | the hook's parent process id (Claude Code) [verify S9] |
  | `tty` | that process's terminal, e.g. `ttys003`; absent when it has none |
