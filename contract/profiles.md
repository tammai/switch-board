# Profiles (contract)

Numbered, testable rules for Claude Code profiles, which both apps implement. This file continues
`contract/provider-behaviour.md` (rules C1–C5) and has the same format. Sources: `docs/SPEC.md` §4, `docs/03-playbook.md`
"Profiles", `docs/orca-learnings.md` §2. **[verify S1]** marks behaviour the held Keychain spike must still confirm. Code
behind such a rule fails safe: an unknown shape is treated as "not signed in", never as a guessed account.

## P. Profiles (F2)

### P1 Managed profile home
- **P1.1** A Switchboard-managed profile's config dir is `~/Library/Application Support/Switchboard/claude-profiles/<accountId>/home`.
  `claude-profiles`, `<accountId>` and `home` are created with mode 0700; creating it again keeps their contents and sets
  the three folders back to 0700. → `Profiles/ProfileHomeTests`, `Profiles/ProfileReviewFixTests` › ProfileManagedPathTests
- **P1.2** An account id is 1–128 characters from `[A-Za-z0-9._-]`, starts with a letter or digit, and is not `system`
  in any case. Anything else is refused (`invalidAccountId`) and nothing is created. Ids are compared without case,
  because they name folders on a case-insensitive file system. If `claude-profiles`, `<accountId>` or `home` exists but
  is not a real folder (a file or a symlink), creating, sharing and adopting are refused (`notAFolder`). If the account
  folder on disk is spelled differently from the id (another account's folder in another case), they are refused
  (`accountExists`). Any other file-system failure is reported
  (`ioFailure`). → ProfileHomeTests
- **P1.3** Switchboard creates and links only inside its own `claude-profiles/` folder. It never writes into an Orca
  profile home or `~/.claude`.

### P2 Shared setup (share-links)
- **P2.1** The names shared from `~/.claude` are `skills`, `agents`, `commands`, `plugins`, `settings.json` and `CLAUDE.md`,
  plus `projects` when the profile shares history (**[verify S9]**). Each link is a symlink in the profile home to the
  absolute path `~/.claude/<name>`. → `Profiles/ProfileSharingTests`
- **P2.2** For each name, the outcome is one of these:
  - `linked`: the target was missing, or was an empty folder (removed with `rmdir`, so a folder that is not empty at that
    moment is never removed).
  - `alreadyLinked`: the target is already a symlink to that exact path.
  - `userOwned`: anything else is there (a file, a folder that is not empty, a symlink to somewhere else, a dangling
    symlink). It is left exactly as it is.
  - `sourceMissing`: `~/.claude/<name>` doesn't exist, or is a symlink to nothing. Nothing is created in the profile or
    in `~/.claude`.
  - `failed`: a file-system call failed for this name, or something appeared at the target right after its empty folder
    was removed. A removed empty folder is put back with its mode when nothing took its place. The other names still
    run.
  → ProfileSharingTests, `Profiles/ProfileReviewFixTests` › ProfileShareFailureTests
- **P2.3** Sharing never creates, changes or removes anything under `~/.claude`. → ProfileSharingTests

### P3 Identity
- **P3.1** A profile's identity is read from `<configDir>/.claude.json` → `oauthAccount`: `accountUuid` (required, a
  non-empty string), `emailAddress`, `organizationUuid` and `organizationName` (optional strings; an empty string counts
  as absent) **[verify S1]**.
  → `Profiles/ProfileIdentityTests`
- **P3.2** If the file is missing, or `oauthAccount` is missing or `null`, the profile is not signed in. If the file
  can't be read, isn't a regular file (a FIFO would block), is larger than 64 MiB, isn't a JSON object, or `oauthAccount`
  or any of its four keys has another shape, the identity is `unknown`. An unknown identity never selects or creates an account. → ProfileIdentityTests

### P4 Keychain naming (read only)
- **P4.1** The default item's service is `Claude Code-credentials`. A profile's service is
  `Claude Code-credentials-<h>`, where `<h>` is the first 8 lowercase hex characters of the SHA-256 of the UTF-8 bytes of
  the config-dir path in Unicode NFC. → `Profiles/KeychainNamingTests`
- **P4.2** The Keychain account is `$USER` if it matches `^[a-zA-Z0-9._-]+$`, else `claude-code-user` (also when `$USER`
  is unset or empty). → KeychainNamingTests
- **P4.3** Aliases, in order, without duplicates: the literal path, then its `realpath`; for each of these under the home
  folder (the literal home or its `realpath`), the spellings `~/<rest>` and `$HOME/<rest>` (written literally); and each
  of these without and with a trailing `/`. Claude may have hashed any of them **[verify S1]**. → KeychainNamingTests
- **P4.4** A profile's credentials are the first alias whose service has an item for the account of P4.2. A profile never
  reads the default item, not even as a fallback. The usage endpoint's token is read this way (contract U4.1). A
  Keychain error other than "not found" is reported, never treated as signed out. These rules are for profiles:
  System default (`~/.claude`) uses the default item and is not looked up or status-checked this way. → `Profiles/ProfileCredentialTests`

### P5 Adding and checking a profile
- **P5.1** Adopting a signed-in managed profile stores an Account (owner `switchboard`, identity from P3.1, the given
  label) and its CodeProfile (config dir, the shared names that are links now among those the share-history flag
  covers, share-history flag, status `ok`). An account with the same id, owner `switchboard` and no CodeProfile (left
  by an interrupted adoption) is taken over: it keeps its creation date and gets the current label and login.
  → `Profiles/ProfileAdoptTests`, `Profiles/ProfileReviewFixTests` › ProfileAdoptReviewTests
- **P5.2** Adoption is refused, and nothing is stored, when the profile is not signed in (`notSignedIn`), its identity is
  unknown (`identityUnknown`), another account already has the same account UUID and organisation UUID (no organisation
  counts as one value; `duplicate`, naming the existing account), another account already uses the config dir
  (`configDirInUse`; paths are compared by realpath, which gives the on-disk case, without a trailing slash, in NFC),
  another adoption of the same id is under way, an account with the
  same id already exists (`accountExists`), the managed home is not a real folder (`notAFolder`), or no credentials
  item is found
  (`notSignedIn`). → ProfileAdoptTests
- **P5.3** (profiles only, see P4.4) A profile's status is `missing` when its config dir is not a folder. It is `ok` when it has a signed-in identity
  and a credentials item (P4.4). Otherwise it is `needs_sign_in`, including when the identity is unknown.
  → `Profiles/ProfileStatusTests`
- **P5.4** No secret leaves the Keychain read: a credentials item found by P4.4 prints as `<redacted>`, and nothing
  Switchboard stores holds it. → ProfileCredentialTests, ProfileAdoptTests
