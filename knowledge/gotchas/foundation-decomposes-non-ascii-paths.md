---
type: gotcha
title: Foundation decomposes non-ASCII text in file URLs and Process environments
description: URL(fileURLWithPath:).path and Process environment values come out NFD, so byte comparisons with a shell's view fail.
tags: [swift, unicode, paths]
updated: 2026-11-29
---

# Foundation decomposes non-ASCII text in file URLs and Process environments

**Symptom.** A hash or byte comparison of a path with a non-ASCII character differs between Swift and a shell
script (the statusLine feed key did).

**Cause.** `URL(fileURLWithPath:).path` and `Process` environment values return decomposed (NFD) text.

**Fix.** Bytes compared with what a shell or another app saw must not pass through either. The feed reader looks up
the stored text and its NFC and NFD forms. A test that needs composed bytes in a child process builds them in `sh`.
Found in F10 (`docs/sdlc/changes/2026-11-29-l-wiring-hardening.md`).
