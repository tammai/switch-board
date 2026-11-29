---
type: gotcha
title: resolvingSymlinksInPath is not realpath
description: Foundation's symlink resolution strips /private, so paths under /var and /tmp don't match realpath(3).
tags: [swift, paths, tests]
updated: 2026-11-29
---

# resolvingSymlinksInPath is not realpath

**Symptom.** Two spellings of one folder compare unequal, or a Keychain alias hash differs, for paths under
`/var`, `/tmp` or `/etc` (every temp directory in tests).

**Cause.** `URL.resolvingSymlinksInPath()` removes the `/private` prefix; `realpath(3)` keeps it.

**Fix.** Compare and hash config dirs through `realpath(3)`. **Detect.** A test that passes a `/var/...` temp path
and its `/private/var/...` form. Found in F2 (`docs/sdlc/changes/2026-11-29-m-profiles.md`).
