# Core foundation (F1)

## Why

**Request (verbatim):** Build feature F1 (Core foundation) of the Switchboard project, unattended, in this worktree (branch based on integration/phase-1). […] Deliverable: feature F1 exactly as its row and note describe, run as one sdlc change per Worker rule 1, ending in a commit on this worktree's branch with a clean working tree. You may edit only the paths in the F1 "Owns" column plus your own sdlc records (Worker rule 4). Other features build on your protocols and test helpers, so keep their public API small and documented in one-line doc comments, and list it in your report.

The spec is `docs/04-implementation-plan.md` §3 (F1 row and its Feature note) with `docs/SPEC.md` §4, §7, §8, `docs/schema.md`, `docs/03-playbook.md` and constitution I–VI. F1 is the layer every other Phase 1 feature (F2–F9) builds on: the SQLite store, the safe way to edit user files, the active-profile pointer, log redaction, and the side-effect protocols with fakes so no test touches the real machine.

**The user's words:** None asked (unattended run, Worker rule 2).

## Decisions

| Decision | Ruled out | Why |
|---|---|---|
| Vault exposes typed methods (`save`, `accounts()`, `append(_:)` …) and keeps GRDB internal to `SwitchboardShared` | Exposing `read { db in … }` / `write` closures with GRDB types | Callers and tests then never `import GRDB` (linking GRDB statically into both the framework and the test bundle would duplicate it), and every write passes one secret check. |
| Every Vault write runs `SecretGuard` over identity and path fields and throws `VaultError.secretRejected`; free-text fields (`switch_event.error`, `usage_snapshot.raw`, `usage_snapshot.extra_usage`) are redacted before the check instead (decided in Review, code M6) | Rejecting on any field; trusting callers to redact | Constitution II is enforced at the one door. A redacted id or path would point at the wrong thing, so those refuse; a diagnostic message stays useful redacted, and refusing it would lose the switch-log entry. |
| Redaction treats any key whose name *ends in* a secret word as secret (`ANTHROPIC_AUTH_TOKEN`, `x-api-key`, `oauthAccessToken`), takes the whole `Authorization` value whatever the scheme, and keeps redacting 40+ char letter-digit runs even when they are git SHAs or hashes (decided in Review, code H2, security SEC-001, code M6) | A fixed list of key names; exempting hex runs | The key set is open-ended, so the rule is structural; a hex secret (an Orca-style auth token) looks like a hash, so readability of hashes in logs gives way to secrecy. |
| Over-redaction rule: from the first secret key on a line, the rest of the line is redacted, JSON lines included (the JSON-tree exception was dropped in round 5 after SEC-021/SEC-022 found leaks and broken idempotence in it). Cost: a log line or stored payload loses everything after its first secret key; usage payloads carry no secret keys, so they stay readable, and a JSON column whose payload redaction breaks stores `{"redacted":true}` so it stays valid JSON. Bare tokens (`sk-ant-`, JWT, long opaque runs) are found by one linear hand-written pass; no regex tries to find where a value ends (decided in Review rounds 3–4 on the coordinator's instruction under Tam's cap lift; security SEC-001R…R3, SEC-013, SEC-017, SEC-018, SEC-019) | Regexes that parse each quoting and encoding form | Four review rounds each found a new quoting shape or backtracking path that leaked a value's tail or ran super-linearly; never parsing the value can't leak it and is linear. Losing the rest of a log line is accepted; a leak is not (constitution II, V). |
| Uninstall with a rotated-out install backup falls back to removing only the block or key and keeps the file; a backup that exists but is unreadable still refuses (decided in Review, code H1) | Keeping install backups out of rotation | Every edit makes a backup and only 20 are kept, so uninstall must not depend on the install backup still existing; refusing a damaged one keeps restore trustworthy. |
| Vault errors are mapped to `VaultError` (`invalidRecord`, `storageFailed`), Pointer write errors to `PointerError.ioFailure` (code M10) | Raw GRDB / Foundation errors | Callers never import GRDB, so they couldn't match GRDB errors. |
| SQLite columns are snake_case; datetimes are GRDB's UTC text `YYYY-MM-DD HH:MM:SS.SSS`; JSON columns are TEXT | camelCase columns, epoch numbers | Readable by the Windows app from `contract/schema.sql` alone; GRDB's default needs no custom coding. |
| Migration `v1` is Swift DDL; a test builds a database from `contract/schema.sql` and asserts the two schemas are identical | Bundling `schema.sql` as the migration | A shipped migration must never change, while `schema.sql` describes the current schema; the test keeps them from drifting. |
| `System default` (id `system`) is seeded by migration `v1`; a trigger refuses deleting it | Creating it in app code | Playbook: always present, never removable — enforced by the store itself. |
| Settings are key/value rows (JSON values) decoded over defaults; a missing or malformed key falls back to its default | One JSON blob row; one column per setting | Adding a setting needs no migration; a bad value can't break the others (fail safe). `shortcuts` stay with KeyboardShortcuts (UserDefaults). |
| `SafeFS.atomicWrite`: temp file in the same folder → write → `fsync` → `rename` → `fsync` folder; keeps the old file's permissions; writes through a symlink to its target; sweeps temp files a killed write left | `Data.write(options: .atomic)` | Recurring defect "no fsync before rename"; dotfile managers symlink rc files and a rename over the link would replace it. |
| Crash safety is tested through an internal step hook: at each step before the rename the target must still hold the old bytes, after it the new ones | Killing a real child process | The on-disk state at each step is exactly what a kill leaves; no helper executable needed, and every step is covered. |
| Marked block layout: if the file doesn't end in a newline, the block is preceded by one and the end marker gets none, so uninstall can tell which newline was ours | Always add `\n`, then guess | Uninstall restores the file byte for byte (playbook "restores the file exactly"). |
| "Hand-edited" = the block body (or owned JSON value) differs from the body the caller says it wrote last; then SafeFS refuses and returns found vs expected | Checksums in the marker line | Keeps the exact marker text from the plan; the caller (an integration) already records what it wrote. |
| Owned JSON keys: parse with `JSONSerialization`, write pretty with sorted keys; uninstall writes the original bytes back when nothing else changed since install, else removes only the key; unparseable JSON (incl. JSONC comments) → refuse, no write | An order-preserving JSON parser | Smallest code that keeps content and exact restore; JSONC support is F5's call if VS Code needs it. |
| Every SafeFS edit: capture → backup → write → read back and verify → restore on mismatch | Write only | The same pipeline Desktop writes need (constitution VI) at no extra API. |
| Backups: `…/Switchboard/backups/<yyyyMMdd-HHmmss-SSS>/` (0700) with `manifest.json`; the newest 20 are kept, older ones removed | Keeping all | The plan's F1 note and `docs/schema.md` specify "keep 20"; rotation is the designed behaviour, not an ad-hoc delete. |
| Pointer file holds the absolute path with no newline; empty or missing = System default; a non-absolute or multi-line content reads as `invalid` (fail safe); writing a path with a newline is refused | Trimming and guessing | Constitution IV: unknown content yields a refusal, never a guessed account. |
| The clock protocol is `WallClock`, not `Clock` | `Clock` | Swift's standard library already has `Clock`; shadowing it breaks `ContinuousClock` use across the module. |
| `FileSystemRoot` is a value (home URL + derived paths), not a protocol | A protocol with a fake | Injecting the home folder is all tests need; one real and one fake implementation of path arithmetic would be the same code. |
| Real adapters `SystemKeychainClient` and `URLSessionHTTPClient` have no unit test; `SystemProcessRunner` is tested with `/bin/sh` | Testing the Keychain or network adapters | Their only behaviour is the system call, which tests must not make (constitution III); a source scan proves no Keychain write call exists. |
| GRDB pinned with `exactVersion` in `project.yml`; `mac/Package.resolved` committed as the record of the resolved revision | Committing the generated `.xcodeproj`'s resolved file | The `.xcodeproj` is generated and git-ignored; GRDB has no dependencies, so the exact version fixes the whole graph. |

**Proposals not asked for:** None.

## Acceptance criteria

- **AC-001** `contract/schema.sql` §schema: Given a new Vault, when its migrations run, then its schema is identical to a database built from `contract/schema.sql`, and neither has a column for tokens or secrets.
- **AC-002** playbook "System default is always available and can't be removed": Given a new Vault, then the account `system` named "System default" with owner `system` exists, and deleting it fails.
- **AC-003** `docs/schema.md` entities: Given a Vault file, when an Account, CodeProfile, DesktopLogin, ActiveState, UsageSnapshot, SwitchEvent, Integration and Settings are saved and the file is reopened, then each reads back equal; a second account with the same account + organisation is refused.
- **AC-004** Settings: Given no saved settings, the defaults from `docs/schema.md` are returned; given one malformed stored value, only that setting falls back to its default.
- **AC-005** constitution II: Given any entity with a token-like string in an identity or path field, when it is saved, then the Vault refuses with `secretRejected` (free-text fields are stored redacted, contract C1.2), and after a run of saves the database files contain no token string.
- **AC-006** SPEC §8 log redaction: Given a log line with an `sk-ant-…` token, a `Bearer …` header, a JWT, a JSON `accessToken`/`refreshToken`/`authToken` value or a long opaque string, when it is logged, then the sink receives it redacted, while paths, UUIDs and emails stay readable; a `SecretValue` prints as `<redacted>`.
- **AC-007** SafeFS atomic write: Given a file with old content, when an atomic write is interrupted at any step before the rename, then the file holds exactly the old bytes; after the rename it holds the new bytes; temp files a killed write left are removed by the next write; the file's permissions and a symlink's target are kept.
- **AC-008** marked blocks: Given an rc file (with or without a trailing newline, empty or missing), when a block is installed, re-installed with a new body and uninstalled, then the block sits between `# >>> switchboard >>>` and `# <<< switchboard <<<` and uninstall restores the file byte for byte.
- **AC-009** playbook "if the user changed the block by hand → don't overwrite, show the diff": Given a block edited by hand, when install or uninstall runs, then it refuses with the found and expected bodies and the file is unchanged.
- **AC-010** owned JSON keys: Given a JSON settings file, when an owned key at a nested path is set, then other keys are kept; uninstall restores the original bytes when nothing else changed and otherwise removes only the key; a hand-edited value or an unparseable file is refused without writing.
- **AC-011** backups: Given an edit, then a 0700 timestamped backup folder holds the original (or records that the file was absent); restoring it puts back the exact bytes (or removes the created file); only the newest 20 backups are kept.
- **AC-012** pointer: Given a home folder, when a profile path is written, then `~/.switchboard/active-claude-config-dir` holds that path and reads back as that profile; empty or missing reads as System default; non-absolute or multi-line content reads as invalid; a path containing a newline is refused.
- **AC-013** constitution I: No source file under `mac/SwitchboardShared` calls `SecItemAdd`, `SecItemUpdate` or `SecItemDelete`; the fake Keychain returns a seeded secret only for its exact service and account.
- **AC-014** side effects: `SystemProcessRunner` returns the exit status, stdout and stderr of a process it runs; `TempHome` gives a fresh folder that is never the real home.

## Acceptance tests

| AC | Test | Run |
|---|---|---|
| AC-001 | mac/SwitchboardTests/Core/VaultTests.swift › VaultSchemaTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/VaultSchemaTests'` |
| AC-002 | mac/SwitchboardTests/Core/VaultTests.swift › VaultSchemaTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/VaultSchemaTests'` |
| AC-003 | mac/SwitchboardTests/Core/VaultTests.swift › VaultRecordTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/VaultRecordTests'` |
| AC-004 | mac/SwitchboardTests/Core/VaultTests.swift › VaultSettingsTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/VaultSettingsTests'` |
| AC-005 | mac/SwitchboardTests/Core/VaultSecretTests.swift › VaultSecretTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/VaultSecretTests'` |
| AC-006 | mac/SwitchboardTests/Core/RedactionTests.swift › RedactionTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/RedactionTests'` |
| AC-007 | mac/SwitchboardTests/Core/SafeFSAtomicTests.swift › SafeFSAtomicTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SafeFSAtomicTests'` |
| AC-008 | mac/SwitchboardTests/Core/SafeFSBlockTests.swift › SafeFSBlockTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SafeFSBlockTests'` |
| AC-009 | mac/SwitchboardTests/Core/SafeFSBlockTests.swift › SafeFSHandEditTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SafeFSHandEditTests'` |
| AC-010 | mac/SwitchboardTests/Core/SafeFSJSONTests.swift › SafeFSJSONTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SafeFSJSONTests'` |
| AC-011 | mac/SwitchboardTests/Core/SafeFSBackupTests.swift › SafeFSBackupTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SafeFSBackupTests'` |
| AC-012 | mac/SwitchboardTests/Core/PointerTests.swift › PointerTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/PointerTests'` |
| AC-013 | mac/SwitchboardTests/Core/KeychainTests.swift › KeychainTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/KeychainTests'` |
| AC-014 | mac/SwitchboardTests/Core/SideEffectTests.swift › SideEffectTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/SideEffectTests'` |

## Definition of Done

- [x] Finished items are ticked in docs/01-plan.md — n/a: the coordinator records it at merge (Worker rule 4)
- [x] Decisions are logged in docs/log.md — n/a: the coordinator records it at merge (Worker rule 4); every decision is in ## Decisions above
- [x] Behaviour changes land in contract/ first — contract/schema.sql and contract/provider-behaviour.md (C1–C5) written with the code and updated with every review fix

## Must never break

- No test reads or writes the real home, Keychain, Orca or Claude data: every path comes from an injected `FileSystemRoot`.
- A killed process never leaves a user file half-written or missing.
- SafeFS never overwrites a block or owned key the user changed by hand.
- No token or token-like string is stored in SQLite or reaches a log sink unredacted.
- No code path writes, updates or deletes a Keychain item.

## Failure modes

- Crash between temp write and rename → AC-007.
- Leftover temp files after a crash → AC-007.
- rc file is a symlink (dotfile manager) → AC-007.
- File without trailing newline, empty or missing file → AC-008.
- User edited the block or owned key by hand → AC-009, AC-010.
- JSON with comments or invalid syntax → AC-010 (refuse, no write).
- Corrupt or foreign pointer content → AC-012 (invalid, never a guessed account).
- Malformed stored setting → AC-004.
- Duplicate account + organisation → AC-003.
- Concurrent use: Vault is an actor over one `DatabaseQueue`; one process owns the DB (the menu bar app). Nothing else assumes more.
- Persisted-data migration: this is the first schema (`v1`); no data exists yet, so there is no older version to migrate from or roll back to (rollback = delete the empty DB file).

## Out of scope

- Profiles, usage parsing, Orca, integrations, providers, sessions and UI (F2–F9).
- The fake `orca` CLI (F4).
- Claude Desktop snapshot swap (Phase 2); SafeFS only provides the capture → backup → write → verify → restore pipeline.
- JSONC (comments in VS Code settings): refused for now.
- A timeout on `ProcessRunner` and proxy support in `HTTPClient`: added by the features that need them (F4, F3).
- Rendering `.claude/rules/ios-*` conventions: this is a macOS app, and those files are outside F1's owned paths.

## Review

- **Recommended and chosen:** security and code, because Risk is high (secrets, first schema migration), the diff touches `areas.sensitive` (Keychain, Vault, SafeFS) and `areas.migrations` (`contract/schema.sql`), Public Surface is not none, and the track is L; chosen by the trigger table (L, self-chosen, unattended run).
- **Verdicts:**
  - code-reviewer → `.sdlc/.work/findings/2026-11-29-l-core-foundation/code-reviewer-r1.md` → FAIL — H1, H2, M1, M2, M3, M6; `code-reviewer-r2.md` → PASS (all six gone; medium bugs N1, N2, N3 then fixed test-first).
  - security → `security-r1.md` FAIL — SEC-001, SEC-002; `security-r2.md` FAIL — SEC-001R; `security-r3.md` FAIL — SEC-013, SEC-001R2; `security-r4.md` FAIL — SEC-017, SEC-001R3, SEC-018; `security-r5.md` FAIL — SEC-021, SEC-022; `security-r6.md` → PASS (its medium SEC-027 and two test gaps then fixed test-first).
  - Rounds past the configured cap of 2: round 3 granted by the Orca coordinator, then Tam lifted the cap on 2026-11-29 ("keep going, nocap, fix until pass"); each later round opened by the coordinator under that instruction (Gate log). No finding was waived.
- **Fixed (high and bug findings):**
  - H1 uninstall after the install backup rotated out → fallback to removing the block/key, corrupt manifest still refuses (`SafeFSRecoveryTests`).
  - H2 / SEC-001 family / M6 / SEC-013 / SEC-014 / SEC-017 / SEC-018 / SEC-019 / SEC-021 / SEC-022 / SEC-023 / SEC-027 redaction → rewritten as the over-redaction rule in `## Decisions`: first secret key to end of line, linear bare-token pass, free-text Vault fields redacted, JSON columns fall back to `{"redacted":true}` (`RedactionMatrixTests`: 20 forms × 11 shapes, every reviewer input, idempotence over the table, 100 KB and 50 000-start timing; `RedactionKeyTests`; `VaultFreeTextTests`).
  - SEC-002 / SEC-012 / SEC-016 / SEC-016R symlinks → backups record the resolved target and its mode, dangling links resolved hop by hop, loops refused, restore never removes a link (`SafeFSRecoveryTests`).
  - M1 failed rollback → `restoreFailed`; M3 verify/rollback seam tested; M2 unreadable pointer → invalid; M5, M7, M10/N3 (error mapping), L1 CRLF, L2 marker in body, L4/N2 exact integers and number equality, L5 F_FULLFSYNC, L6 manifest-less folders and mkdir-based folder names, L7/SEC-007 security-CLI scan, SEC-004 manifest validation (`SafeFSRecoveryTests`, `PointerEdgeTests`, `VaultFreeTextTests`, `KeychainTests`).
- **Tickets:** M4 temp-sweep race under concurrent writers (single writer assumed); M8 `SystemProcessRunner` cancellation/timeout and descendants holding pipes (for F4); M9 Vault methods are internal (decide before F6/F8); L3 block deleted by hand is reinstalled; L4 empty parent objects dropped on the fallback path; N4/N6–N9 (lone CR, clock set back, >Int64 integers, half-pruned folder); SEC-003 base64 with `/` and short hex; SEC-005 pointer content must be quoted by F5's shell; SEC-006 owned files followed through symlinks; SEC-008 child env inherited by default; SEC-009 backups keep user files' secrets 20 deep; SEC-011/SEC-020/SEC-025/SEC-026 key words and spellings not covered (`pwd`, `auth`, `client_key`, fullwidth separators, argv arrays, XML/plist values); SEC-024 a value on the line after its key.
- **Drift and manual checks:** every Deviations line in the state file — lint-only test edits re-proven red at Base; record case renames (`.ready`, `.fresh`, `.succeeded`, `occurredAt`); `WallClock` instead of `Clock`; ios conventions not rendered; `mac/Package.resolved` added outside Owns; AC-005 reworded and four Decisions rows added in round 1, the over-redaction row in rounds 4–5 (trust-anchor notices raised, unattended: for Tam to accept); new test files per round. No `manual` ACs.
- **Security:** no secrets in the diff (fake tokens are assembled at run time); GRDB pinned to exactly 7.12.0 (revision in `mac/Package.resolved`); no Swift dependency-audit tool exists in this repo, so none ran.
- **Lessons filed:** none in `knowledge/` (outside F1's owned paths). Proposed for the coordinator: a decision record "redaction never parses secret values: first secret key to end of line" for every feature that logs or stores text, and recurring-defect lines for "regex value-parsing redaction leaks a value's tail" and "a rollback that removes what a backup recorded as absent deletes the user's symlink".
