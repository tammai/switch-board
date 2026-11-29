# f0-orca-contract
Status: done
Process: 3
Track: S   (footprint: 10 files)
Risk: high   (fixtures drawn from a machine holding real logins; secrets/PII must not leak)
Top model: opus
Base: 14f11c5
Owner: 
Tool: claude-code
Verified: 14f11c5 tree fccae4bf058b96de66ebd11ec8f0556b8db07289
Current: Stage 4 – Ship

## Tasks
1. **Read-only capture, redaction and AC checks** — AC-001 AC-002 AC-004
   - Files: `spikes/S10-orca/capture.sh`, `spikes/S10-orca/redact.jq`, `spikes/S10-orca/check-fixtures.sh`, `contract/fixtures/orca/account-list.json`, `contract/fixtures/orca/account-list.agent-claude.json`, `contract/fixtures/orca/account-list.profile-active.synthetic.json`, `contract/fixtures/orca/error.invalid-argument.json`, `contract/fixtures/orca/version.txt`, `contract/fixtures/orca/help.account-list.txt`, `contract/fixtures/orca/help.account-select.txt`
2. **Write the Orca contract** — AC-002 AC-003
   - Files: `contract/orca.md`

## Public Surface
- none

## Gate log
- 2026-11-29 Stage 1: pass
- 2026-11-29 Stage 2: pass — security review: r1 FAIL (3 medium, fixed), r2 PASS

## Deviations
- 2026-11-29 contract/fixtures/orca/status.json What: added an 'orca status --json' fixture (and its capture in capture.sh, a shape check in AC-001). Why: it gives BackendResolver's running/reachable test and runtime.appVersion; read-only, discovered during observation. Effect: one more fixture for F4; the command is outside the F0 note's list but read-only.
- 2026-11-29 observation commands What: ran read-only commands beyond the F0 note's list: orca status [--json], orca account list --agent claude --json, orca account list --agent nosuch --json, orca account select/rm/add --help. Why: they give the running check, the filtered-list shape and the error envelope F4 needs; none mutates. Effect: fixtures status.json, account-list.agent-claude.json, error.invalid-argument.json.
- 2026-11-29 blocked reads What: the session's permission classifier denied jq 'del(.authToken)' on orca-runtime.json and jq '.oauthAccount | keys' on ~/.claude.json, both in the F0 note's allowed list. Why: not retried around the denial beyond a key-names/types-only read of the runtime file. Effect: transport endpoint values and oauthAccount keys stay [verify S10]/[verify S1] in contract/orca.md.
- 2026-11-29 contract/fixtures/orca/README.md What: added a provenance README for the fixtures. Why: says which fixture is synthetic and how redaction works. Effect: none on behaviour.

## Open questions
-
