---
type: decision
title: Redaction never parses secret values
description: Log and storage redaction cuts from the first secret key to end of line instead of finding where a value ends.
tags: [security, logging]
updated: 2026-11-29
---

# Redaction never parses secret values

**Context.** F1's first redaction tried to find the end of each secret value with regexes. Five security review
rounds each found a new quoting or encoding form (escaped quotes, percent-encoding, shell and YAML quotes,
truncated JSON, secrets in JSON keys) that leaked a value's tail or made a regex backtrack exponentially.

**Decision.** From the first secret key word on a line, everything to the end of that line is redacted. Bare
tokens with no key (`eyJ…`, `sk-ant-…`) are caught by one linear pass. There is no JSON exception. A payload stored
in a JSON column that no longer parses after redaction is replaced by `{"redacted":true}`. Redaction is idempotent.

**Alternatives.** Value-parsing regexes (leaked repeatedly); a JSON-aware path (leaked secrets in keys, broke
idempotence).

**Consequences.** A log line with a secret key loses its trailing fields. Usage payloads have no secret keys and
stay readable. Never add a value-parsing rule; add a key word or a token prefix instead. Record: `docs/sdlc/changes/2026-11-29-l-core-foundation.md`.
