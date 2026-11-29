# Profiles (F2)

## Why

**Request (verbatim):** Build feature F2 (Profiles) of the Switchboard project, unattended, in this worktree (branch based on integration/phase-1). […] Deliverable: feature F2 exactly as its row and note describe, run as one sdlc change per Worker rule 1, ending in a commit on this worktree's branch with a clean working tree. (The coordinator corrected the brief, which said "F1" in its body because of a template error: the feature is F2.)

The spec is the F2 row and Feature note of `docs/04-implementation-plan.md` §3, with `docs/SPEC.md` §4, `docs/03-playbook.md` "Profiles", `docs/orca-learnings.md` §2 and constitution I–IV. F2 gives each managed Claude account its own `CLAUDE_CONFIG_DIR` (profile routing). It creates the folder and links the user's shared setup into it. It reads which account signed in there, and finds that account's Keychain item without ever touching the default login. F6 (Code provider) builds the switch and add-account flow on it.

**The user's words:** None asked (unattended run, Worker rule 2).

## Decisions

| Decision | Ruled out | Why |
|---|---|---|
| The rules go into a new `contract/profiles.md` (P1–P5) | Adding a section to `contract/provider-behaviour.md` | Constitution IV wants the contract first, but `provider-behaviour.md` is F1's file (Worker rule 4). A new file that is F2's in spirit is allowed with a recorded deviation. |
| The Profiles API is module-internal (`ProfileManager`, `ProfileSharing`, `ProfileIdentityReader`, `ClaudeKeychainNaming`, `ProfileCredentialLookup`) | `public` types | F6 and F8 view models live in `SwitchboardShared` too (plan §2), so internal is enough (constitution V). This matches F1's internal Vault methods. |
| Sharing takes an account id and links only inside `claude-profiles/<id>/home` | Taking any folder URL | Orca profile homes and `~/.claude` must never be written (constitution VI). An API that can't name them can't write them. |
| "Empty target" means a missing path or an empty folder, removed with `rmdir(2)` | Also replacing zero-byte files; checking emptiness and then removing | `rmdir` refuses a folder that is not empty, so the check and the removal are one step. A file is always the user's. |
| An unknown identity shape (unreadable file, wrong types) counts as `needs_sign_in` for status and refuses adoption | Guessing from partial fields; a fourth status | Constitution IV: an unknown shape never yields a guessed account. The schema's status enum has three values. |
| Status checks the Keychain only when an identity is signed in, and reports a Keychain error instead of downgrading it to `needs_sign_in` | Always reading the Keychain; treating an error as signed out | Fewer Keychain reads (and access prompts). A denied access is not a missing login (P4.4). |
| Adoption checks for a duplicate identity and a reused config dir before it writes anything; the Vault's own unique rules stay as the backstop | Writing and then cleaning up | The Vault has no delete or transaction API for an account plus its profile. Checking first means a refused adoption stores nothing. |
| `$HOME/…` and `~/…` aliases are literal strings | Expanding them | Claude hashes `CLAUDE_CONFIG_DIR` as it was given. The value can come unexpanded from a config file, such as VS Code's environment setting. |
| `realpath(3)` for the realpath alias | `URL.resolvingSymlinksInPath` | Foundation's call maps `/private/var` back to `/var`, so it doesn't return the real path. |
| A retried adoption takes over an account left without its CodeProfile (same id, owner `switchboard`), with the current label and login (decided in Review, code CR-1, R2-1) | A Vault transaction for both rows; deleting the orphan | The Vault is F1's file and has no transaction or delete API. A kill between the two writes then heals on the next attempt instead of blocking it with `accountExists`. |
| Every entry point (create, share, adopt) requires `claude-profiles`, `<id>` and `home` to be real folders, not symlinks (decided in Review, code CR-3/CR-5, security SEC-001) | fd-relative `*at` calls end to end | One shared check closes symlinked managed paths. A swap that races the check needs the user's own rights to plant, so it is a ticket. |
| Account ids compare without case, and the account folder's on-disk name must equal the id; config dirs compare by realpath, which gives the on-disk case (decided in Review, security SEC-003, code CR-10, R2-3, R3-5) | Lowercase-only ids | APFS ignores case by default. Generated UUID strings are upper case, so restricting ids to lower case would push the problem onto F6. |
| Sharing reports a per-name `failed` outcome instead of throwing partway (decided in Review, code CR-4) | Rolling back the links made in that call | The caller learns exactly what was linked. Rolling back would remove links, which share must never do. |
| Plan (`subscriptionType`) is not read here | Reading the credentials JSON in F2 | That needs the secret's content. Usage (F3) and the add-account flow (F6) own it. F2 only needs to know whether an item exists. |

**Proposals not asked for:** None.

## Acceptance criteria

- **AC-001** P1.1–P1.2: Given a temp home, when a managed profile is created for an account id, then `…/Switchboard/claude-profiles/<id>/home` exists with `<id>` and `home` at mode 0700, and creating it again keeps its contents. An empty id, `.`, `..`, an id with `/`, `system` or a 129-character id is refused, and nothing is created. An existing `home` that is a file or a symlink is refused.
- **AC-002** P2.1–P2.3 (playbook "share-links only into empty or missing targets"): Given `~/.claude` with some shared names, when a profile is shared, then a missing or empty-folder target becomes a symlink to `~/.claude/<name>`. A matching link reports `alreadyLinked`. A file, a folder that is not empty, a foreign link or a dangling link reports `userOwned` and stays byte for byte. A name absent from `~/.claude` reports `sourceMissing` and creates nothing. `projects` is shared only with share history on. `~/.claude` is identical before and after.
- **AC-003** P3.1–P3.2: Given a profile's `.claude.json`, when its identity is read, then `oauthAccount`'s `accountUuid`, `emailAddress`, `organizationUuid` and `organizationName` are returned. A missing file, or a missing or `null` `oauthAccount`, reads as not signed in. Invalid JSON, a non-object root, a missing or empty `accountUuid`, or a key of the wrong type reads as `unknown`.
- **AC-004** P4.1–P4.2: The service for a config dir is `Claude Code-credentials-` plus the first 8 hex characters of SHA-256 over the NFC path (a decomposed `é` gives the same service as a precomposed one). The Keychain account is `$USER` when it matches `^[a-zA-Z0-9._-]+$`, else `claude-code-user` (also when unset or empty).
- **AC-005** P4.3–P4.4: Given a profile reached through a symlink under the home, its aliases are the literal path, the realpath, `~/…` and `$HOME/…`, each with and without a trailing slash, with no duplicates. A credentials item stored under the service of any alias is found.
- **AC-006** P4.4, constitution I: Given a Keychain holding only the default `Claude Code-credentials` item, when a profile's credentials are looked up, then none is found and the default service is never queried. A Keychain error is reported, not turned into "none".
- **AC-007** P5.1–P5.2 (SPEC §4 "a duplicate of an existing account is refused"): Given a signed-in managed profile, when it is adopted, then the Account (owner `switchboard`, identity, label) and its CodeProfile (config dir, the linked shared names, share-history flag, status `ok`) are stored. Adopting a second profile with the same account UUID and organisation is refused as `duplicate`, naming the existing account, and stores nothing; the same account UUID in another organisation is accepted. Not signed in, an unknown identity, or a config dir another account already uses is refused, and stores nothing.
- **AC-008** P5.3 (playbook "Profile folder missing"): A profile whose folder is missing is `missing`. One without a signed-in identity, with an unknown identity, or without a credentials item is `needs_sign_in`. One with both is `ok`.
- **AC-009** P5.4, constitution II: A credentials item found by the lookup prints as `<redacted>`, and after adoption and a status check the Vault's database files contain no byte of the seeded secret.

## Acceptance tests

| AC | Test | Run |
|---|---|---|
| AC-001 | mac/SwitchboardTests/Profiles/ProfileHomeTests.swift › ProfileHomeTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/ProfileHomeTests'` |
| AC-002 | mac/SwitchboardTests/Profiles/ProfileSharingTests.swift › ProfileSharingTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/ProfileSharingTests'` |
| AC-003 | mac/SwitchboardTests/Profiles/ProfileIdentityTests.swift › ProfileIdentityTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/ProfileIdentityTests'` |
| AC-004 | mac/SwitchboardTests/Profiles/KeychainNamingTests.swift › KeychainNamingTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/KeychainNamingTests'` |
| AC-005 | mac/SwitchboardTests/Profiles/ProfileCredentialTests.swift › ProfileCredentialTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/ProfileCredentialTests'` |
| AC-006 | mac/SwitchboardTests/Profiles/ProfileCredentialTests.swift › ProfileCredentialTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/ProfileCredentialTests'` |
| AC-007 | mac/SwitchboardTests/Profiles/ProfileAdoptTests.swift › ProfileAdoptTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/ProfileAdoptTests'` |
| AC-008 | mac/SwitchboardTests/Profiles/ProfileStatusTests.swift › ProfileStatusTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/ProfileStatusTests'` |
| AC-009 | mac/SwitchboardTests/Profiles/ProfileAdoptTests.swift › ProfileSecretTests | `make -C mac test XCB_EXTRA='-only-testing:SwitchboardTests/ProfileSecretTests'` |

## Definition of Done

- [x] Finished items are ticked in docs/01-plan.md — n/a: the coordinator records it at merge (Worker rule 4)
- [x] Decisions are logged in docs/log.md — n/a: the coordinator records it at merge (Worker rule 4); every decision is in ## Decisions above
- [x] Behaviour changes land in contract/ first — contract/profiles.md (P1–P5) written before the code and amended with every review fix

## Must never break

- Nothing under `~/.claude` is created, changed or removed, and no Orca profile home is written.
- Anything already in a profile home (a file, a non-empty folder, a foreign or dangling link) is never replaced or removed.
- A managed profile never reads the default `Claude Code-credentials` item.
- No code path writes, updates or deletes a Keychain item, and no secret reaches the Vault, a log or a returned description.
- No test touches the real home or Keychain: every path comes from a `TempHome`, and every Keychain read from a fake.

## Failure modes

- Untrusted input reaching a file path: the account id → AC-001 (allowlist, refuses traversal).
- A race between the emptiness check and the replacement → `rmdir(2)` refuses a folder that filled up meanwhile → AC-002 (non-empty folder stays).
- A dangling or foreign symlink in the profile → AC-002 (`userOwned`).
- A `.claude.json` with an unknown or changed shape → AC-003, AC-008 (`unknown` → `needs_sign_in`, never a guessed account).
- The Keychain denies access or fails → AC-006 (the error is reported).
- Claude hashed a different spelling of the path → AC-005 (alias lookup).
- A duplicate account, or a config dir reused by a second account → AC-007 (refused before any write).
- Concurrent use: one process (the menu bar app) owns the Vault and one `ProfileManager` actor, which refuses a second adoption of an id already under way (`accountExists`; decided in Review, code R3-2). Two adoptions of different ids with the same login are caught by the Vault's unique rule (`duplicateAccount`).
- Persisted data: no schema change (`code_profile` and `account` exist since `v1`).

## Out of scope

- The add-account state machine, opening a terminal, the switch, and the pointer write (F6).
- Reading the plan or token expiry from the credentials item (F3, F6).
- Removing a profile (an approval gate in `docs/01-plan.md`).
- Orca-owned accounts' metadata sync (F4). Status and credential lookup work for any config dir, so they apply to Orca homes read-only.
- Windows/Linux `.credentials.json` (Phase 5).
- Live confirmation of the Keychain naming, the aliases and the `oauthAccount` keys: held for Tam as S1 and marked **[verify S1]**.

## Review

- **Recommended and chosen:** security and code. Risk is high (it reads Claude's Keychain items, and an untrusted account id reaches a file path), the diff touches `areas.sensitive` (`Profiles/**`), and Public Surface is not none. This is a high-risk M in an unattended Orca run, so the recommendation was taken without asking (Gate log).
- **Verdicts:**
  - security (`sdlc:code-reviewer`, opus) → `.sdlc/.work/findings/2026-11-29-m-profiles/security-r1.md` → PASS. It raised SEC-001 (medium, symlinked managed paths: fixed with CR-3/CR-5), SEC-002 (ticket), and SEC-003 and SEC-004 (low bugs, fixed).
  - code (built-in `code-review high --max-findings all`). Ratings are mine:
    - Round 1: `code-reviewer-r1.md` → FAIL on CR-1, CR-3 and CR-5 (high). The bugs CR-2, 4, 6, 7, 8, 10 and 11 were fixed too.
    - Round 2: `code-reviewer-r2.md` → FAIL on R2-1 (high: the CR-1 fix covered only a retry with the same login). The bugs R2-3, 4, 5, 7, 8 and 10 were fixed too.
    - Round 3: `code-reviewer-r3.md` → PASS (no high). Its medium and low bugs R3-2, 3, 4, 5, 7 and 8 were fixed test-first and closed by `verify.py`, as round 2 onward allows.
  - Dependency audit: no new dependency (CryptoKit is an Apple framework). No Swift audit tool exists in this repo, so none ran.
- **Fixed (high):**
  - CR-1 / R2-1: an interrupted adoption left an account that blocked every retry. A retry now takes over a `switchboard` account that has no profile, with the current label and login (`ProfileReviewFixTests` › ProfileAdoptReviewTests, `ProfileRetryTests`).
  - CR-3 / CR-5 / SEC-001: symlinked `claude-profiles`, `<id>` or `home` folders were followed. Create, share and adopt now share one check that refuses them with `notAFolder` (`ProfileReviewFixTests` › ProfileManagedPathTests).
- **Fixed (medium and low bugs):**
  - Identity and path spellings: an empty org UUID now counts as none (CR-2); config dirs compare by realpath in NFC (CR-10, R2-5, R3-5); ids compare without case and the account folder's on-disk name must match the id (SEC-003, R2-3, R3-4).
  - Sharing: a per-name `failed` outcome (CR-4, R3-3); a removed folder is restored with its mode, or `failed` is reported (CR-6, R2-4); a dangling source counts as `sourceMissing` (CR-7); a concurrent identical link reads as `alreadyLinked` (R3-8).
  - Adoption: `sharedLinks` follows the flag (CR-8); existing folders are set back to 0700 (CR-11); an orphan takes the current label (R2-8); concurrent adoption of one id is refused, using the `ProfileManager` actor and an in-flight set (R3-2).
  - `.claude.json` is read only through a non-blocking descriptor that is a regular file of at most 64 MiB (SEC-004, R2-7).
  - Comments: R2-10, R3-7.
- **Tickets:**
  - SEC-002 / CR-9 / R3-1: existence checks read the secret data and may bring up a Keychain prompt. The fix needs an attributes-only query on F1's `KeychainClient`, which is outside F2's Owns.
  - R2-2: `status` doesn't compare the signed-in login with the stored account. That needs F6's switch design.
  - R2-6: System default (`~/.claude`) isn't a profile. Now documented in P4.4/P5.3.
  - R3-6: a login removed in Orca blocks a native re-add as `duplicate` of a hidden id. Product decision for F4/F6.
  - Open race: a folder swapped between the check and the use needs the user's own rights to plant (the residual of SEC-001).
  - CR-12 / R2-9: the plan and log are recorded by the coordinator.
- **Drift and manual checks:** every `## Deviations` line in the state file:
  - test changes re-proven red at Base (realpath vs `/var`, lint wraps);
  - `contract/profiles.md` is new and outside Owns;
  - five new test files (edge cases and one per review round);
  - `## Decisions` gained four rows and the concurrency failure mode changed in Review (trust-anchor notices raised; unattended, so for Tam to accept).

  No `manual` ACs. CR-6's restore path and R2-7's swap race have no test, because they need a fault or a race injected between two system calls.
- **Lessons filed:** none in `knowledge/` or `recurring-defects.md` (outside F2's Owns). Proposed to the coordinator:
  - a gotcha: Foundation's `resolvingSymlinksInPath` maps `/private/var` to `/var`, so use `realpath(3)` for a real path, and `TempHome` paths are not real paths;
  - recurring-defect lines: "a managed-path check that looks only at the last components lets a symlinked parent redirect writes" and "two dependent store writes without a transaction leave a row that blocks every retry".
