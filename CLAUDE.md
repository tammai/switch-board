# Switchboard — rules for Claude Code

Menu-bar-only Claude account switcher with a widget. Native Swift on macOS (`mac/`), WinUI 3 on Windows (`windows/`, Phase 5); shared contract in `contract/`.

Read first: `docs/SPEC.md`, `docs/DESIGN.md` (before any UI work), `docs/01-plan.md`, `docs/03-playbook.md`, `docs/schema.md`, `docs/orca-learnings.md`, `contract/`. Work phase by phase; tick the plan; log decisions in `docs/log.md`.

## Hard rules
- **Profile routing only.** Switching Claude Code = (Orca select if Orca owns the account) + pointer write. Never write, copy, refresh or delete Claude Code tokens or `~/.claude` credentials.
- Read Keychain items with the exact naming/alias rules in `docs/orca-learnings.md` §2; a profile never falls back to the default item.
- Orca first via `BackendResolver`; Orca's CLI is the stable surface, RPC only behind a version check. Never write Orca's data except `orca account select`.
- User config edits (shell rc, Claude settings, VS Code settings) are opt-in, in marked blocks, backed up, chained with existing config, and fully reversible.
- Session restarts only between turns, never SIGKILL, never inside Orca / Agent Teams / remote terminals; obey *On switch* for every switch origin.
- Claude Desktop writes go through `SafeFS` (capture → backup → write → verify → auto-restore). Never call Claude's logout.
- No secrets in logs, SQLite, snapshots or the widget. Tests assert this.
- Tests never touch the real home, Keychain, Orca or Claude data: temp `HOME`, fake Keychain, fake `orca` CLI.
- No main window, no Dock icon; UI lives in the popover tabs, the widget, and the optional pop-out Sessions panel (`NSPanel`).
- Behaviour changes go into `contract/` first. Approval gates in the plan = stop and ask Tam.

## macOS conventions
- Swift 6 strict concurrency, SwiftUI, `@Observable`, actors, async/await. Apple frameworks + GRDB.swift + KeyboardShortcuts only.
- Targets: `Switchboard`, `SwitchboardWidget`, `SwitchboardShared`. XcodeGen `project.yml` is the source of truth.

## Windows conventions (Phase 5)
- C# / .NET 8, Windows App SDK, WinUI 3, MVVM Toolkit, H.NotifyIcon.WinUI; same contract tests.

## Loop
explore → plan → implement → verify (`swiftlint && xcodebuild test …`) → log. Spikes in `spikes/`, then update SPEC/contract and archive.
