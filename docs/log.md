# Log

## 2026-11-29
- Intake. Scope: Code + Desktop + claude.ai; macOS first; deliverable = spec pack for Claude Code.
- Research: no native multi-account in Claude Desktop/claude.ai for different emails (mobile apps have it since autumn 2026). Community tools confirm the techniques: `CLAUDE_CONFIG_DIR` profiles and default-login swap for Code; login-file snapshot swap for Desktop.
~~- Decision: Tauri 2 + Nuxt 4 SPA~~ (superseded below)
- Decision: Code default = *active-login swap* (CLI, VS Code and Desktop's Code tab all follow); *profile mode* optional for running two accounts in parallel.
- Decision: claude.ai handled by isolated in-app webviews rather than touching browser cookies.
- Not yet verified (Phase 0): Keychain/JSON formats, usage endpoint shape, safe token refresh, WKWebsiteDataStore isolation, Google sign-in in embedded webviews.
- Change (Tam): **menu bar only**, **native Swift** on macOS, **WinUI 3** on Windows. Main window removed; history chart, activity log and settings move into the popover. claude.ai windows stay as on-demand windows opened from the menu.
- Decision: two native codebases sharing a `contract/` folder (provider behaviour spec, SQLite DDL, JSON fixtures of Claude file shapes, usage-response fixtures) so both apps behave identically.
- Decision: macOS app non-sandboxed + Developer ID (needs other apps' Keychain items and Claude's data folder); expect a one-time Keychain "Always Allow" prompt for `Claude Code-credentials` — spike S1.
- Change (Tam): add a **widget**. macOS WidgetKit widget (small/medium/large, interactive switch buttons); Windows 11 Widgets board in Phase 5.
- Decision: sandboxed widget ↔ non-sandboxed app via App Group container (snapshot file + switch-request file + Darwin notification). Widget holds no secrets and never touches Claude data. Spike S7 added.
- Gap found (Tam asked about active sessions): an open Claude Code session may write its refreshed token back over the newly switched login. Added S8, pre-switch warning and post-switch watchdog; fallback is blocking switches while sessions run.
- Change (Tam): **claude.ai removed from scope** (S5/S6 web spikes, Phase 3 web windows, web usage source dropped). The app now opens no windows at all; widget phase renumbered to Phase 3.
- Change (Tam): **Settings › On switch** — *Restart sessions automatically* or *New sessions only* (default). Added `SessionManager`, spike S9 (restart CLI sessions in place with `claude --resume`), and S5 now checks whether Desktop tokens can read usage. VS Code extension sessions can only be prompted to reload.
- Tam asked about Orca conflicts. Orca now has its own Claude/Codex account switcher and usage tracking. Added S10, a rule never to restart Orca-owned sessions, and single-owner-per-account for saved tokens.
- Change (Tam): **Orca first, native fallback** for Claude Code. Orca's public docs show an account switcher + usage tracking but no documented CLI command for Claude accounts (CLI docs cover worktrees, snapshot, click, fill; a community plugin adds Claude account commands). So the integration point is unknown → S10 rewritten to discover it and run first; design uses capability levels L0–L3 with automatic downgrade and single-owner-per-account.
- Change (Tam): **sync when Orca changes** — one-way live mirror (accounts, active, usage, login status) via `OrcaSync`; change signal chosen by S10e (events → FSEvents file watch → 30 s polling).
- Studied Orca's source (stablyai/orca @ 2979237b) — notes in `data/orca-learnings.md`. Major redesign:
  - Claude Code switching moves from swapping the default Keychain login to **profile routing** (own `CLAUDE_CONFIG_DIR` per account + pointer file + `claude` shell function), as Orca does. Removes token write-back risk, backups for Code, and spikes S2/S8-old.
  - Never refresh tokens (Orca doesn't either).
  - Usage: statusLine `rate_limits` feed first (Orca saw 429s from polling), endpoint polling as fallback; exact headers/fields/timestamp parsing taken from Orca.
  - On switch gains **Ask each time** (Orca's ask/restart/keep); sessions tracked via Claude Code hooks; restarts only between turns.
  - Orca integration is concrete: documented `orca account list --json` / `select`; RPC `accounts.subscribe` for sync. Orca-owned accounts share Orca's profile home, so terminals and Orca agents use one config dir.
- Change (Tam): **Sessions dashboard** — popover tab that pops out into a floating panel; lists running sessions (account, project, title, state incl. "needs you", where, model/context/cost) with Focus, Move to account (per-session resume), Stop, bulk move; menu bar badge for sessions needing input. Assumption: pop-out panel keeps the menu-bar-only rule (no Dock icon). Spike S11 added.
- Design canvas made (5 screens, native macOS look). Design spec `results/DESIGN.md`: Light, Dark, Liquid Glass per Apple HIG (macOS 26), Clear/Tinted, Reduce Transparency, Increase Contrast, Reduce Motion, widget rendering modes; macOS 14–15 fallback. Glass limited to the bulk-action bar and "needs you" chip.

## 2026-11-29 (Claude Code)
- Pack imported into the repo (`CLAUDE.md`, `docs/`). sdlc set up: full mode, solo checks, design mode builtin (`docs/DESIGN.md` is the system), PRD = `docs/SPEC.md`, deploy none, review rounds 2, Definition of Done = plan ticked + log updated + contract first.
- Skeleton: `mac/project.yml` (app, `SwitchboardShared`, tests), `mac/Makefile` as the project's commands. Xcode is used through `DEVELOPER_DIR` because `xcode-select` points at the Command Line Tools; `xcodegen` and `swiftlint` installed with Homebrew. Widget target waits for Phase 3.
- Decision (Tam): the unattended run does read-only Phase 0 observations and all of Phase 1 on fakes; every real-machine gate and every secret-reading spike is held. The Phase 0 review gate is relaxed for fake-only code. Plan: `docs/04-implementation-plan.md`.
- Decision: non-UI logic lives in `SwitchboardShared` so tests run unhosted and never launch the app. Revisit at Phase 3 (sandboxed widget).
- Decision: finished features collect on `integration/phase-1`; merging into `main` stays with Tam.
- F0 merged into `integration/phase-1` (`23afbb4`): `contract/orca.md` and redacted fixtures from Orca 1.4.281, read-only. Findings: no `needsSignIn` or label field in `orca account list --json` (the only sign-in signal is `usageMetadata.failureKind: "stale-token"`, treated as usage unknown); `activeAccountId: null` means System default; profile home is `accounts[].home`; usage is only in the unfiltered list (`--agent claude` drops `rateLimits`); errors are `{ok:false,error:{code,message}}` with exit 1. Not observed (permission-denied in the worker session): transport endpoint values in `orca-runtime.json`, `oauthAccount` keys. SPEC §4d's "Login needs sign-in" row needs Tam's review against this.
- Decision (Tam): reviews have no round cap in this run: fix until every review passes, never waive. `review_rounds` raised to 5 (the plugin's maximum) and the coordinator answers each cap stop with one more round.
