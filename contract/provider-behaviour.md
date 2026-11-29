# Provider behaviour (contract)

Numbered, testable rules both apps implement. Source: `docs/03-playbook.md`, `docs/SPEC.md`, `docs/schema.md`.
mac is the reference implementation. **[verify Sn]** marks behaviour a held Phase 0 spike must still confirm; code
behind such a rule fails safe (unknown shape → "unknown" or refusal, never a guess). Each rule names the test that
proves it once one exists (`mac/SwitchboardTests/<Folder>/<File>` › suite).

## C. Core (F1)

### C1 Store
- **C1.1** The SQLite schema is exactly `contract/schema.sql`. → `Core/VaultTests` › VaultSchemaTests
- **C1.2** No column stores a token, password or credential. A token-like string (C2.1) in an identity or path field (ids, labels, emails, paths, file lists, model names) is refused (`secretRejected`); the free-text fields `switch_event.error`, `usage_snapshot.raw` and `usage_snapshot.extra_usage` are stored redacted instead. The two JSON columns stay valid JSON: when redaction changes a payload so that it no longer parses, the column holds `{"redacted":true}`. → `Core/VaultSecretTests` › VaultSecretTests, `Core/VaultFreeTextTests`
- **C1.3** Account `system` ("System default", owner `system`) always exists and can't be deleted. → VaultSchemaTests
- **C1.4** At most one account per account UUID + organisation UUID (no organisation counts as one value). → `Core/VaultTests` › VaultRecordTests
- **C1.5** A missing or malformed settings value means that setting's default; defaults are those of `docs/schema.md`. → VaultSettingsTests
- **C1.6** A record breaking a store rule (CHECK, foreign key) is refused as `invalidRecord`; a store that can't be opened or written reports `storageFailed`. → VaultFreeTextTests

### C2 Log redaction
- **C2.1** Before any log line leaves the process (and before free text is stored, C1.2) it is redacted, line by line:
  - **Secret keys.** A secret key is a name *ending in* `token`, `secret`, `password`, `passwd`, `passphrase`, `api_key`/`api-key`/`apikey`, `access_key`, `secret_key`, `credential(s)`, `session_key`, `private_key`, `cookie` or `authorization` (any case, any prefix: `ANTHROPIC_AUTH_TOKEN`, `AWS_SECRET_ACCESS_KEY`, `x-api-key`, `oauthAccessToken`), optionally closed by a quote (`"`, `'` or `%22`, after any number of `\` or `%5C` escapes; or `&quot;` or `\u0022`), followed by `:`, `=`, `=>`, `%3A` or `%3D`; also a `--flag` ending in such a word followed by a space, and `Bearer ` followed by a space. A name merely containing a word (`max_tokens`) is not one.
  - **End-of-line rule (fails closed).** From the first secret key on a line, the rest of that line is replaced by `"<redacted>"`. This applies to JSON lines too: a JSON line loses everything after its first secret key. Switchboard never tries to find where a secret value ends; over-redacting the rest of the line is accepted, a leak is not.
  - **Bare tokens.** In one left-to-right pass over runs of `[A-Za-z0-9_+=.-]`: from an `sk-ant-` or a JWT start (`eyJ` with a `.` later in the run) to the end of the run, and any `.`-separated piece of 40+ characters mixing letters and digits, become `<redacted>`.
  - Redaction is idempotent and linear in the line's length (a 100 KB adversarial line, or 50 000 repeated token starts, takes well under a second). → `Core/RedactionMatrixTests` (every quote/encoding form × value shape and every reviewer input; no 8-character piece of a secret survives), `Core/RedactionTests` › RedactionTests, `Core/RedactionKeyTests`
- **C2.2** Ordinary paths, UUIDs and email addresses are not redacted; a 40+ character letter-and-digit run is redacted wherever it appears (a git SHA or a full sha256 in a path included), because a hex secret looks the same. → RedactionTests
- **C2.3** A secret read from the Keychain prints as `<redacted>` and is not encodable. → RedactionTests

### C3 Safe file writes (`SafeFS`)
- **C3.1** Atomic write: temp file in the same folder → write → fsync → rename → fsync folder. Until the rename the target holds its old bytes; after it, the new bytes. A kill at any moment leaves one of the two. → `Core/SafeFSAtomicTests` › SafeFSAtomicTests
- **C3.2** Temp files are named `.<name>.sbtmp-<random>`; the next write to the same target removes leftovers. → SafeFSAtomicTests
- **C3.3** A rewritten file keeps its permissions; a symlinked file (dangling links too) is written at its target and the link stays; a backup records the target's mode, not the link's. → SafeFSAtomicTests, `Core/SafeFSRecoveryTests`
- **C3.4** Every edit of a user file: capture → backup → write → read back and compare → restore the backup on mismatch (`verifyFailed`). If that restore fails too, the error is `restoreFailed` naming the kept backup. → SafeFSRecoveryTests
- **C3.5** Marked block: lines `# >>> switchboard >>>` and `# <<< switchboard <<<`, appended at the end of the file. If the file doesn't end in a newline (`\n`, CRLF counts), one newline is added before the block and the end marker has no newline after it; otherwise the end marker ends with a newline. Markers followed by CRLF are recognised. A body containing a marker line is refused. → `Core/SafeFSBlockTests` › SafeFSBlockTests, SafeFSRecoveryTests
- **C3.6** Uninstalling a block restores the file byte for byte (a file that didn't exist before the install is removed again). If the install backup has rotated out, uninstall still removes the block and keeps the file (it can't prove the file was absent); a backup that exists but can't be read refuses. → SafeFSBlockTests, SafeFSRecoveryTests
- **C3.7** If the block's body differs from the body Switchboard last wrote (edited by hand), install and uninstall refuse, report the found and expected bodies, and don't write. Two begin markers, or a begin without an end, also refuse. → SafeFSHandEditTests
- **C3.8** Owned JSON key: set at a key path inside a JSON object file, keeping every other key; the file is written pretty-printed with sorted keys. Uninstall writes the original bytes back when nothing else changed since the install, else (or when the install backup has rotated out) removes only the owned key. Whole numbers stay exact, and a whole number written as a decimal (`5.0`) equals the same integer (`5`) when checking for hand edits. A value that differs from what Switchboard wrote, or a file that isn't valid JSON (comments included), is refused without writing. → `Core/SafeFSJSONTests` › SafeFSJSONTests
- **C3.9** A backup of a symlink records the file it points at (absent for a dangling link); restore and uninstall act on that file and never remove the link. Backups live in `~/Library/Application Support/Switchboard/backups/<yyyyMMdd-HHmmss-SSS>/` (folder 0700) with `manifest.json` (`files[]`: `path`, `existed`, `stored`, `mode`). Restore puts back the exact bytes and mode, or removes a file that didn't exist. The newest 20 backups are kept. Backup folders are created with `mkdir` (a clash takes the next `-NNN` suffix); a folder without a manifest is not a backup. Restore refuses a manifest whose path isn't absolute or whose stored name isn't a plain file name, and never removes a folder. → `Core/SafeFSBackupTests` › SafeFSBackupTests, SafeFSRecoveryTests

### C4 Pointer
- **C4.1** `~/.switchboard/active-claude-config-dir` (0600, folder 0700) holds the active profile's absolute config-dir path, standardised (no trailing slash, no `.`/`..` segments), with no trailing newline; empty or missing = System default. Written with C3.1. → `Core/PointerTests` › PointerTests, `Core/PointerEdgeTests`
- **C4.2** Content that isn't one absolute path (relative, several lines, a CR anywhere) or a pointer that exists but can't be read reads as invalid; it never selects an account. Writing a path that contains a newline is refused. The path may hold any other character, so a shell reader must quote it (F5). → PointerTests, PointerEdgeTests
- **C4.3** A `CLAUDE_CONFIG_DIR` the user set in the shell wins over the pointer (implemented by the shell integration, F5).

### C5 Keychain
- **C5.1** Read-only: no code adds, updates or deletes a Keychain item, through the Security API or the `security` CLI. → `Core/KeychainTests` › KeychainTests
- **C5.2** A lookup returns a secret only for the exact service and account asked; a profile never falls back to the default item (naming and aliases: F2). → KeychainTests
