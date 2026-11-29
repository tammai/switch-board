# Orca contract (macOS)

What Switchboard may rely on when it talks to Orca. Observed read-only on 2026-11-29 (F0, the read-only half of
spike S10); everything not observed is marked **[verify S10]** and must fail safe (constitution IV): an unknown
shape means "Orca installed, not running" for the backend and "unknown" for usage, never a guessed value.

Fixtures: `contract/fixtures/orca/` (redacted; see its README). Reproduce them with
`spikes/S10-orca/capture.sh <scratch-dir-outside-repo>`, which runs only the read-only CLI commands below. Lines
marked *(one-off)* were observed outside the CLI (a folder listing, key names of the runtime file, Keychain
attributes without `-w`) and are not reproduced by the script.

## 1. Version
- Observed: Orca **1.4.281** (`orca --version` prints `1.4.281` alone on one line; `status.json` →
  `result.runtime.appVersion` gives the same).
- CLI binary *(one-off)*: `/Applications/Orca.app/Contents/Resources/bin/orca`, also on `PATH` as `orca`.
- 1.4.281 is the only version observed. The minimum supported version is held for Tam **[verify S10]** (§8).
- `orca status --json` lists `result.runtime.capabilities` (strings like `accounts.usage-credentials.v1`). No
  capability names the account RPC methods, so the RPC gate is the version, not a capability **[verify S10]**.

## 2. CLI
Every command takes `--json`. JSON output is one envelope on stdout:

| Field | Type | Meaning |
|---|---|---|
| `id` | string | request id: a fresh UUID per runtime call; a fixed word (`local`, `local-status`) when the CLI answered without the runtime |
| `ok` | bool | success |
| `result` | object | present when `ok` |
| `error` | `{code, message}` | present when not `ok` (§7) |
| `_meta.runtimeId` | string \| null | the runtime's id; `null` when the runtime wasn't reached; equals `orca-runtime.json` → `runtimeId` |

Exit code 0 with `ok: true`; 1 with `ok: false` (observed for `invalid_argument`). Read both; trust neither alone.
`orca account list --json` answered in ~0.15 s *(one-off timing)*.

| Command | Use in Switchboard | Observed |
|---|---|---|
| `orca status --json` | `BackendResolver`: running = `result.app.running && result.runtime.reachable` | yes (`status.json`) |
| `orca account list --json` | accounts **and usage** (§3, §6) | yes (`account-list.json`) |
| `orca account list --agent claude --json` | accounts only: `result` is the flat Claude section, **no `rateLimits`** | yes (`account-list.agent-claude.json`) |
| `orca account select --agent claude --account <id\|email\|label\|system> [--json]` | switch an Orca-owned account | help only (`help.account-select.txt`); output shape **[verify S10]** |
| `orca account add` / `orca account rm` | never called by Switchboard (re-sign-in and removal happen in Orca) | help only |

`select` notes from its help: an email shared by several accounts is refused, so **always pass the id**; the
selection applies to agents launched on that host after it; `system` is the provider's own sign-in.

## 3. Account list
`orca account list --json` → `result.claude` (other providers' keys are present and ignored):

| Field | Type | Notes |
|---|---|---|
| `accounts[]` | array | managed Claude accounts (below) |
| `activeAccountId` | string \| null | the selected account; **`null` means `system`** (observed) |
| `activeAccountIdsByRuntime` | `{host: string\|null, wsl: {<distro>: id}}` | per runtime; Switchboard reads `host` only. `wsl` observed empty **[verify S10]** |
| `systemDefaultHome` | string | the System default config dir (`~/.claude`, absolute) |
| `systemDefaultEmail` | string | identity of the System default login |
| `systemDefaultOrganizationUuid` | string | its organisation |

`accounts[]` fields (all present on every observed account):

| Field | Type | Notes |
|---|---|---|
| `id` | string (UUID) | stable account id; what `select` takes |
| `email` | string | identity |
| `organizationUuid`, `organizationName` | string | identity is (email, organisation): two accounts may share an email |
| `home` | string | the account's `CLAUDE_CONFIG_DIR` (§4) |
| `authMethod` | string | observed `subscription-oauth` |
| `managedAuthRuntime` | string | observed `host`; WSL accounts would differ **[verify S10]** |
| `wslDistro` | string \| null | `null` on host accounts |
| `createdAt`, `updatedAt`, `lastAuthenticatedAt` | number | epoch **milliseconds** |

- There is **no `label` field** for Claude accounts and **no `needsSignIn` field** (SPEC §4d assumed one). Sign-in
  state must come from the usage block (§6): `failureKind: "stale-token"` is the only signal seen, and Orca's own
  text for it is "usage updates the next time Claude runs", i.e. not necessarily signed out **[verify S10]**.
  Until verified, Switchboard shows such an account as usage `unknown`, not `needs_sign_in`.
- A managed account may be **the same login as the System default** (same email and organisation; observed:
  `systemDefaultEmail` / `systemDefaultOrganizationUuid` equal one account's). Switchboard lists both rows (they
  route to different config dirs) and must not merge them by email.
- Account order in `accounts[]` is not by creation time; sort for display yourself.
- Non-Claude sections (`codex`, `opencode`, `devin`, `antigravity`, other `rateLimits.*`) carry other identities;
  parsers ignore them and fixtures drop them.

## 4. Profile home
- Orca userData *(one-off)*: `~/Library/Application Support/orca/` (lowercase `orca`); it is also the parent of every
  `home` in the fixtures.
- Each managed account's config dir is `accounts[].home` = `<userData>/claude-profiles/<id>/home` (holds for every
  observed account). **Use `home` as given**; derive it from the id only to recognise a path, never to build one.
- System default: `systemDefaultHome` (`~/.claude`). Switchboard's pointer for System default stays empty (SPEC §4).
- Keychain *(one-off)*: the System default item was observed with service `Claude Code-credentials` and account equal to
  `$USER` (which matches `^[a-zA-Z0-9._-]+$`), attributes only, no secret read. Profile items
  (`Claude Code-credentials-<sha256(NFC(home))[0..8]>`) were not looked at **[verify S1]**. Orca's usage metadata
  says the same thing: `credentialSource` is `legacy-keychain` for the System default and `scoped-keychain` for
  profiles.
- Other userData names seen (not read; Switchboard never reads or writes them): `orca-profile-index.json`,
  `claude-observed-config-dirs.json`, `orca-claude-usage*.json`, `shell-wrappers/`, `agent-hooks/`,
  `claude-hook-plugin/`.

## 5. Runtime file
`<userData>/orca-runtime.json`, key names and value types observed *(one-off; values not read except to compare
`runtimeId`)*:

| Key | Type | Notes |
|---|---|---|
| `authToken` | string | **secret**: never logged, stored, snapshotted or put in a fixture |
| `pid` | number | Orca's process id |
| `runtimeId` | string | equals `_meta.runtimeId` and `orca status` → `result.runtime.runtimeId` |
| `startedAt` | number | start time |
| `transports[]` | `{kind, endpoint}` | kinds `unix` and `websocket` |

- The Unix socket sits in userData as `o-<pid>-<first 4 chars of runtimeId>.sock` (one such file matched). Read
  the path from `transports[kind=unix].endpoint`, never build it **[verify S10]**: endpoint values were not read.
- RPC framing (NDJSON per `docs/orca-learnings.md` §5), the auth handshake, and the shapes of `accounts.list`,
  `accounts.selectClaude` and `accounts.subscribe` were not observed **[verify S10]**. Until they are, `OrcaSync`
  uses the CLI poll (30 s) and the RPC path stays off.

## 6. Usage
`orca account list --json` → `result.rateLimits` (not present with `--agent claude`):

- `claude`: usage of the **selected** login (the System default in the capture: `usageMetadata.authProvenance`
  `system`). With a managed account selected, whether `claude` then carries that account's usage is
  **[verify S10]**; match by `authProvenance`, not by position. The synthetic profile-active fixture changes the
  selection fields only, so tests use it for selection, never as evidence of where usage goes.
- `claudeTarget`: `{runtime: "host", wslDistro: null}`.
- `inactiveClaudeAccounts[]`: `{accountId, rateLimits, updatedAt, isFetching}` for each managed account not
  selected (with `system` selected: every account). `rateLimits.usageMetadata.authProvenance` is
  `profile:<accountId>` and `readingAccount.accountId` equals `accountId`.

A `rateLimits` block:

| Field | Type | Maps to (SPEC §5) |
|---|---|---|
| `session` | window \| null | 5-hour |
| `weekly` | window \| null | 7-day |
| `fableWeekly` | window \| null | model-scoped weekly |
| `monthly` | window \| null | not shown (only on inactive blocks, always `null` so far) |
| `extraUsage` | null (only value seen) | extra usage **[verify S10]** |
| `planType` | string | plan (`team`, `pro` seen) |
| `status` | `ok` \| `error` | `error` → keep last numbers, mark stale |
| `error` | string \| null | human text, display only |
| `updatedAt` | number (ms) | data age |
| `usageMetadata` | object | `source` (`live-session`), `lastSuccessfulSource`, `credentialSource`, `authProvenance`, `failureKind` (`stale-token`), `attemptedSources` (`["oauth"]`), `readingAccount` |

A window is `{usedPercent, windowMinutes, resetsAt, resetDescription}`: `usedPercent` 0–100 (integers seen),
`windowMinutes` 300 or 10080, `resetsAt` epoch **ms** here (keep F3's s/ms/ISO normalisation anyway),
`resetDescription` a localised display string that is never parsed. A `null` window means unknown, not 0 %.

## 7. Errors
- Envelope: `{"id": "local", "ok": false, "error": {"code": "invalid_argument", "message": "…"}, "_meta":
  {"runtimeId": null}}`, exit 1 (`error.invalid-argument.json`).
- Only `invalid_argument` was observed. Codes for "runtime not running", "account not found", "ambiguous email"
  and "select refused" are **[verify S10]**. Rule: any non-zero exit, `ok: false`, unparsable stdout or a timeout on
  `status` or `account list` → backend state "installed, not running" (SPEC §4c); on `select` → the switch
  fails visibly and the pointer is not written.
- Behaviour with Orca quit (does the CLI start Orca, error, or hang?) was not observed **[verify S10]**: the timeout
  above covers the hang case.

## 8. Open points
Held for Tam (the live half of S10, `docs/04-implementation-plan.md` §5):
1. `orca account select --agent claude --account <id>` and `--account system`: output shape, exit code, and how
   `account list` reflects it (`activeAccountId`, which block `rateLimits.claude` describes) **[verify S10]**.
2. RPC over the Unix socket: framing, auth with `authToken`, `accounts.list` / `accounts.selectClaude` /
   `accounts.subscribe` message shapes, and which version introduced them **[verify S10]**.
3. CLI behaviour when Orca is installed but not running **[verify S10]**.
4. The minimum Orca version Switchboard supports (1.4.281 is the only one seen) **[verify S10]**.
5. Whether `failureKind: "stale-token"` ever means "signed out", and what a signed-out account looks like
   **[verify S10]**.
6. WSL fields (`activeAccountIdsByRuntime.wsl`, `managedAuthRuntime` other than `host`) — Windows only, Phase 5.
7. Profile Keychain item names and the `.claude.json` `oauthAccount` keys in profile homes **[verify S1]**
   (`oauthAccount` keys were not read in F0).
