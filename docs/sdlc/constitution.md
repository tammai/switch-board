<!-- Sync report: version none → 1.0.0 (initial). Principles I–VI added, drawn from CLAUDE.md's hard rules, docs/SPEC.md §8 and docs/03-playbook.md. VII. Release dropped (no deploy target). Follow-ups: none; CLAUDE.md agrees with every principle. -->
# Switchboard Constitution

## Core Principles

### I. Profile routing only
Switching Claude Code MUST be (Orca select when Orca owns the account) plus an atomic pointer write. Code MUST NOT write, copy, refresh or delete Claude Code tokens, Claude's Keychain items or `~/.claude` credentials, and MUST NOT call Claude's logout. A managed profile MUST NOT fall back to the default Keychain item.
Why: no token write-back race, nothing to back up for Code switches, and no login can be revoked by the app.

### II. No secrets at rest or in output
Tokens and token-like strings MUST NOT appear in logs, SQLite, snapshots, fixtures, the widget snapshot or test output. Log redaction and the "no secrets" property MUST each have a test.
Why: the app reads other apps' credentials; a leak defeats its purpose.

### III. Test-first, never against the real machine
Every behaviour change MUST start from a failing test. Tests MUST run on a temp `HOME`, a fake Keychain and a fake `orca` CLI, and MUST NOT touch the real home folder, Keychain, Orca or Claude data.
Why: the code under test edits user config and reads credentials; a test bug must not reach either.

### IV. Contract first
A behaviour change MUST land in `contract/` (behaviour spec, `schema.sql`, fixtures, `orca.md`) before or with the code that implements it. Undocumented Claude or Orca formats MUST sit behind a provider module and MUST fail safe: an unknown shape yields "unknown" or a refusal to write, never a guessed value.
Why: two native codebases share only the contract, and the formats can change without notice.

### V. Simplicity
Changes MUST be the smallest that meet the acceptance criteria. New abstractions, options, configuration, public exports and dependencies MUST be justified by a current requirement, not a possible future one; an abstraction with a single implementation needs a written reason. Comments MUST explain *why*, never restate the code or its change history; doc comments are for exported API and are one line unless the contract needs more.

### VI. Reversible, opt-in edits to anything the user owns
Edits to user config (shell rc, Claude settings, VS Code settings) MUST be opt-in, in a marked block or an owned key, backed up first, chained with what was there, and exactly reversible. Claude Desktop writes MUST go through `SafeFS` (capture, backup, write, verify, auto-restore). Session restarts MUST happen only between turns, MUST NOT use SIGKILL, and MUST NOT touch Orca, Agent Teams or remote sessions. Orca's data MUST NOT be written except through `orca account select`.
Why: the app runs beside the user's working tools; every action must be undoable.

## Technology constraints
- macOS: Swift 6 with strict concurrency, SwiftUI, `@Observable`, actors and async/await. Dependencies are Apple frameworks, GRDB.swift and KeyboardShortcuts only; another dependency MUST be added with a stated reason and pinned (`Package.resolved`).
- `mac/project.yml` (XcodeGen) is the source of truth; the generated `.xcodeproj` MUST NOT be edited by hand or committed.
- No main window and no Dock icon: UI lives in the popover, the widget and the optional Sessions `NSPanel`.
- Network calls MUST be limited to the Anthropic usage endpoint and an optional update check.

## Workflow
- Work follows `docs/01-plan.md` phase by phase; a finished item is ticked there and decisions are logged in `docs/log.md`.
- The approval gates in `docs/01-plan.md` stop the work until Tam answers: first edit to real shell rc, Claude settings, VS Code settings or Claude Desktop data; deleting a profile, snapshot or backup; signing, notarization or publishing; any other network call.
- UI work follows `docs/DESIGN.md`.

## Governance
This constitution supersedes other guidance where they differ; `CLAUDE.md` carries the day-to-day rules. Every plan and review checks against it, and a MUST violation blocks the change. Amendments are made by Tam, versioned semantically, and recorded in the sync report above.

**Version**: 1.0.0 | **Ratified**: 2026-11-29 | **Last Amended**: 2026-11-29
