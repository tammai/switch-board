# Switchboard — Product spec (v1: macOS native, then Windows native)

Status: provisional until Phase 0 spikes pass (see `01-plan.md`). **[verify]** marks undocumented behaviour. Design decisions marked *(Orca)* are adopted from Orca's open-source implementation — see `data/orca-learnings.md`.

## 1. What it is
A menu-bar-only app (system tray on Windows) with a widget that keeps several Claude accounts signed in, switches the active one in one click, and shows each account's usage limits. It uses Orca when Orca is available and its own logic otherwise.

## 2. Scenarios
- Account A hits its 5-hour limit in Claude Code → menu bar shows B at 12% → one click → the next `claude` in any terminal runs as B; running sessions follow the *On switch* setting.
- Morning: Claude Desktop as Work; evening: Desktop as Personal, no logout.
- Switch accounts in Orca → menu bar, widget and plain terminals follow within seconds.

## 3. Scope
**In v1:** Claude Code (CLI + VS Code), Claude Desktop, Orca integration + sync, session handling on switch, usage monitor, macOS widget, notifications, doctor.
**Out of v1:** claude.ai in a browser, a main window or Dock icon, Windows (Phase 5), automatic switching without a user action, any cloud component.

## 4. Claude Code: profile routing *(Orca)*
Switchboard never swaps Claude's default login. Every managed account has its **own `CLAUDE_CONFIG_DIR`**; switching changes which folder new launches use.

| Item | Detail |
|---|---|
| **System default** | Your own `~/.claude` login, never modified. Always listed as an account named "System default". |
| **Managed profile** | `~/Library/Application Support/Switchboard/claude-profiles/<accountId>/home` — or Orca's profile home when Orca owns the account (§4c). |
| **Pointer** | `~/.switchboard/active-claude-config-dir`: the active profile's path, empty = System default. Written atomically on every switch. |
| **Terminals** | Opt-in shell integration (zsh/bash/fish) adds a `claude` function that re-reads the pointer on every launch, so existing shells follow switches without restarting *(Orca)*. A `CLAUDE_CONFIG_DIR` you set yourself is respected. |
| **VS Code extension** | Opt-in: on switch, write `CLAUDE_CONFIG_DIR` into the extension's environment setting and show "Reload VS Code to use <B>" **[verify S8]**. "Open VS Code as …" also available. |
| **Shared setup** | Each profile symlinks your shared Claude folders and files from `~/.claude` (skills, agents, commands, plugins, settings, CLAUDE.md); anything already present in the profile is left alone *(Orca)*. Optional shared `projects/` so conversations can resume across accounts **[verify S9]**. |
| **Adding an account** | Switchboard opens a terminal with `CLAUDE_CONFIG_DIR=<new home> claude` for you to log in, then reads the identity (account + organisation) from the profile; a duplicate of an existing account is refused. |

Why this model: no writes to Claude's Keychain items, no token write-back race between sessions, nothing to back up or restore for Code switches, and two accounts can run side by side naturally.

**Keychain rules (read-only use, for usage and identity)** *(Orca)*: default item `Claude Code-credentials`; profile item `Claude Code-credentials-<sha256(NFC(path))[0..8]>`; Keychain account `$USER` if it matches `^[a-zA-Z0-9._-]+$`, else `claude-code-user`; try path aliases (literal, realpath, `~/…`, `$HOME/…`, ± trailing slash); a profile never falls back to the default item. Windows/Linux: `.credentials.json` in the config dir.

**Tokens are never refreshed by Switchboard** *(Orca)* — Claude Code refreshes them when it runs. Stored `expiresAt` never decides validity alone.

## 4b. Claude Desktop
Quit gracefully → snapshot current login files → restore the target snapshot → relaunch **[verify S4]**. Login items: Cookies, Local Storage, Session Storage, IndexedDB, WebStorage, login keys in `config.json`. Every Desktop swap is backed up and verified, with automatic restore on mismatch. Never use Claude's Log out (it revokes the saved login). Connectors must be linked per account. Orca doesn't manage Desktop, so this is always native. Rules: `contract/desktop.md`.

## 4c. Orca first, native fallback (Claude Code)
Orca uses the same profile-routing model, so the two fit together: when Orca owns an account, Switchboard's pointer simply points at **Orca's profile home** for it. Orca keeps the tokens; terminals, VS Code and Orca agents share one config dir and one history.

| State | Detected by | Switch | Usage | Sessions |
|---|---|---|---|---|
| **Orca running** | app running + `orca` CLI reachable + supported version | `orca account select --agent claude --account <id\|system>` (or RPC `accounts.selectClaude` with `runningSessions`), then update pointer | `orca account list --json` (includes usage) | Orca moves its own panes; Switchboard handles terminals/VS Code per *On switch* |
| **Orca installed, not running** | app bundle present | Pointer only for terminals/VS Code; the selection is pushed to Orca when it next starts (latest change wins) | last-known Orca numbers + Switchboard's own sources | Native |
| **No Orca** / setting off | — | Native (§4) | Native (§5) | Native |

- Accounts found in Orca are listed as **Orca-owned** (metadata + profile path only, tokens never copied). Removing or re-signing them happens in Orca.
- `BackendResolver` re-checks on launch, on Orca launch/quit, before every switch, and after Orca updates (`doctor`).
- Settings: **Use Orca when available** (on), detected version/state, owner per account.

## 4d. Sync when Orca changes
One-way live mirror (Orca → Switchboard) for Orca-owned accounts, plus the active selection.

| Change in Orca | Switchboard does |
|---|---|
| Account added / renamed / removed | Lists / renames / hides it (history kept) |
| Active account switched | Updates the pointer, menu bar and widget; one notification (mutable); terminal/VS Code sessions follow *On switch* |
| Login needs sign-in | Shows *Sign in again in Orca* |
| Usage updated | Shows Orca's numbers, skips own polling for that account |
| Orca updated | Re-checks version and interface |

**Change signal:** RPC `accounts.subscribe` stream over Orca's local socket (endpoint + auth token in `<orcaUserData>/orca-runtime.json`) → fallback `orca account list --json` every 30 s. Debounced 2 s, applied as a diff; UI refreshes within ~5 s. Orca's RPC is internal, so it's used behind a version check and the CLI stays the fallback **[verify S10]**.

## 4e. Running sessions on switch
**Settings › On switch** — applies to popover, shortcut and widget switches alike *(Orca's ask / restart / keep)*:

| Option | Running Claude Code sessions in terminals |
|---|---|
| **Restart automatically** | Restart each session between turns: wait until it's idle (up to *Max wait*, default 2 min), exit gracefully, relaunch `claude --resume <id>` in the same tab (Terminal.app, iTerm2) or a new window in the same folder; the shell function picks up the new account. A session still busy after *Max wait* keeps running and is reported. A switch landing mid-restart restarts it again. |
| **New sessions only** (default) | Sessions keep running on their account; the next `claude` uses the new one. No risk: each session has its own config dir. |
| **Ask each time** | A notification lists running sessions with *Restart* / *Keep*. |

- Session id and busy/idle state come from **Claude Code hooks** (`SessionStart`, `UserPromptSubmit`, `Stop`, `SessionEnd`) that Switchboard adds (opt-in) — no guessing from file timestamps *(Orca)*.
- Never touched: sessions inside Orca (Orca moves those), Agent Teams sessions, remote/SSH and WSL terminals.
- VS Code extension sessions can't be restarted from outside → "Reload VS Code" notification.
- Claude Desktop: the app quits and relaunches on a Desktop switch, so a reply in progress stops; Switchboard asks first. Desktop chats live on Anthropic's servers per account.
- One notification sums up: "Switched to Personal · 3 restarted · 1 still running (busy)".

## 4f. Sessions dashboard
A live list of every running Claude Code session on this Mac, with per-session actions.

**Where it lives:** a **Sessions** tab in the popover, which can **pop out** into a floating dashboard panel (resizable `NSPanel`, stays on top optionally, closes back into the menu bar). Still no Dock icon or main window.

**Each row shows**
| Field | Source |
|---|---|
| Account (colour + label) | session's `CLAUDE_CONFIG_DIR` → profile |
| Project: folder name, git branch / worktree | hook `cwd` + `git` |
| Title: first prompt, trimmed (can be hidden for privacy) | transcript, read locally, kept in memory only |
| State: working · idle · **needs you** (permission / input) | hooks (`UserPromptSubmit`, `Stop`, `Notification`) |
| Where: Terminal / iTerm2 / VS Code / Orca / other + tab | process tree + hook payload |
| Model, context used, session cost | statusLine payload for that session |
| Started, last activity | hooks |

**Grouping and filters:** group by account (default), project or state; filter "needs you"; search by project or title.

**Row actions**
| Action | How |
|---|---|
| **Focus** | Bring its terminal tab or window to front: Terminal.app / iTerm2 by tty (AppleScript), VS Code by folder (`code <cwd>`), Orca via Orca's CLI/deep link **[verify S11]** |
| **Move to account…** | Restart *this* session on another account between turns: exit gracefully, relaunch `CLAUDE_CONFIG_DIR=<B> claude --resume <id>` in the same tab (needs shared history, §4). Orca sessions → *Switch in Orca* |
| **Stop** | Graceful exit (SIGINT → SIGTERM), with confirmation if working |
| **Copy resume command** | `claude --resume <id>` with the right account |
| **Open folder / Reveal transcript** | Finder |

**Bulk:** select several → *Move to account…* or *Stop*; "Move everything on A to B" (handy when A hits its limit).

**Attention:** the menu bar icon shows a badge with the number of sessions that **need you**; clicking a "needs you" notification focuses that session. Medium/large widgets show "4 running · 1 needs you".

Sessions started before hooks were installed appear from the process scan with limited info (account, folder, where) and a hint to restart them for full details.

## 5. Usage monitoring
One figure set per account (limits belong to the subscription). Sources in priority order:

1. **Orca** (`orca account list --json`) for Orca-owned accounts while Orca runs.
2. **Claude Code statusLine feed** *(Orca)* — Claude ≥ 2.1.80 passes `rate_limits` (5-hour, 7-day) to the statusLine command on every API response. Switchboard's opt-in statusLine wrapper writes them per config dir to `~/.switchboard/usage/` (atomic, ≤ every 15 s) and then runs your own statusLine command unchanged **[verify S6]**. No extra API calls.
3. **Usage endpoint polling** (fallback): `GET https://api.anthropic.com/api/oauth/usage` with `Authorization: Bearer`, `anthropic-beta: oauth-2025-04-20`, `User-Agent: claude-code/<version>`; parse `five_hour`, `seven_day`, model-scoped weekly from `limits[]` (`kind: weekly_scoped`), `extra_usage`; accept `used_percentage` or `utilization`; `resets_at` as seconds, ms or ISO. Honour the profile's `settings.json` proxy. Only with an unexpired token; respect `Retry-After` on 429 (Orca notes polling 429s) **[verify S3]**.
4. **Claude Desktop token** on the same endpoint for Desktop-only accounts **[verify S5]**.

Always show data age; never a guessed number. Notifications at 80% / 95% name the account with the most headroom and offer *Switch*.

## 6. UX — menu bar only
Visual design, appearances (Light, Dark, Liquid Glass, accessibility settings) and components: see `DESIGN.md`. Mockups: the Switchboard design canvas.

No main window, no Dock icon (`LSUIElement`); one `MenuBarExtra` popover (`.window`, ~360 pt). No other windows except the optional pop-out Sessions panel and a terminal opened for adding an account.

**Menu bar icon:** active Code account's initials + 5-hour ring (green < 60, amber < 85, red ≥ 85) + badge for sessions that need you. Right-click: quick switch + Quit.

**Popover tabs**
1. **Accounts** — active account per surface (Code · Desktop); rows with colour, label, owner badge (Orca / Switchboard / System), plan, 5-hour bar + reset, weekly bar, status. Row actions: *Switch Code*, *Switch Desktop*, *Switch both*, *Open Terminal as*, *Open VS Code as*. Footer: *Add account…*, refresh, data age.
2. **Sessions** — the dashboard (§4f), with a pop-out button.
3. **Usage** — 7-day sparkline per account, upcoming resets.
4. **Activity** — last 20 switches with results (Desktop entries offer *Restore*).
5. **Settings** — Use Orca when available (+ state), On switch (Restart / New sessions only / Ask) + Max wait, integrations (shell, VS Code, statusLine feed, session hooks, shared history), thresholds, launch at login, shortcuts, widget privacy, *Run doctor*, Quit.

**Shortcuts:** ⌃⌥⌘C popover; ⌃⌥⌘S Sessions panel; ⌃⌥⌘1–9 switch Code to account N (each changeable in Settings; three modifiers so no common app shortcut is taken); in the panel ↑↓ select, ↩ focus, ⌘M move.

**Widget (WidgetKit)** — small: one account's 5-hour ring, reset, weekly %, tap opens popover; medium: up to 3 accounts with *Switch* buttons; large: up to 6 accounts with status and data age. Reads only the app's snapshot (no secrets, no network); stale → greyed with age; app not running → *Open Switchboard*; labels only by default.

**Windows (Phase 5):** same tabs in a tray flyout; Windows 11 Widgets board provider.

## 7. Architecture
Two native apps, one contract (`contract/`: behaviour spec, `schema.sql`, fixtures incl. usage and statusLine payloads, `orca.md`).

```
mac/ Swift 6, SwiftUI                         windows/ C# .NET 8, WinUI 3
  App/         MenuBarExtra, popover            App/         tray, flyout
  Core/        Vault (GRDB, Keychain read), SafeFS, Pointer
  Profiles/    create, share-links, identity, keychain naming
  Integrations/ShellHook, VSCodeEnv, StatusLineFeed, SessionHooks (install/uninstall, chain user config)
  Backends/    BackendResolver, OrcaBackend (CLI + RPC), NativeBackend, OrcaSync
  Providers/   Code (pointer), Desktop (snapshot swap)
  Sessions/    registry (hooks + process scan), restart planner, focus (AppleScript/VS Code/Orca), per-session move
  Usage/       sources: Orca, statusLine files, endpoint poller, Desktop token
  Platform/    NSWorkspace, AppleScript, SMAppService
  Widget/      WidgetKit extension (sandboxed, App Group snapshot)
```
- Swift 6 strict concurrency, `@Observable`, actors for Vault/Usage/Sessions.
- Every edit to a user file (`~/.zshrc`, Claude `settings.json`, VS Code settings) is opt-in, wrapped in a marked block, backed up, reversible from Settings, and chains anything the user already had (statusLine, hooks) instead of replacing it.
- Widget bridge: App Group container; app writes `widget-snapshot.json` and reloads timelines; widget `SwitchAccountIntent` writes `switch-request.json` + Darwin notification **[verify S7]**.
- Distribution: hardened runtime, app not sandboxed (widget sandboxed), Developer ID + notarization.
- Windows: profiles under `%LOCALAPPDATA%\Switchboard\claude-profiles`, `.credentials.json` per config dir, PowerShell/cmd shell integration, Windows Terminal restart (`wt -w 0 nt -d <cwd> claude --resume <id>`), Orca via named pipe/CLI.

## 8. Security
- Switchboard stores no Claude Code tokens at all (they stay in Claude's own Keychain items); Desktop snapshots live in a 0700 folder; SQLite holds no secrets; logs redact token-like strings (tested).
- Network: Anthropic usage endpoint and an optional update check only; Orca over its local 0600 socket.
- Optional Touch ID / Windows Hello before switching.

## 9. Risks
| Risk | Mitigation |
|---|---|
| Claude changes Keychain naming / config layout | Alias lookups, doctor checks, read-only use for Code |
| Usage endpoint changes or 429s | statusLine feed first, Retry-After, "unknown" not guesses |
| Orca changes its CLI/RPC | Version check, CLI fallback, native fallback for non-Orca accounts |
| Edits to user config clash with the user's own | Marked blocks, chaining, backups, one-click uninstall |
| Auto-restart interrupts work | Only between turns, max wait, default *New sessions only* |
| Desktop file layout changes | Shape checks, refuse to write, auto-restore |
| Two codebases drift | Shared contract fixtures; mac is the reference |
| Terms of service | Separate legitimate accounts only; no automated limit pooling |

## 10. Acceptance criteria
- Switching Code A → B → System → A: a new `claude` in an already-open terminal runs as the selected account each time; no Claude Keychain item is modified.
- With *New sessions only*, running sessions keep working on their account; with *Restart automatically*, idle sessions in Terminal.app/iTerm2 resume their conversation on the new account in the same tab; busy ones are reported.
- Sessions dashboard lists every running session within 2 s of it starting, with correct account and state; *Focus* brings the right Terminal/iTerm2 tab forward; *Move to account* resumes the same conversation on the other account in the same tab.
- Desktop swap A → B → A keeps both signed in after relaunch.
- With Orca running, a switch from Switchboard shows in Orca and vice versa within ~5 s; Orca-owned accounts are never copied.
- Usage shows for every account with correct reset times, mostly without endpoint polling while sessions run.
- Uninstalling integrations from Settings restores `~/.zshrc`, Claude settings and VS Code settings exactly.
- Widget reflects changes within 10 s; widget switch = popover switch; snapshot has no tokens or emails (labels-only mode).
- `grep` of logs and DB finds no token strings.
