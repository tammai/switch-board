# Playbook — decision rules

## Switching Claude Code
- A switch = (Orca-owned account and Orca running → `orca account select` first) → write the pointer atomically → refresh UI and widget → apply *On switch* to running terminal sessions.
- Never write, copy or refresh Claude Code tokens. Never modify `~/.claude` credentials. If an account's token is expired, show "Run Claude once as <account> to refresh" — Claude Code refreshes it.
- System default is always available and can't be removed.
- Adding an account that resolves to an existing account + organisation → refuse, offer to rename the existing one.
- A user-set `CLAUDE_CONFIG_DIR` in the shell wins over the pointer.

## Profiles
- Share-links only into empty or missing targets; anything already in a profile is user-owned and left alone.
- Profile folder missing → status "Profile missing — sign in again or remove".
- Look up Keychain items through all path aliases; a profile never reads the default item.

## Running sessions (Settings › On switch)
- **Restart automatically:** only between turns (hook state idle). Wait up to *Max wait*; exit with SIGINT, then SIGTERM after 5 s, never SIGKILL; relaunch `claude --resume <id>` in the same tab (Terminal.app, iTerm2) or a new window in the same cwd. Busy after *Max wait* → leave it, report it. Another switch during a restart → restart again (max 3), then leave it and report.
- **New sessions only:** touch nothing; report "N sessions still on <A>".
- **Ask each time:** notification with *Restart* / *Keep*; an answer to an outdated switch does nothing.
- Never touch sessions inside Orca, Agent Teams sessions, or remote/SSH/WSL terminals.
- VS Code extension → "Reload VS Code to use <B>" in every mode.

## Sessions dashboard
- Per-session *Move to account* follows the same restart rules (between turns, graceful, max wait) regardless of the *On switch* setting; it never changes the active account.
- *Stop* on a working session needs confirmation; never SIGKILL.
- Orca sessions: *Focus* and *Switch in Orca* only — never stop or restart them from Switchboard.
- Titles come from the transcript, are kept in memory only, and are hidden when *Show session titles* is off.
- A session that disappears (process gone) is removed from the list within 2 s; a crashed session (no `SessionEnd`) is shown as "ended unexpectedly" for 1 min with *Copy resume command*.

## Orca
- Check `BackendResolver` before every Claude Code action; Orca updates → re-check before the next delegated call.
- Orca-owned accounts: metadata + profile path only; sign-in, re-sign-in and removal happen in Orca.
- Orca running → its changes win and Switchboard follows (pointer, UI, *On switch*). Orca not running → Switchboard may switch terminals; push the selection to Orca when it starts if Switchboard's change is newer.
- RPC fails or version unknown → use the CLI; CLI fails → treat as "installed, not running".
- Never call Orca to sign in or remove accounts on Tam's behalf without asking.

## Usage
- Source order: Orca → statusLine feed → endpoint poll → Desktop token. Label the source in the row tooltip.
- Endpoint: only with an unexpired token; 429 → honour `Retry-After` (else back off 1, 2, 4 … 30 min); 401 → mark "auth error", no refresh.
- Unknown shape → "unknown", never a guessed number. Data older than 2 intervals → greyed with age.

## User config edits (shell rc, Claude settings, VS Code settings)
- Opt-in per integration; marked block `# >>> switchboard >>>` … `# <<< switchboard <<<` (or a JSON key Switchboard owns); back up before every edit.
- Chain, don't replace: an existing statusLine command is called by the wrapper; existing hooks stay alongside Switchboard's.
- Uninstall restores the file exactly; if the user changed the block by hand → don't overwrite, show the diff.

## Claude Desktop
- Capture → backup → write → verify → auto-restore on mismatch. Never Log out. Ask before quitting while a reply/task runs. Unknown file shapes → don't write, mark "needs update".

## Widget
- Reads only `widget-snapshot.json`; switch = request to the app; app not running → *Open Switchboard*; requests older than 30 s are ignored.

## Stop and ask Tam
- Any approval gate in `01-plan.md`
- A spike result contradicting SPEC
- Anthropic or Orca changes that make a feature unsafe
