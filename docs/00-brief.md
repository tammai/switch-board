# T-20261129-01 · Claude account switcher — Brief

## Goal
A menu-bar-only app (working name **Switchboard**) that holds several Claude accounts, switches between them in one click, and shows each account's usage limits at a glance — the iPhone-app experience, on the desktop.

## Deliverable of this task
A spec pack that Claude Code can build from: product spec, plan, runbook, playbook, data schema and a repo `CLAUDE.md`.

## Scope (from Tam's answers)
- Surfaces: **Claude Code (CLI + VS Code)** and **Claude Desktop app** (claude.ai in a browser is out of scope)
- Platform: **macOS first** (native Swift), Windows later (native WinUI 3)
- UI: **menu bar / system tray only** — no main window, no Dock icon
- **Widget:** macOS desktop / Notification Center widget (WidgetKit); Windows 11 Widgets board later
- Builder: Claude Code, from this pack

## Product "done" (v1)
1. Add an account once per surface; never re-enter credentials to switch.
2. Switch the active account from the menu bar in ≤ 2 clicks.
3. See 5-hour and weekly usage for every account, with reset times and data age — in the popover and in a widget, which can also trigger a switch.
4. Running sessions follow a setting: restart automatically on the new account, or keep running and use the new account for new sessions only.
5. Claude Code switches never modify any login (profile routing); Claude Desktop swaps are backed up and reversible.
6. No secret is ever written to logs, SQLite or plain files outside the app's protected folder.

## Constraints
- No official multi-account or usage API exists. Credential formats and usage endpoints are undocumented and may change → isolate them behind provider modules and fail safe.
- Learn from Orca (open source, same problem space): reuse its proven model — see `data/orca-learnings.md`.
- Never call Claude's own **Log out** to switch: it revokes the token server-side and kills the saved copy.
- For separate, legitimate accounts (work / personal / client). Not for pooling accounts to dodge limits.

## Assumptions (change these if wrong)
- macOS: Swift 6 + SwiftUI `MenuBarExtra`, non-sandboxed, Developer ID distribution (not Mac App Store — the app must read other apps' Keychain items and files).
- Windows: C# / .NET 8 + WinUI 3 (Windows App SDK) with a tray icon.
- Two separate native codebases; they share a written contract (behaviour spec, schema, test fixtures), not code.
- Personal tool first; signing/notarization and public release are later decisions.
- macOS 26 Tahoe primary (Liquid Glass); macOS 14–15 supported with standard-material fallback.
