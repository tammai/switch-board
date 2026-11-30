---
type: index
title: Knowledge map
description: Entry point. Read this, then open only the docs relevant to the task.
---

# Knowledge map

One line per doc: path — what it answers (≤12 words). Keep this file under ~80 lines.

## Conventions
-

## Decisions
- [decisions/scaling-roadmap.md](decisions/scaling-roadmap.md) — growth steps and their triggers; a met trigger sizes a change L
- [decisions/2026-11-redaction-no-value-parsing.md](decisions/2026-11-redaction-no-value-parsing.md) — redaction cuts to end of line, never parses values
- [../docs/orca-learnings.md](../docs/orca-learnings.md) — what Orca's source taught: profile routing, Keychain naming, usage, CLI
- [../docs/log.md](../docs/log.md) — dated product and design decisions

## Gotchas
- [gotchas/resolving-symlinks-is-not-realpath.md](gotchas/resolving-symlinks-is-not-realpath.md) — Foundation strips /private; compare paths with realpath(3)

- [gotchas/foundation-decomposes-non-ascii-paths.md](gotchas/foundation-decomposes-non-ascii-paths.md) — file URLs and Process env return NFD text
- [gotchas/shell-script-traps.md](gotchas/shell-script-traps.md) — fish string output and sh closed-stdin traps in hook scripts
- [gotchas/new-test-files-need-xcodegen.md](gotchas/new-test-files-need-xcodegen.md) — run xcodegen after adding files; filtered runs on missing suites pass
- [gotchas/swiftui-dialog-dismiss-runs-before-button-task.md](gotchas/swiftui-dialog-dismiss-runs-before-button-task.md) — dialog closes before its button task; pass the action

## Runbooks
- [../docs/02-runbook.md](../docs/02-runbook.md) — repo setup, spikes, build and test, backup and restore
- [../docs/03-playbook.md](../docs/03-playbook.md) — decision rules for switching, sessions, Orca, usage, config edits

## Features
-
