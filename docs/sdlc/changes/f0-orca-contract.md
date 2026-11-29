# F0 — Orca contract from read-only observation

## Why
F4 (`OrcaBackend`, `OrcaSync`, the Orca usage source) needs Orca's real CLI shapes, and the Phase 0 spike S10 is
held for its mutating half. This change records what read-only observation of Orca on Tam's machine shows, as
`contract/orca.md` plus redacted fixtures the fake `orca` CLI and parsers can be tested against.

Request (docs/04-implementation-plan.md §3, F0): "Orca contract from read-only observation — S10 (read-only half),
`contract/orca.md`. Deliver `contract/orca.md` (CLI shapes, account fields, how the profile home is found, the
runtime file's keys, the Orca version seen, what stays [verify]) and redacted fixtures (emails, ids, labels and
paths replaced by obviously fake values; no token-like strings)."

## Decisions
- Feature name `f0-orca-contract` (the branch the coordinator created), not the S-track `<date>-s-<slug>` form.
- Track S, risk high: docs and fixtures only, but they are drawn from a machine holding real logins, so the
  "no secrets, no identifiers" property is the main risk. Ruled out Trivial: the fixtures are test data other
  features consume, so their shape and cleanliness are checkable and checked.
- The acceptance tests are a shell script (`spikes/S10-orca/check-fixtures.sh`) over the fixtures and the
  contract, not Swift tests: F0 owns no Swift code, and F1 owns the test target.
- Fixtures come from a reproducible pipeline (`spikes/S10-orca/capture.sh` + `redact.jq`): raw captures stay in a
  scratch folder outside the repo; one value-to-fake mapping covers every capture so an id means the same account
  in every fixture. Ruled out hand-editing a capture (easy to miss one value).
- Non-Claude providers (`codex`, `opencode`, `devin`, `antigravity`, other `rateLimits.*`) are dropped from the
  fixtures: they carry other logins' identities and Switchboard never reads them. Parsers must ignore unknown keys.
- One synthetic fixture (`account-list.profile-active.synthetic.json`) shows a managed account selected. It is
  derived from the real capture by setting only `activeAccountId` / `activeAccountIdsByRuntime.host`, because
  observing it would need `orca account select` (held). Marked **[verify S10]**, and for selection fields only.
- Security review round 1 (S1–S3): redaction now works on atoms anywhere in strings and keys, case-folded, and
  `capture.sh` is fail-closed (stages, runs the secrets check with the raw identifiers as leak list, then copies;
  refuses a scratch folder inside the repo). The secrets check stays a targeted denylist plus name-key and
  secret-key checks, not a full allowlist of every string: Orca's free text (help, error messages, reset
  descriptions) would make an allowlist brittle, and the leak list catches exact real values on every capture.
- Kept real timestamps, percentages and the pid in fixtures (review S7, declined): they are not secrets, and the
  windows between them are what F3/F4 tests exercise.
- `orca.md` keeps the few filesystem and Keychain observations, marked *(one-off)*, rather than adding a runtime-file
  read to `capture.sh` (review S4): reading that file in a script would sit next to `authToken` on every run.

## Acceptance criteria
- AC-001: The fixtures in `contract/fixtures/orca/` are valid and carry the observed shapes: the full list
  (`result.claude` + `result.rateLimits`), the `--agent claude` list (flat claude section, no `rateLimits`), a
  synthetic profile-active list, the error envelope, the version and the `account list` / `account select` help.
- AC-002: No fixture and not `contract/orca.md` holds a real email, a non-fake UUID, a real user path, a
  token-like string or an `authToken` value.
- AC-003: `contract/orca.md` documents version, CLI, account list, profile home, runtime file, usage, errors and
  the open points, names the observed Orca version and marks what stays **[verify S10]**.
- AC-004: The fixtures keep the cross-references F4 relies on: `home` is `<userData>/claude-profiles/<id>/home`,
  `authProvenance` is `profile:<accountId>`, every account appears in `inactiveClaudeAccounts` while `system` is
  active, and both list fixtures name the same ids.
- AC-005 (from security review round 1, S1–S3): the secrets check rejects every leak class planted into a copy of
  the fixtures: an embedded or uppercase id or email, a user path anywhere in a string, short hex and opaque tokens,
  a value under a token-like key, a real name under a name-like key, a JSON key holding an identifier, a file in a
  subfolder, and an exact hit from the leak list.

## Acceptance tests
| AC | Test | Run |
|---|---|---|
| AC-001 | spikes/S10-orca/check-fixtures.sh › shape | `spikes/S10-orca/check-fixtures.sh shape` |
| AC-002 | spikes/S10-orca/check-fixtures.sh › secrets | `spikes/S10-orca/check-fixtures.sh secrets` |
| AC-003 | spikes/S10-orca/check-fixtures.sh › contract | `spikes/S10-orca/check-fixtures.sh contract` |
| AC-004 | spikes/S10-orca/check-fixtures.sh › relations | `spikes/S10-orca/check-fixtures.sh relations` |
| AC-005 | spikes/S10-orca/check-fixtures.sh › selftest | `spikes/S10-orca/check-fixtures.sh selftest` |

## Must never break
- No secret or real identifier enters the repo (constitution II).
- Nothing in this change writes Orca's data or runs `orca account select|add|rm` (constitution VI).

## Out of scope
- `orca account select` (incl. `system`), RPC `accounts.subscribe` / `accounts.selectClaude` message formats,
  behaviour with Orca quit, minimum supported version: held for Tam (S10 live half).
- Profile Keychain items (S1), any `security … -w`, Swift code, the fake `orca` executable (F4).

## Definition of Done
- [x] Behaviour changes land in contract/ first — `contract/orca.md` and `contract/fixtures/orca/` are this change; no code consumes them yet (F4 will).
- [x] Finished items are ticked in docs/01-plan.md — n/a: the coordinator records it at merge (worker rule 4).
- [x] Decisions are logged in docs/log.md — n/a: the coordinator records it at merge (worker rule 4); decisions are in `## Decisions` above.

## Review
- Fired: security review (Risk high). Code and UI reviews did not fire (no public surface, no UI paths).
- Round 1: FAIL on three medium bugs, no leak in the committed files: S1 redaction missed identifier classes
  (uppercase/embedded ids and emails, other name keys, mid-string user paths, object keys); S2 `capture.sh` wrote
  unredacted text and error output and never checked before writing, and accepted a scratch folder inside the repo;
  S3 the secrets check had holes (thresholds, key names, names, top-level only, SIGPIPE under pipefail).
  All fixed test first with AC-005 (`selftest` plants each class). Lows S4–S6 fixed; S7 declined (see Decisions).
- Round 2 (closing): PASS, no high. Its bugs fixed test first without another round: R2-1 name keys now any key
  ending in name/label in all three scripts; R2-2 emails replaced literally (plus-addresses); R2-3 an unreadable
  leak list fails. Also done: R2-4 wider secret-key and case-insensitive path checks, R2-5 `umask 077` and a fresh
  `mktemp` folder per capture, R2-6 names replaced only under name keys (two passes, so an org name holding an email
  still matches). The re-capture after these fixes passed the fail-closed check with the raw leak list.
- Lessons: none filed beyond the Decisions.
