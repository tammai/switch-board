# Orca fixtures

Captured from Orca 1.4.281 on 2026-11-29 by `spikes/S10-orca/capture.sh` (read-only commands only) and redacted by
`spikes/S10-orca/redact.jq`. Shapes and numbers are real; identities are fake. The contract is `contract/orca.md`.

| File | Source | Notes |
|---|---|---|
| `account-list.json` | `orca account list --json`, System default selected | non-Claude providers dropped |
| `account-list.agent-claude.json` | `orca account list --agent claude --json` | flat Claude section, no `rateLimits` |
| `account-list.profile-active.synthetic.json` | **synthetic**: `account-list.json` with `activeAccountId` and `activeAccountIdsByRuntime.host` set to the first account | **[verify S10]**: not observed; usage blocks left as captured, so use it for the selection fields only |
| `status.json` | `orca status --json` | `capabilities` trimmed to `accounts.*` and `runtime.status*` |
| `error.invalid-argument.json` | `orca account list --agent nosuch --json` (exit 1) | the error envelope |
| `version.txt` | `orca --version` | |
| `help.account-list.txt`, `help.account-select.txt` | `--help` of those commands | example emails are Orca's own `.example` ones |

Redaction: every UUID (any case, anywhere in a string or key) becomes `00000000-0000-4000-8000-<n>`, every email
`user<n>@example.com`, every value under a key ending in `name` or `label` (`organizationName`, …) `Example Org <n>`, every user
folder `/Users/fakeuser`. One mapping covers all captures, so an id names the same account in every file. Timestamps,
percentages and the pid are kept as captured. `capture.sh` writes nothing here unless
`spikes/S10-orca/check-fixtures.sh secrets` passes on the staged files with the raw identifiers as its leak list.
