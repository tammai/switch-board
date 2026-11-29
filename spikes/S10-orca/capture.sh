#!/bin/bash
# F0 / S10 read-only capture. Runs only read-only `orca` commands, keeps raw output in a scratch folder outside the
# repo ($1), redacts it, and moves fixtures into contract/fixtures/orca/ only when check-fixtures.sh secrets passes
# against them with the raw identifiers as its leak list. Never runs `orca account select|add|rm`, never reads a secret.
set -euo pipefail
umask 077   # raw captures hold real emails and ids
repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
scratch_arg="${1:?usage: capture.sh <scratch-dir-outside-repo>}"
created=""; [ -d "$scratch_arg" ] || { mkdir -p "$scratch_arg"; created=1; }
scratch="$(cd "$scratch_arg" && pwd -P)"
case "$scratch/" in "$repo"/*)
  [ -n "$created" ] && rmdir "$scratch"
  echo "refusing: $scratch is inside the repo; raw captures hold real identities" >&2; exit 1 ;;
esac
out="$repo/contract/fixtures/orca"
# A fresh folder per run: never delete or overwrite anything already in the folder we were given.
scratch="$(mktemp -d "$scratch/s10.XXXXXX")"
stage="$scratch/stage"
mkdir -p "$stage" "$out"

orca --version > "$scratch/version.txt"
orca account list --help > "$scratch/help.account-list.txt"
orca account select --help > "$scratch/help.account-select.txt"
orca account list --json > "$scratch/list.json"
orca account list --agent claude --json > "$scratch/list-agent-claude.json"
orca account list --agent nosuch --json > "$scratch/error.json" || true   # exit 1 is the behaviour observed
orca status --json > "$scratch/status.json"

# Text outputs go through the same redaction as JSON strings (wrapped as JSON strings), after the JSON captures so
# they share one mapping.
for t in version help.account-list help.account-select; do jq -Rs . "$scratch/$t.txt" > "$scratch/$t.str.json"; done
jq -s -f "$repo/spikes/S10-orca/redact.jq" \
  "$scratch/list.json" "$scratch/list-agent-claude.json" "$scratch/status.json" "$scratch/error.json" \
  "$scratch/version.str.json" "$scratch/help.account-list.str.json" "$scratch/help.account-select.str.json" \
  > "$scratch/redacted.json"
jq '.[0]' "$scratch/redacted.json" > "$stage/account-list.json"
jq '.[1]' "$scratch/redacted.json" > "$stage/account-list.agent-claude.json"
# Capabilities trimmed to the ones an account/usage client could gate on; the full list is several hundred entries.
jq '.[2] | .result.runtime.capabilities |= map(select(test("^accounts\\.|^runtime\\.status")))' "$scratch/redacted.json" > "$stage/status.json"
jq '.[3]' "$scratch/redacted.json" > "$stage/error.invalid-argument.json"
jq -j '.[4]' "$scratch/redacted.json" > "$stage/version.txt"
jq -j '.[5]' "$scratch/redacted.json" > "$stage/help.account-list.txt"
jq -j '.[6]' "$scratch/redacted.json" > "$stage/help.account-select.txt"
cp "$out/README.md" "$stage/README.md" 2>/dev/null || true

# Synthetic [verify S10]: a managed account selected. Observing it needs `orca account select` (held), so only the two
# selection fields change; usage blocks stay as captured and are not evidence of the selected-account usage shape.
jq '(.result.claude.accounts[0].id) as $id
    | .result.claude.activeAccountId = $id
    | .result.claude.activeAccountIdsByRuntime.host = $id' \
  "$stage/account-list.json" > "$stage/account-list.profile-active.synthetic.json"

# Leak list from atoms of the raw captures: ids, emails and their local parts, names, user folder names, $USER.
raw=("$scratch/list.json" "$scratch/list-agent-claude.json" "$scratch/status.json" "$scratch/error.json")
{
  jq -r '[.. | strings] + [.. | objects | keys[]] | .[]' "${raw[@]}" \
    | grep -Eio '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]+|(/Users|/home)/[^/" ]+' \
    | grep -Eiv '@([a-z0-9.-]+\.)?example(\.com)?$' \
    | sed -E 's#^/[A-Za-z]+/##' || true
  jq -r '[.. | strings] + [.. | objects | keys[]] | .[]' "${raw[@]}" \
    | grep -Eo '^[A-Za-z0-9._%+-]+@' | grep -v '^[A-Za-z0-9]\{1,2\}@$' | tr -d @ || true
  jq -r '[.. | objects | to_entries[] | select(.key | test("(name|label)$"; "i")) | .value | strings] | .[]' "${raw[@]}"
  echo "$USER"
} | grep -v '^fakeuser$' | sort -u > "$scratch/identifying.txt"

if ! SB_FIXTURES_DIR="$stage" SB_CONTRACT=/dev/null SB_LEAK_LIST="$scratch/identifying.txt" \
     "$repo/spikes/S10-orca/check-fixtures.sh" secrets; then
  echo "redaction check failed: nothing written to $out; staged files left in $stage for inspection" >&2
  exit 1
fi
for f in "$stage"/*; do cp "$f" "$out/"; done
echo "fixtures written to $out; raw captures stay in $scratch"
