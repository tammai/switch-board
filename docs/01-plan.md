# Plan

Status legend: `[ ]` todo · `[x]` done · `[!]` approval gate (stop and ask Tam)

## Phase 0 — Spikes on macOS
Throwaway Swift scripts under `spikes/`, results in `log.md`. Several spikes now only *confirm* behaviour already implemented in Orca (`data/orca-learnings.md`).

- [ ] **S10 Orca** (first; read-only half done 2026-11-29 → `contract/orca.md`, Orca 1.4.281; `orca account select`, RPC and Orca-quit behaviour still open) — Orca userData path; `orca account list --json` shape (accounts, active id, usage, needsSignIn, profile home or how to derive it); `orca account select` incl. `system`; RPC `accounts.subscribe` over the socket in `orca-runtime.json` (auth token, message format); minimum Orca version. Write `contract/orca.md`.
- [ ] **S1 Profiles + Keychain** — create a profile with `CLAUDE_CONFIG_DIR`, log in, confirm the Keychain item name/account rules and alias spellings; read identity from the profile; Keychain access prompt for a non-sandboxed Swift app.
- [ ] **S3 Usage endpoint** — confirm response shape against Orca's parser; record fixtures; observe 429 / Retry-After behaviour.
- [ ] **S6 statusLine feed** — Claude ≥ 2.1.80 `rate_limits` in the statusLine payload; wrapper that records them per config dir and then runs the user's own statusLine unchanged.
- [ ] **S8 Pointer integrations** — `claude` shell function for zsh/bash/fish re-reading the pointer; respecting a user-set `CLAUDE_CONFIG_DIR`; VS Code extension environment setting for `CLAUDE_CONFIG_DIR`.
- [ ] **S9 Sessions** — hooks (`SessionStart`, `UserPromptSubmit`, `Stop`, `SessionEnd`) give session id, pid, cwd, busy/idle; restart between turns in Terminal.app (`do script … in tab`) and iTerm2 (`write text`); shared `projects/` lets `--resume` work across accounts.
- [ ] **S11 Session dashboard plumbing** — focus a session's tab by tty in Terminal.app and iTerm2; focus VS Code by folder; focus an Orca pane (CLI/deep link?); `Notification` hook for "needs you"; per-session statusLine payload (model, context, cost) keyed by session id; per-session move with `--resume` across accounts.
- [ ] **S4 Desktop swap** — graceful quit, snapshot/restore, relaunch; survives a Claude update.
- [ ] **S5 Desktop usage** — can the Desktop login's token read the usage endpoint?
- [ ] **S7 Widget bridge** — App Group snapshot + interactive switch intent.
- [!] Gate: review spike results with Tam; update SPEC and `contract/` before Phase 1.

(S2 token refresh and S8-old token write-back are dropped: Switchboard never refreshes tokens and never swaps the default login.)

## Phase 1 — macOS core + Claude Code
- [ ] Xcode project (XcodeGen; app + widget + shared framework), SwiftLint, tests, `CLAUDE.md`
- [x] `contract/`: behaviour spec, `schema.sql`, fixtures, `orca.md`
- [x] `Vault` (GRDB, read-only Keychain client), `SafeFS` (atomic write, marked blocks, backups), `Pointer`
- [x] `Profiles`: create, share-links (never replace user-owned), identity, keychain naming + aliases
- [x] `BackendResolver` + `OrcaBackend` (CLI; RPC not built, gate off until S10 confirms it) + `NativeBackend`
- [x] `OrcaSync` (30 s polling, diff + debounce; subscribe waits for the RPC)
- [x] `CodeProvider`: switch = Orca select (if owned) + pointer write; add account flow
- [x] `Integrations`: shell hook, VS Code env, statusLine feed, session hooks — each install/uninstall, opt-in, chained (built and tested on a temp `HOME` only; installing into the real files is the gate below)
- [x] `Sessions`: registry from hooks, restart planner (Restart / New only / Ask)
- [x] `Usage`: Orca → statusLine → endpoint poller (Retry-After, proxy) → Desktop token (Desktop token is a stub, [verify S5]; sources are wired together in F10)
- [x] `GlassStyle` helper (Liquid Glass on 26+, materials fallback) + appearance/accessibility environment handling per `DESIGN.md` (built; never looked at, the app was not launched)
- [x] Popover (5 tabs), notifications (built and unit-tested; never looked at, the app was not launched)
- [x] **Sessions dashboard**: tab + pop-out `NSPanel`, grouping/filters/search, row actions (focus, move, stop, copy resume, reveal), bulk move, "needs you" badge and notifications (built and unit-tested; never looked at; no title/model/context/cost, no git branch, no focus from a needs-you notification)
- [x] Tests: temp `HOME`, fake Keychain, fake `orca` CLI, fixture payloads (798 tests)
- [!] Gate: installing integrations into Tam's real `~/.zshrc`, Claude `settings.json`, VS Code settings

## Phase 2 — macOS Claude Desktop
- [x] `DesktopProvider`: detect, graceful quit, snapshot/restore, relaunch, verify + auto-restore (built and tested on fakes in a temp HOME; every Claude file fact is [verify S4]; `contract/desktop.md`)
- [x] Confirmation when a reply/task is running (asks whenever Claude runs: a running reply can't be detected; never looked at, the app was not launched)
- [x] Fix: a switch keeps the outgoing account's previous snapshot in `desktop-previous/`, puts it back on failure or after a kill, and leaves it alone when no login items are live (`2026-11-30-s-desktop-outgoing-snapshot`)
- [x] Fix: *Switch Anyway?* when a switch is refused for an unsaved Desktop login (after *Sign in another account*); the login is kept in the switch's backup (`2026-11-30-m-desktop-switch-anyway`)
- [x] Fix: a Code switch no longer clears the popover's Desktop recovery message (`2026-11-30-s-code-switch-keeps-message`)
- [!] Gate: first real Desktop swap

## Phase 3 — macOS widget
- [ ] Widget extension, App Group snapshot writer, small/medium/large, `SwitchAccountIntent`, privacy mode, snapshot tests

## Phase 4 — macOS polish
- [x] Fix: the pointer repair follows System default again (found at the first launch; `2026-12-01-m-pointer-repair-system-default`)
- [ ] Run the `DESIGN.md` §13 QA matrix; app icon in Icon Composer (Default/Dark/Clear/Tinted)
- [x] Usage tab sparklines, Activity tab, launch at login (built in F8; never looked at, the app was not launched)
- [x] Global shortcuts: ⌃⌥⌘C popover, ⌃⌥⌘S Sessions panel, ⌃⌥⌘1–9 switch Code, recorders in Settings (`KeyboardShortcuts` 3.1.0; contract A7; never pressed, the app was not launched)
- [x] Doctor: Settings › Run doctor checks Orca, Claude Code and Claude Desktop versions, the active-account file, profiles and integrations; fixes only Switchboard's own state (`contract/doctor.md`; never looked at, the app was not launched)
- [ ] Developer ID signing + notarization  [!] gate

## Phase 5 — Windows (WinUI 3)
- [ ] Spikes: `.credentials.json` per config dir, Desktop swap under `%APPDATA%\Claude`, PowerShell/cmd shell hook, Windows Terminal restart, Orca named pipe + CLI, Widgets board provider
- [ ] .NET 8 + Windows App SDK app, tray flyout, same `contract/` tests
- [ ] MSIX packaging / signing  [!] gate

## Approval gates (stop and ask)
- First edit to Tam's real shell rc, Claude `settings.json`, VS Code settings, or Claude Desktop data
- Deleting any profile, snapshot or backup
- Signing, notarization, publishing or open-sourcing
- Any network call other than the Anthropic usage endpoint and update checks
