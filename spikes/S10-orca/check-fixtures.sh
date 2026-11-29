#!/bin/bash
# Acceptance checks for F0: the Orca contract and its redacted fixtures.
# Usage: check-fixtures.sh <shape|secrets|contract|relations|selftest>
# Optional: SB_LEAK_LIST=<file of real identifying strings, kept outside the repo> adds an exact-match leak test
# (capture.sh always sets it). SB_FIXTURES_DIR / SB_CONTRACT point the checks at another copy (capture staging, selftest).
set -uo pipefail
self="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
repo="$(cd "$(dirname "$0")/../.." && pwd)"
fx="${SB_FIXTURES_DIR:-$repo/contract/fixtures/orca}"
doc="${SB_CONTRACT:-$repo/contract/orca.md}"
fail=0
no() { echo "FAIL: $*"; fail=1; }
need() { [ -f "$fx/$1" ] || { no "missing fixture $1"; return 1; }; }
jqok() { jq -e "$2" "$fx/$1" >/dev/null 2>&1 || no "$1: $3"; }

shape() {
  for f in account-list.json account-list.agent-claude.json account-list.profile-active.synthetic.json error.invalid-argument.json status.json; do
    need "$f" && { jq empty "$fx/$f" 2>/dev/null || no "$f is not valid JSON"; }
  done
  need version.txt; need help.account-list.txt; need help.account-select.txt
  [ "$fail" = 0 ] || return
  jqok account-list.json '.ok == true and (.result.claude | has("accounts") and has("activeAccountId") and has("activeAccountIdsByRuntime") and has("systemDefaultHome") and has("systemDefaultEmail"))' "claude section keys"
  jqok account-list.json '.result.claude.accounts | length > 0 and all(has("id") and has("email") and has("home") and has("organizationUuid") and has("organizationName") and has("authMethod") and has("managedAuthRuntime") and has("lastAuthenticatedAt"))' "account fields"
  jqok account-list.json '.result.rateLimits | has("claude") and has("inactiveClaudeAccounts")' "rateLimits keys"
  jqok account-list.json '.result.rateLimits.claude | has("session") and has("weekly") and has("status") and has("planType")' "rateLimits.claude window keys"
  jqok account-list.agent-claude.json '.ok == true and (.result | has("accounts") and has("activeAccountId")) and (.result | has("rateLimits") | not)' "--agent claude result is the flat claude section without rateLimits"
  jqok account-list.profile-active.synthetic.json '.result.claude.activeAccountId as $a | $a != null and ([.result.claude.accounts[].id] | index($a) != null)' "synthetic active id names a listed account"
  jqok error.invalid-argument.json '.ok == false and (.error.code | type == "string") and (.error.message | type == "string")' "error envelope"
  jqok status.json '.ok == true and (.result.app.running | type == "boolean") and (.result.runtime.reachable | type == "boolean") and (.result.runtime.appVersion | type == "string") and (.result.runtime.capabilities | type == "array")' "status fields"
  grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' "$fx/version.txt" || no "version.txt is not x.y.z"
}

secrets() {
  [ -d "$fx" ] && [ -n "$(find "$fx" -type f)" ] || { no "no fixtures"; return; }
  local corpus stripped list; corpus="$(mktemp)"; stripped="$(mktemp)"; list="$(mktemp)"
  trap 'rm -f "$corpus" "$stripped" "$list"' RETURN
  # Files, not `echo | grep -q`: an early grep exit would SIGPIPE the writer and, under pipefail, hide a match.
  find "$fx" -type f -exec cat {} + > "$corpus"; [ -f "$doc" ] && cat "$doc" >> "$corpus"
  sed -E 's/00000000-0000-4000-8000-[0-9]{12}//g' "$corpus" > "$stripped"
  # Emails anywhere (values, keys, prose): only reserved example domains.
  [ -n "$(grep -Eo '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]+' "$corpus" | grep -Eiv '@([a-z0-9.-]+\.)?example(\.com)?$')" ] && no "a real-looking email is present"
  # UUIDs in any case: only the fake series.
  grep -Eiq '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' "$stripped" && no "a non-fake UUID is present"
  # User folders anywhere in a string: only /Users/fakeuser.
  [ -n "$(grep -Eio '(/Users|/home)/[A-Za-z0-9._-]+' "$corpus" | grep -v '^/Users/fakeuser$')" ] && no "a real-looking user path is present"
  # Token-like: Anthropic prefixes, JWTs, hex runs from 24 chars, opaque runs from 32.
  grep -Eq 'sk-ant-|eyJ[A-Za-z0-9_-]{10,}' "$corpus" && no "a token-like prefix is present"
  grep -Eq '[0-9a-fA-F]{24,}' "$stripped" && no "a long hex string (token-like) is present"
  [ -n "$(grep -Eo '[A-Za-z0-9+_=-]{32,}' "$stripped" | grep -Ev '^[a-z-]+$')" ] && no "a long opaque string (token-like) is present"
  # JSON: secret-named keys carry no value; name-like keys carry only fake names.
  local f
  while IFS= read -r f; do
    jq -e '[.. | objects | to_entries[]
             | select(.key | test("(token|secret|password|api_?key|credential|cookie|session_?key)s?$"; "i"))
             | select(.value != null and (.value | tostring | startswith("<") | not))] | length == 0' "$f" >/dev/null 2>&1 \
      || no "$(basename "$f"): a secret-named key carries a value (or the file is not JSON)"
    jq -e '[.. | objects | to_entries[]
             | select(.key | test("(name|label)$"; "i"))
             | select(.value | type == "string")
             | select(.value | test("^(Example Org [0-9]+|<.*>)$") | not)] | length == 0' "$f" >/dev/null 2>&1 \
      || no "$(basename "$f"): a name-like key holds a real-looking name"
  done < <(find "$fx" -type f -name '*.json')
  if [ -n "${SB_LEAK_LIST:-}" ]; then
    [ -r "$SB_LEAK_LIST" ] || { no "leak list $SB_LEAK_LIST is unreadable"; return; }
    grep -v '^[[:space:]]*$' "$SB_LEAK_LIST" > "$list"
    [ -s "$list" ] && grep -rqiFf "$list" "$fx" "$doc" && no "a captured real identifier is present"
  fi
}

contract() {
  [ -f "$doc" ] || { no "contract/orca.md missing"; return; }
  for h in '## 1. Version' '## 2. CLI' '## 3. Account list' '## 4. Profile home' '## 5. Runtime file' '## 6. Usage' '## 7. Errors' '## 8. Open points'; do
    grep -qF "$h" "$doc" || no "orca.md lacks section '$h'"
  done
  [ -f "$fx/version.txt" ] && { grep -qF "$(cat "$fx/version.txt")" "$doc" || no "orca.md does not name the observed version"; }
  grep -q '\[verify S10\]' "$doc" || no "orca.md marks no [verify S10] points"
}

relations() {
  need account-list.json || return
  jqok account-list.json '.result.claude.accounts | all(. as $a | $a.home | endswith("/claude-profiles/" + $a.id + "/home"))' "home is <userData>/claude-profiles/<id>/home"
  jqok account-list.json '.result.rateLimits.inactiveClaudeAccounts | all(. as $i | $i.rateLimits.usageMetadata.authProvenance == "profile:" + $i.accountId)' "authProvenance is profile:<accountId>"
  jqok account-list.json '([.result.rateLimits.inactiveClaudeAccounts[].accountId] | sort) == ([.result.claude.accounts[].id] | sort)' "with system active, every account is in inactiveClaudeAccounts"
  jqok account-list.agent-claude.json '[.result.accounts[].id] | sort' "agent-claude ids readable"
  [ -f "$fx/account-list.agent-claude.json" ] && { [ "$(jq -c '[.result.claude.accounts[].id]|sort' "$fx/account-list.json")" = "$(jq -c '[.result.accounts[].id]|sort' "$fx/account-list.agent-claude.json")" ] || no "ids differ between the two list fixtures"; }
}

# Plants one leak of each class into a copy of the fixtures and expects `secrets` to reject every one.
selftest() {
  local tmp; tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' RETURN
  cp -R "$fx" "$tmp/clean"; cp "$doc" "$tmp/orca.md"
  SB_FIXTURES_DIR="$tmp/clean" SB_CONTRACT="$tmp/orca.md" SB_LEAK_LIST= "$self" secrets >/dev/null || no "clean copy fails secrets"
  local samples=(
    'txt|Signed in as someone@corp.io today'
    'txt|id ABCDEF12-3456-4789-ABCD-EF0123456789'
    'txt|failed to read /Users/realname/x'
    'txt|failed to read /home/realname/x'
    'txt|sk-ant-oat01-abc'
    'txt|token 0123456789abcdef0123456789abcdef'
    'txt|token AbCdEfGhIjKlMnOpQrStUvWxYz0123456789'
    'json|{"accessToken": "abc"}'
    'json|{"organizationName": "Acme Corp"}'
    'json|{"label": "Pat work"}'
    'json|{"by": {"someone@corp.io": 1}}'
    'sub|someone@corp.io'
    'leak|Zebulon'
    'json|{"fullName": "Jane Q Doe"}'
    'json|{"organization_name": "Acme Corp"}'
    'json|{"credentials": "abc"}'
    'json|{"sessionKey": "abc"}'
    'txt|see /users/jdoe/x'
  )
  local i=0 kind val dir
  for s in "${samples[@]}"; do
    i=$((i + 1)); kind="${s%%|*}"; val="${s#*|}"; dir="$tmp/case$i"
    cp -R "$tmp/clean" "$dir"
    case "$kind" in
      txt|leak) echo "$val" > "$dir/zz-plant.txt" ;;
      json) echo "$val" > "$dir/zz-plant.json" ;;
      sub) mkdir -p "$dir/nested"; echo "$val" > "$dir/nested/plant.txt" ;;
    esac
    local list=""; [ "$kind" = leak ] && { echo "$val" > "$tmp/leak$i"; list="$tmp/leak$i"; }
    if SB_FIXTURES_DIR="$dir" SB_CONTRACT="$tmp/orca.md" SB_LEAK_LIST="$list" "$self" secrets >/dev/null; then
      no "secrets missed a planted leak: $val"
    fi
  done
  SB_FIXTURES_DIR="$tmp/clean" SB_CONTRACT="$tmp/orca.md" SB_LEAK_LIST="$tmp/no-such-list" "$self" secrets >/dev/null 2>&1 \
    && no "secrets passed with an unreadable leak list"
  # redact.jq: a plus-address is replaced, and an org name equal to a vocabulary word only changes under name keys.
  local r
  r="$(echo '{"result": {"claude": {"accounts": [{"email": "Jane.Doe+work@Corp.io", "organizationName": "team"},
        {"email": "x@y.io", "organizationName": "x@y.io'"'"'s Organization"}]},
        "rateLimits": {"claude": {"planType": "team", "error": "signed in as jane.doe+work@corp.io"}}}}' \
       | jq -cs -f "$(dirname "$self")/redact.jq")"
  echo "$r" | grep -qi 'corp\.io' && no "redact.jq left a plus-address"
  echo "$r" | grep -q '"planType":"team"' || no "redact.jq rewrote a vocabulary word that equals an org name"
  echo "$r" | grep -q 'Organization' && no "redact.jq left an org name that contains an email"
}

case "${1:-}" in
  shape|secrets|contract|relations|selftest) "$1" ;;
  *) echo "usage: $0 <shape|secrets|contract|relations|selftest>"; exit 2 ;;
esac
[ "$fail" = 0 ] && echo "PASS: $1"
exit "$fail"
