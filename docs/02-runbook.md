# Runbook

Procedures Claude Code follows. Never print tokens: pipe secrets through `jq 'keys'` or redact.

## R0 Repo setup (macOS)
```
switchboard/
  CLAUDE.md
  docs/        ← SPEC.md, 01-plan.md, 03-playbook.md, schema.md, log.md from this pack
  contract/    ← provider-behaviour.md, schema.sql, fixtures/
  mac/         ← Xcode project (Switchboard.xcodeproj)
  windows/     ← WinUI 3 solution (Phase 5)
  spikes/
```
```bash
P=../T-20261129-01-claude-account-switcher
mkdir -p switchboard/{docs,contract/fixtures,mac,windows,spikes} && cd switchboard
cp $P/results/CLAUDE.md . && cp $P/results/SPEC.md $P/results/DESIGN.md $P/01-plan.md $P/03-playbook.md $P/data/schema.md $P/data/orca-learnings.md $P/log.md docs/
brew install xcodegen swiftlint
# mac/project.yml (XcodeGen): app target, macOS 14, LSUIElement YES, hardened runtime, no sandbox
#   packages: GRDB.swift, KeyboardShortcuts (sindresorhus)
#   + target SwitchboardWidget (app-extension, WidgetKit, sandboxed) and framework SwitchboardShared
#   + App Group <TEAMID>.dev.tammai.switchboard on app and widget (needs a signing team, personal team works for dev)
cd mac && xcodegen generate
```
Verify: `xcodebuild -scheme Switchboard build` succeeds, the app shows only a menu bar icon, and Switchboard appears in the macOS widget gallery.

## R1 Backup before editing user config or Desktop data
```bash
B=~/Library/Application\ Support/Switchboard/backups/$(date +%Y%m%d-%H%M%S)
mkdir -p "$B" && chmod 700 "$B"
cp ~/.zshrc "$B/" 2>/dev/null; cp ~/.claude/settings.json "$B/claude-settings.json" 2>/dev/null
cp ~/Library/Application\ Support/Code/User/settings.json "$B/vscode-settings.json" 2>/dev/null
osascript -e 'tell application "Claude" to quit'; ditto ~/Library/Application\ Support/Claude "$B/desktop"
```
Claude Code credentials are never touched, so they need no backup.

## R2 Spike S1 — profile + Keychain naming (no secrets printed)
```bash
P=/tmp/sb-profile-test/home; mkdir -p "$P"
CLAUDE_CONFIG_DIR="$P" claude        # log in with a test account, then /exit
H=$(printf '%s' "$P" | shasum -a 256 | cut -c1-8)
security find-generic-password -s "Claude Code-credentials-$H" -a "$USER" -w | jq 'paths | map(tostring) | join(".")'
jq '.oauthAccount | keys' "$P/.claude.json"
```
Also try aliases (`realpath`, `~/…`) as in `orca-learnings.md` §2.

## R2b Spike S10 — Orca
```bash
orca account list --json | jq 'keys'          # shape only
orca account select --agent claude --account system
ls ~/Library/Application\ Support/ | grep -i orca; jq 'del(.authToken)' "<orcaUserData>/orca-runtime.json"
```

## R3 Spike S3 — usage endpoint
```bash
TOKEN=$(security find-generic-password -s "Claude Code-credentials" -a "$USER" -w | jq -r '.claudeAiOauth.accessToken')
curl -s https://api.anthropic.com/api/oauth/usage \
  -H "Authorization: Bearer $TOKEN" -H "anthropic-beta: oauth-2025-04-20" -H "User-Agent: claude-code/2.1.0" | jq 'keys'
unset TOKEN
```
Expect `five_hour` / `seven_day` objects with `utilization` and `resets_at`. Record the real shape.

## R4 Spike S4 — Desktop swap by hand
1. R1 backup. 2. `osascript -e 'tell application "Claude" to quit'` and wait for exit.
3. Copy the login items (Cookies, Local Storage, Session Storage, IndexedDB, WebStorage, login keys in `config.json`) to `snap-A`.
4. In Claude: sign in as B **without** Log out on A — use a clean profile folder instead. Snapshot to `snap-B`.
5. Restore `snap-A`, relaunch, confirm A is signed in. Repeat for B.

## R5 Build & test (macOS)
```bash
cd mac
swiftlint
xcodebuild test -scheme Switchboard -destination 'platform=macOS'   # tests use temp HOME + in-memory KeychainClient
xcodebuild -scheme Switchboard -configuration Release build
```
Windows (Phase 5): `dotnet test windows/Switchboard.Tests` then `dotnet publish` (MSIX).

## R6 Restore (undo integrations or a bad Desktop swap)
```bash
B=<backup folder>
cp "$B/.zshrc" ~/.zshrc; cp "$B/claude-settings.json" ~/.claude/settings.json
cp "$B/vscode-settings.json" ~/Library/Application\ Support/Code/User/settings.json
osascript -e 'tell application "Claude" to quit'; ditto "$B/desktop" ~/Library/Application\ Support/Claude
: > ~/.switchboard/active-claude-config-dir    # back to System default
```
The app exposes this as Settings › Integrations › Uninstall and Activity › Restore.
