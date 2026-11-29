---
type: gotcha
title: Shell script traps in the integrations
description: fish string output and /bin/sh with closed stdin behave in ways that break the hook scripts.
tags: [shell, fish, hooks]
updated: 2026-11-29
---

# Shell script traps in the integrations

- **fish:** `string` output gains a trailing newline, and `string match -r` prints the whole match before the groups. Take the group you need by index and trim.
- **/bin/sh with stdin closed** hangs on `$(cat)`. Guard with `[ -e /dev/fd/0 ]` before reading stdin.

Found in F5 (`docs/sdlc/changes/2026-11-29-l-integrations.md`).
