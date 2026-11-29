# Learnings from Orca's source (stablyai/orca @ 2979237b, 2026-11-29, MIT)

Read from the cloned repo; paths are relative to `src/`. Treat internal APIs as subject to change; the CLI is the documented surface.

## 1. Switching model: profile routing, not a global swap
- Each managed Claude account gets its **own `CLAUDE_CONFIG_DIR`**: `<userData>/claude-profiles/<accountId>/home` (`main/claude-accounts/profiles/claude-profile-paths.ts`).
- **"System default"** = the user's own `~/.claude` login, never modified. Selecting `system` routes back to it.
- A selection applies to **agents launched after it**; Orca injects `CLAUDE_CONFIG_DIR` into its terminals and marks it with `ORCA_CLAUDE_INJECTED_CONFIG_DIR` / keeps the user's own value in `ORCA_CLAUDE_USER_CONFIG_DIR` (`shared/agent-accounts/claude/claude-profile-routing.ts`).
- Existing shells follow switches through a **`claude` shell function that re-reads a pointer file on every launch** (`ORCA_CLAUDE_PROFILE_POINTER`). No shell restart needed.
- Shared setup: profile folders **symlink the user's Claude directories** (skills, settings, etc.) and never overwrite anything user-owned (`…/profiles/setup/claude-profile-sharing.ts`: returns `user-owned` instead of replacing).
- Consequence: Orca never writes Claude's default Keychain item, so there's no token write-back race and no backup/restore of credentials is needed for switching.

## 2. Keychain details (macOS)
- Default item: service `Claude Code-credentials`. Custom config dir: `Claude Code-credentials-<sha256(NFC(configDir)).hex[0..8]>` (`main/claude-accounts/runtime-auth/keychain.ts`).
- Keychain account = `$USER` if it matches `^[a-zA-Z0-9._-]+$`, else `claude-code-user` (Claude 2.1+ behaviour, e.g. SSO emails as usernames).
- Look up **aliases**: the literal path, its `realpath`, and spellings `~/…`, `$HOME/…`, with and without trailing slash — Claude may have hashed any of them.
- A managed profile **never falls back** to the default item (would read another login).
- Windows/Linux: `.credentials.json` inside the config dir.
- Credentials JSON: `claudeAiOauth.{accessToken, refreshToken, expiresAt, refreshTokenExpiresAt, subscriptionType, rateLimitTier}`; plan = `subscriptionType`, refined by tier (`default_claude_max_20x` → `max_20x`).
- **Orca never refreshes Claude tokens itself** — Claude Code does that when it runs. Stored `expiresAt` never decides validity alone.

## 3. Usage
- Endpoint `GET https://api.anthropic.com/api/oauth/usage`, headers `Authorization: Bearer`, `anthropic-beta: oauth-2025-04-20`, `User-Agent: claude-code/2.1.0`, 10 s timeout (`main/rate-limits/providers/claude/claude-oauth-usage-request.ts`).
- Response: `five_hour`, `seven_day` (`{used_percentage | utilization, resets_at}`), model-scoped weekly in `limits[]` (`kind: "weekly_scoped"`, `scope.model.display_name`), legacy per-model keys, `extra_usage`, `spend`.
- `resets_at` may be epoch seconds, epoch ms or ISO — normalise (`> 1e10` ⇒ ms).
- Honour the account's `settings.json` proxy; fall back to the app route if it fails (skip a dead proxy for 5 min).
- **Polling the endpoint gets 429s.** Orca's main feed is Claude Code's **statusLine `rate_limits`** (Claude ≥ 2.1.80), reported per `CLAUDE_CONFIG_DIR`, posted at most every 15 s (`shared/agent-usage/rate-limits/claude-statusline-rate-limits.ts`). Endpoint polling is the fallback.

## 4. Running sessions on switch
- Three choices: **`ask` | `restart` | `keep`** (`shared/rpc-contract/accounts/accounts-params.ts`).
- Restarts happen between turns ("a restart stops a turn mid-work: only an explicit choice does that"), resume the same conversation, skip Agent Teams sessions and remote/WSL terminals, and re-restart if another switch lands mid-restart (`main/runtime/session-lifecycle/projection/claude-running-pane-account-move.ts`).
- Session identity and idle state come from **Claude Code hooks** (`SessionStart`, `UserPromptSubmit`, `Stop`, `SessionEnd`, …), not from guessing.

## 5. Orca as an integration target
- Documented CLI (`docs/site/content/docs/cli/reference.mdx`): `orca account list [--json]` (JSON includes usage, refreshes stale windows), `orca account select --agent claude --account <id|email|label|system>`, `orca account rm`, `orca account add`.
- Local RPC: Unix socket (named pipe on Windows), NDJSON, mode 0600, endpoint + `authToken` in `<userData>/orca-runtime.json`. Methods include `accounts.list`, `accounts.selectClaude` (`runningSessions: ask|restart|keep`), and streaming `accounts.subscribe`. Internal, so use behind a version check with CLI fallback.
