# 2026-11-29-l-core-foundation
Status: done
Process: 3
Change: docs/sdlc/changes/2026-11-29-l-core-foundation.md   (this feature's record for people)
Track: L   (sized up because: several distinct parts: Vault, SafeFS, Pointer, redaction, side-effect protocols; footprint: 30 files)
Risk: high   (secrets (Keychain read, redaction), first schema migration)
Top model: opus   (fable only if the user chose it)
Commands: test: (none recorded)
Started: 2026-11-29
Base: 14f11c5
Owner: 
Tool: claude-code
Verified: 14f11c5 tree 007c7e5519456617126600c9451288acb05d58ca
Current: Stage 4 – Ship

## Stages
- [x] 1 Define   — the change file, the plan sections below
- [x] 2 Build
- [x] 3 Review   — the change file's ## Review
- [ ] 4 Ship     — PR: (Learn: knowledge, recurring-defects.md)

## How the build runs
inline, one part: the parts share one module and one test target

## Handoff
- Tests are unhosted against the SwitchboardShared framework; tests must not import GRDB (static GRDB is linked into the framework only), so they inspect the DB with SQLite3 (mac/SwitchboardTests/Support/SQLiteTestDB.swift)
- Vault migration v1 DDL must match contract/schema.sql statement for statement (whitespace and case normalised) — VaultSchemaTests compares sqlite_master
- Package.resolved lives in the git-ignored generated xcodeproj; mac/Package.resolved is the committed copy

## Tasks
1. **Contract: schema.sql and provider-behaviour.md** — AC-001 AC-002
   - Files: `contract/schema.sql`, `contract/provider-behaviour.md`
2. **GRDB in project.yml, pinned** — AC-001
   - Files: `mac/project.yml`, `mac/Package.resolved`
3. **Side-effect protocols and system adapters** — AC-013 AC-014
   - Files: `mac/SwitchboardShared/Core/FileSystemRoot.swift`, `mac/SwitchboardShared/Core/Keychain.swift`, `mac/SwitchboardShared/Core/ProcessRunner.swift`, `mac/SwitchboardShared/Core/HTTPClient.swift`, `mac/SwitchboardShared/Core/WallClock.swift`
4. **Redaction and logging** — AC-006
   - Files: `mac/SwitchboardShared/Core/Redaction.swift`
5. **Vault, records, secret guard** — AC-001 AC-002 AC-003 AC-004 AC-005
   - Files: `mac/SwitchboardShared/Core/Vault.swift`, `mac/SwitchboardShared/Core/VaultRecords.swift`, `mac/SwitchboardShared/Core/AppSettings.swift`
6. **SafeFS: atomic write, blocks, owned JSON keys, backups** — AC-007 AC-008 AC-009 AC-010 AC-011
   - Files: `mac/SwitchboardShared/Core/SafeFS.swift`, `mac/SwitchboardShared/Core/SafeFSBackups.swift`, `mac/SwitchboardShared/Core/JSONValue.swift`
7. **Pointer** — AC-012
   - Files: `mac/SwitchboardShared/Core/Pointer.swift`
8. **Test support: TempHome, fakes, SQLite helper, acceptance tests** — AC-001 AC-002 AC-003 AC-004 AC-005 AC-006 AC-007 AC-008 AC-009 AC-010 AC-011 AC-012 AC-013 AC-014
   - Files: `mac/SwitchboardTests/Support/TempHome.swift`, `mac/SwitchboardTests/Support/Fakes.swift`, `mac/SwitchboardTests/Support/SQLiteTestDB.swift`, `mac/SwitchboardTests/Core/VaultTests.swift`, `mac/SwitchboardTests/Core/VaultSecretTests.swift`, `mac/SwitchboardTests/Core/RedactionTests.swift`, `mac/SwitchboardTests/Core/SafeFSAtomicTests.swift`, `mac/SwitchboardTests/Core/SafeFSBlockTests.swift`, `mac/SwitchboardTests/Core/SafeFSJSONTests.swift`, `mac/SwitchboardTests/Core/SafeFSBackupTests.swift`, `mac/SwitchboardTests/Core/PointerTests.swift`, `mac/SwitchboardTests/Core/KeychainTests.swift`, `mac/SwitchboardTests/Core/SideEffectTests.swift`

## Public Surface
- export `Vault` — AC-003
- export `SafeFS` — AC-007
- export `Pointer` — AC-012
- export `KeychainClient` — AC-013
- export `ProcessRunner` — AC-014
- export `HTTPClient` — AC-014
- export `WallClock` — AC-014
- export `FileSystemRoot` — AC-014
- export `AppLog` — AC-006
- dependency `GRDB.swift 7.12.0` — AC-001

## Test lock
- `mac/SwitchboardTests/Core/KeychainTests.swift` sha256:50e5f072d3cdcdf412d4b5f4900a01fae9023ffc6e041c80cf07ac8c69ed1238
- `mac/SwitchboardTests/Core/PointerTests.swift` sha256:a33b51864e77c6f827459c782fba9ae2648c9c5f5675d054f3b60f2f43639d5c
- `mac/SwitchboardTests/Core/RedactionTests.swift` sha256:00b42d22b379ebd370bea83373307b4c597d62ff4b2b282468864f9ff0aafffa
- `mac/SwitchboardTests/Core/SafeFSAtomicTests.swift` sha256:a8af5ccd79d4bb746c7b257fbb64f0c4c8ae9d2408517940eb3206693edb36d8
- `mac/SwitchboardTests/Core/SafeFSBackupTests.swift` sha256:a0d0cd951e1576568020d422db506615612a78baf0db39ad19155368772adfba
- `mac/SwitchboardTests/Core/SafeFSBlockTests.swift` sha256:67bec8916336c457bab2d2bddaecf7b2a59517673984694e677bb9cd4aa435bb
- `mac/SwitchboardTests/Core/SafeFSJSONTests.swift` sha256:2dfc1f1cf88333fbece0385d5f9e401a7381bd14a7940262d957f16a4449ec24
- `mac/SwitchboardTests/Core/SideEffectTests.swift` sha256:730d3de8b8cf2eab78621228629a1ca4f1c0c47317bbed3a126f90e32ec9b69b
- `mac/SwitchboardTests/Core/VaultSecretTests.swift` sha256:b668979ca56a2ef767ed8a7bdbb5940b2e42ad6ed3dff9625e9dcf38c1a10bf6
- `mac/SwitchboardTests/Core/VaultTests.swift` sha256:f54eaf4a42d6ec96b33ca49ec5b1a761bf1140828e1df58b96de1e1db0ccc6cf

## Gate log
- 2026-11-29 Stage 1: pass — plan self-approved (L): every F1 note item maps to an AC; no open questions; decisions settled by the plan, SPEC, schema.md and constitution; no unrequested proposal; v1 schema is the first migration, commissioned by the plan (no data to migrate, rollback = delete the empty DB)
- 2026-11-29 Stage 2: pass
- 2026-11-29 review: ran code + security (Code: L, risk high, public surface; Security: risk high, areas.sensitive Keychain/Vault, areas.migrations schema.sql), self-chosen: L
- 2026-11-29 Stage 2: pass
- 2026-11-29 Review cap (round 2: code PASS, security FAIL SEC-001R): answer A, one more fix round for SEC-001R N1 N2 then security round 3; given by the Orca coordinator (msg_86d19afe6dbc) under Tam's instruction to run unattended, not by Tam directly. If round 3 fails on a high: stop, report blocked.
- 2026-11-29 Review cap lifted by Tam on 2026-11-29 ('keep going, nocap, fix until pass', relayed by the Orca coordinator msg_e894ebb91edc): fix rounds continue, test-first with re-review, until every review passes; no waivers.
- 2026-11-29 Stage 2: pass
- 2026-11-29 Review cap (round 3: security FAIL SEC-013 SEC-001R2): one more fix round, answered by the Orca coordinator msg_cb7f3178d246 under Tam's cap lift; required: linear-time single pass, fail closed to end of line, table-driven form x shape test with no 8+ char secret piece surviving, 100 KB adversarial timing test.
- 2026-11-29 Stage 2: pass
- 2026-11-29 Review cap (round 4: security FAIL SEC-017 SEC-001R3 SEC-018): one more fix round, Orca coordinator msg_a9cfae38eeed under Tam's cap lift; required: hand-written scanner, redact from the first secret key to end of line (strict JSON lines excepted, replaced in the parsed tree), linear bare-token pass, value regexes deleted, every round's reviewer inputs as table rows, SEC-016R test.
- 2026-11-29 Stage 2: pass
- 2026-11-29 Review cap (round 5: security FAIL SEC-021 SEC-022, both in the JSON exception): one more fix round, Orca coordinator msg_2a817362a624 under Tam's cap lift: drop the JSON exception, idempotence property over the whole table, JSON columns store a redacted placeholder object when redaction breaks the payload.
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 2: pass
- 2026-11-29 Stage 3: pass

## Deviations
- 2026-11-29 test-change mac/SwitchboardTests/Core/*.swift What: renamed short identifiers (fs, rc, t0, ok, db), wrapped lines over 120 chars, String(bytes:encoding:) instead of String(decoding:), and followed the record renames below (status .ok → .ready/.fresh, result .ok → .succeeded, SwitchEvent at → occurredAt). Why: swiftlint --strict (identifier_name, line_length, optional_data_string_conversion) fails on them; no assertion changed. Effect: same behaviours tested; red re-run at Base.
- 2026-11-29 mac/SwitchboardShared/Core/VaultRecords.swift What: Swift case names ProfileStatus.ready, DesktopLoginStatus.ready, UsageStatus.fresh, SwitchResult.succeeded (raw value "ok") and SwitchEvent.occurredAt (column "at"). Why: swiftlint identifier_name forbids 2-letter names and mac/.swiftlint.yml is not F1's to edit. Effect: stored values and contract/schema.sql unchanged.
- 2026-11-29 mac/SwitchboardShared/Core/WallClock.swift What: the plan's Clock protocol is named WallClock. Why: Swift's standard library already defines Clock. Effect: other features inject WallClock.
- 2026-11-29 conventions What: .claude/rules/ios-* conventions not rendered. Why: macOS app, and the file is outside F1's owned paths (Worker rule 4). Effect: none; CLAUDE.md carries the macOS conventions.
- 2026-11-29 mac/Package.resolved What: new file outside the Owns column, a copy of the resolved GRDB pin. Why: the real Package.resolved sits in the git-ignored generated xcodeproj; constitution asks for a committed Package.resolved. Effect: record only; the Makefile (not F1's) could copy it into place later.
- 2026-11-29 test-change mac/SwitchboardTests/Core/KeychainTests.swift What: lint-only edits (identifier names, line wraps, String(bytes:encoding:), renamed record cases/fields). Why: swiftlint --strict; no assertion weakened. Effect: same behaviour tested.
- 2026-11-29 test-change mac/SwitchboardTests/Core/PointerTests.swift What: lint-only edits (identifier names, line wraps, String(bytes:encoding:), renamed record cases/fields). Why: swiftlint --strict; no assertion weakened. Effect: same behaviour tested.
- 2026-11-29 test-change mac/SwitchboardTests/Core/RedactionTests.swift What: lint-only edits (identifier names, line wraps, String(bytes:encoding:), renamed record cases/fields). Why: swiftlint --strict; no assertion weakened. Effect: same behaviour tested.
- 2026-11-29 test-change mac/SwitchboardTests/Core/SafeFSBackupTests.swift What: lint-only edits (identifier names, line wraps, String(bytes:encoding:), renamed record cases/fields). Why: swiftlint --strict; no assertion weakened. Effect: same behaviour tested.
- 2026-11-29 test-change mac/SwitchboardTests/Core/SafeFSBlockTests.swift What: lint-only edits (identifier names, line wraps, String(bytes:encoding:), renamed record cases/fields). Why: swiftlint --strict; no assertion weakened. Effect: same behaviour tested.
- 2026-11-29 test-change mac/SwitchboardTests/Core/SafeFSJSONTests.swift What: lint-only edits (identifier names, line wraps, String(bytes:encoding:), renamed record cases/fields). Why: swiftlint --strict; no assertion weakened. Effect: same behaviour tested.
- 2026-11-29 test-change mac/SwitchboardTests/Core/SideEffectTests.swift What: lint-only edits (identifier names, line wraps, String(bytes:encoding:), renamed record cases/fields). Why: swiftlint --strict; no assertion weakened. Effect: same behaviour tested.
- 2026-11-29 test-change mac/SwitchboardTests/Core/VaultSecretTests.swift What: lint-only edits (identifier names, line wraps, String(bytes:encoding:), renamed record cases/fields). Why: swiftlint --strict; no assertion weakened. Effect: same behaviour tested.
- 2026-11-29 test-change mac/SwitchboardTests/Core/VaultTests.swift What: lint-only edits (identifier names, line wraps, String(bytes:encoding:), renamed record cases/fields). Why: swiftlint --strict; no assertion weakened. Effect: same behaviour tested.
- 2026-11-29 mac/SwitchboardTests/Core/RedactionKeyTests.swift What: new test file for review round 1 findings. Why: each review fix starts from a failing test. Effect: more coverage; no AC change.
- 2026-11-29 mac/SwitchboardTests/Core/VaultFreeTextTests.swift What: new test file for review round 1 findings. Why: each review fix starts from a failing test. Effect: more coverage; no AC change.
- 2026-11-29 mac/SwitchboardTests/Core/PointerEdgeTests.swift What: new test file for review round 1 findings. Why: each review fix starts from a failing test. Effect: more coverage; no AC change.
- 2026-11-29 mac/SwitchboardTests/Core/SafeFSRecoveryTests.swift What: new test file for review round 1 findings. Why: each review fix starts from a failing test. Effect: more coverage; no AC change.
- 2026-11-29 test-change mac/SwitchboardTests/Core/VaultSecretTests.swift What: the usage-raw and switch-error token cases now put the token in an identity field (accountId, fromAccountId); test renamed everyEntityRefusesATokenInAnIdentityOrPathField. Why: Review (code M6) decided free-text fields are stored redacted, not refused (## Decisions, contract C1.2); VaultFreeTextTests proves the redaction. Effect: AC-005 reworded to identity/path fields.
- 2026-11-29 test-change mac/SwitchboardTests/Core/KeychainTests.swift What: the no-write scan also looks for SecKeychainItemSetAccess and the security CLI's add-/delete-generic/internet-password. Why: security SEC-007 / code L7. Effect: stricter AC-013.
- 2026-11-29 docs/sdlc/changes/2026-11-29-l-core-foundation.md What: ## Decisions gained four review decisions and AC-005 was reworded. Why: review round 1 findings whose fix is a design choice are recorded in ## Decisions (flow, Review step 3). Effect: the record matches the code.
- 2026-11-29 mac/SwitchboardTests/Core/RedactionMatrixTests.swift What: new table-driven test, every quote/encoding form x value shape, no 8+ char secret piece survives, plus 100 KB adversarial timing cases. Why: review round 3 (SEC-013, SEC-001R2) and the coordinator's instruction. Effect: a new form is one row.

## Open questions
-
