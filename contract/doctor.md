# Doctor (Settings › Run doctor)

What *Run doctor* checks, what it shows and the only things it may fix. mac is the reference; Windows follows these
rules with its own paths (Phase 5). Each rule names its test (`mac/SwitchboardTests/App/<File>` › suite).

## DR1 Running it
- **DR1.1** *Run doctor* runs every check of DR2, in this order: Orca, Claude Code, Claude Desktop, active account
  file, one row per Claude Code profile (listed accounts other than System default, as A5.1 orders them), one row per
  integration (I0 order). Each row has an id, a title, a state (`passed`, `warning`, `problem`) and a detail line;
  `Last run HH:mm` follows the run. Runs and fixes go one at a time: one asked for while another is under way waits
  for it, then runs, so a run after a fix always shows fresh rows. → `AppDoctorTests`, `AppDoctorReviewR1Tests`
- **DR1.2** Running it writes nothing: no file under the home, Switchboard's own folders included, and no Vault row
  changes (a profile's stored status included). Only a fix (DR3) writes. → `AppDoctorTests`
- **DR1.3** A check that fails to run (a Keychain error, a process that can't start) is a `warning` row
  `Couldn't check: <reason>`; the other checks still run. → `AppDoctorTests`
- **DR1.4** Detail lines are redacted (C-rules on secrets) and paths under the home are shown with `~`. Text from
  another program (`claude --version`, Orca's or Claude Desktop's version) has escape sequences, control and
  bidirectional characters removed and is redacted before it is cut to length. → `AppDoctorTests`,
  `AppDoctorReviewR1Tests`

## DR2 Checks
- **DR2.1 Orca** (`orca`): *Use Orca* off → `passed` `Off in Settings`; not installed → `passed` `Not installed`; running →
  `passed` `Orca <version> is running`; installed, not running → `warning` `Installed, not running`; a version below the
  minimum (B1) → `problem` `Orca <version> is older than <minimum>; update Orca`. Uses `BackendResolver.resolve`.
  → `AppDoctorTests`
- **DR2.2 Claude Code** (`claude-code`): the first executable regular file (after symlinks) among the candidates
  (`~/.claude/local/claude`, `~/.local/bin/claude`, `/opt/homebrew/bin/claude`, `/usr/local/bin/claude`) is run as
  `<path> --version` with Switchboard's environment, never through a shell; after 10 s it is sent SIGTERM and the
  doctor goes on without waiting for it to exit. Its
  first output line (at most 80 characters) → `passed`; a non-zero exit or the timeout → `warning`
  `Couldn't read its version`; one that can't start → `warning` `Couldn't check: <path> didn't start`; while a run
  the doctor stopped waiting for hasn't exited, none is started → `warning` `Couldn't read its version: an earlier run
  hasn't exited`; no candidate → `warning` `Not found in ~/.claude/local, ~/.local/bin, /opt/homebrew/bin
  or /usr/local/bin`. → `AppDoctorTests`
- **DR2.3 Claude Desktop** (`claude-desktop`): while a Desktop operation runs → `warning` `A Claude Desktop change is
  running` (no fix); else an interrupted operation's journal (D4.1) → `problem` `A Desktop switch was interrupted.
  Quit Claude, then choose Fix to put the login back.` with fix `finishDesktopRecovery`; not installed → `passed` `Not installed`; Claude's data folder present
  and not in a known shape (D1.3) → `warning` `Its files aren't in a shape Switchboard knows (<what>)`; else `passed`
  `Claude Desktop <version>`. The version is the app bundle's `CFBundleShortVersionString` **[verify S4]**.
  → `AppDoctorTests`
- **DR2.4 Active account file** (`pointer`): the same comparison K1.9's repair makes, without writing (the path as
  written against the profile's; a rollback still owed counts as different; no stored account → `passed`): the same
  → `passed` `Follows <label>`; unreadable or another path → `problem` `Doesn't follow <label>` with fix
  `repairPointer`; the active account has no usable profile → `warning` `<label> has no usable profile`; the store
  unreadable → `warning` `Couldn't check: …`. → `AppDoctorTests`, `AppDoctorReviewR1Tests`
- **DR2.5 Profiles** (`profile-<accountId>`, title `Claude Code: <label>`): `ProfileManager.status(of:configDir:)`
  (read only: the Keychain is asked for existence only, no prompt): `ready` → `passed` `Signed in`; `needs_sign_in` →
  `warning` `Sign in again` (`Sign in again in Orca` for an Orca account); `missing` → `problem` `Profile folder missing`.
  → `AppDoctorTests`
- **DR2.6 Integrations** (`integration-<name>`, title as the Settings toggle): `installed` → `passed` `On`;
  `notInstalled` → `passed` `Off`; `needsAttention(reason)` → `warning` `<reason>. Turn it off and on under
  Integrations above.` The doctor never writes the user's files. → `AppDoctorTests`

## DR3 Fixes
Only Switchboard's own state. After a fix the doctor runs again.
- **DR3.1** `repairPointer`: K1.9's pointer repair. → `AppDoctorTests`
- **DR3.2** `finishDesktopRecovery`: D4.2's recovery, its result shown as D6.4 does (with Claude running it waits).
  It runs only while no Desktop operation does, and holds the Desktop controls while it runs (D6.2); the provider
  also refuses a recovery while one of its operations runs (`busy`). → `AppDoctorDesktopTests`,
  `AppDoctorReviewR1Tests`
