# Usage (contract)

Numbered, testable rules for usage figures, both apps. Source: `docs/SPEC.md` §5, `docs/03-playbook.md` "Usage",
`docs/schema.md` UsageSnapshot, `docs/orca-learnings.md` §3. mac is the reference implementation (F3). Fixtures:
`contract/fixtures/usage/` (hand-written from the documented shapes, never recorded). **[verify Sn]** marks what a
held spike must confirm; code behind it fails safe (unknown shape → `unknown`, never a guessed number).

## U1 Figures
- **U1.1** A window's figure is `used_percentage`, else `utilization`, both on a 0–100 scale. A figure that is not a
  finite number in 0…100, or is a boolean, makes that window unknown (`null`), never 0. **[verify S3]** →
  `Usage/UsageWindowTests`
- **U1.2** `resets_at`: a number above 1e10 is epoch milliseconds, any other number epoch seconds; a string is ISO 8601
  with or without fractional seconds; anything else means no reset time. → `Usage/UsageWindowTests`

## U2 statusLine feed file (written by F5's statusLine wrapper, read by F3)
- **U2.1** Path: `~/.switchboard/usage/<key>.json`, one rule for the writer (I3.4) and the reader, owned by
  `StatusLineFeed.feedFile`: `<key>` = the first 16 lowercase hex characters of sha256 over the UTF-8 bytes of the
  config dir exactly as Claude ran with it, trailing slashes removed and nothing else normalised (no NFC, no
  `.`/`..` resolution: `/bin/sh` can only hash the bytes it got). System default uses `<home>/.claude`. The reader
  computes the key from the account's config dir in its standardised spelling (no trailing slash, no `.`/`..`), the
  spelling `Pointer.write` gives Claude and the one stored for Orca homes. **[verify S6]**
  → `Usage/StatusLineFeedTests` › StatusLineFeedKeyTests, `Wiring/StatusLineEndToEndTests`
- **U2.2** Content, one JSON object, written atomically, at most every 15 s:
  `{"version": 1, "configDir": "<the path hashed>", "writtenAt": <epoch seconds>, "rate_limits": <Claude's statusLine
  rate_limits object, copied verbatim>}` (`statusline-feed.json`; Claude's payload: `statusline-payload.json`).
  `rate_limits` holds `five_hour` and `seven_day` windows (U1). **[verify S6]**
- **U2.3** The reader looks the key up for the config dir's stored text when the caller has it (what `Pointer.write`
  or Orca gave Claude; a file URL can't carry text that mixes Unicode forms), then for the standardised path in its
  own, NFC and NFD forms (Foundation file URLs give decomposed text, Orca and `$HOME` give theirs as is). It reads
  every candidate and uses the fresh reading with the newest `writtenAt`; with none fresh, the first `unknown` one;
  with no file at any candidate, nothing. It ignores a file whose `configDir` (standardised, NFC) differs from the
  account's. A file that is not such an object, has another `version`, lacks a numeric `writtenAt`, has `writtenAt`
  more than 5 min in the future, or has no window with a valid figure yields `unknown`; so does anything at the path
  that isn't a regular file of at most 64 KB (a pipe is never opened). `fetchedAt` = `writtenAt`.
  → `Usage/StatusLineFeedTests`, `Wiring/ReviewR1Tests` › FeedCandidateTests

## U3 Endpoint (fallback)
- **U3.1** `GET https://api.anthropic.com/api/oauth/usage`, headers `Authorization: Bearer <token>`,
  `anthropic-beta: oauth-2025-04-20`, `User-Agent: claude-code/<version>`, 10 s timeout. Only with a token whose
  expiry is known and in the future; otherwise no request and the reading is `unknown`. The token is never refreshed,
  stored or logged. **[verify S3]** → `Usage/EndpointPollerTests`
- **U3.2** Response: top-level object; `five_hour`, `seven_day`: window or `null`; `limits[]` entries with
  `kind: "weekly_scoped"` give a model-scoped weekly limit named by `scope.model.display_name`, figure and reset on the
  entry (other kinds ignored); `extra_usage`: object, kept as JSON text. A known key with the wrong type, a non-object
  body, or no valid figure anywhere → `unknown` with no figures. **[verify S3]** → `Usage/EndpointUsageParserTests`
- **U3.3** At most one request per account per poll interval. 429 → no request until `Retry-After` (seconds or HTTP
  date, honoured up to 24 hours) has passed, else back off 1, 2, 4, 8, 16, 30, 30 … minutes per successive 429; the
  reading is `rate_limited` and keeps the last good figures with their own `fetchedAt`. A 200 resets the back-off.
  401 → `auth_error`, no refresh. A redirect is never followed (F1's `URLSessionHTTPClient` refuses every redirect
  and passes a caller's delegate only the task metrics, nothing that could move a request or change what it trusts;
  the poller's per-proxy client is one of those); a 3xx, any other status or a transport error → `unknown`. A token
  that isn't printable ASCII is not sent. A reading's `raw` text is the redacted payload, or none when it is over
  16 KB. → `Usage/EndpointPollerTests`, `Usage/UsageReviewFixTests`
- **U3.4** Proxy: the first of `env.HTTPS_PROXY`, `env.https_proxy`, `env.HTTP_PROXY`, `env.http_proxy` in the
  profile's `settings.json` that is an http/https URL with a host; a missing or invalid file or value → direct.
  → `Usage/EndpointPollerTests` › EndpointProxyTests

## U4 Source order and age
- **U4.1** Sources in order: Orca (F4) → statusLine feed → endpoint → Claude Desktop token (**[verify S5]**, a stub
  that yields nothing until then). The first fresh reading wins and later sources are not asked; with none fresh,
  the highest-priority reading is used. Each reading carries its source. → `Usage/UsageSourceChainTests`,
  `Wiring/UsageWiringTests` › UsageFullSourceOrderTests
  - The Orca source (`OrcaUsageProvider`) answers with the account's newest stored Orca reading (B5.4); only
    `OrcaSync`, inside `CodeProvider`'s queue, reads Orca (K1.6). → `Wiring/UsageWiringTests` › OrcaUsageProviderTests
  - The endpoint's token (`KeychainUsageTokenProvider`) is read, never written, from Claude Code's own item: the
    default item `Claude Code-credentials` for System default, else the profile's item found by P4.4 (every alias,
    never the default item). A Keychain error or an item that isn't Claude's credentials JSON
    (`claudeAiOauth.accessToken`, `expiresAt` in ms) gives no token, so no request (U3.1). **[verify S1, S3]**
    → `Wiring/UsageWiringTests` › KeychainUsageTokenProviderTests
    Built with a clock, it remembers a read that gave no token, per account and config dir, until the target's poll
    interval has passed, and asks the Keychain again only then; a token that was found is never kept.
    → `App/AppUsageTests` › NoTokenCacheTests
- **U4.2** Poll interval = `endpointPollActiveMin` while the account has running sessions, else
  `endpointPollInactiveMin`, at least 1 minute. A reading older than 2 intervals is `stale` (exactly 2 is still
  fresh). → `Usage/UsageSourceChainTests` › UsageStalenessTests
- **U4.3** A new reading is stored once per account and source: the same status and `fetchedAt` (within 1 ms, the
  store's precision) again is not stored, nor is a reading with no figures that repeats the last one's status; after
  a restart each source's newest stored row of the last 8 days counts as its last stored. An Orca reading is never
  stored by the usage monitor: `OrcaSync` stored it (B5.4). → `Usage/UsageMonitorTests`, `Usage/UsageReviewFixTests`,
  `Wiring/UsageWiringTests` › OrcaUsageProviderTests

- **U4.4** The endpoint source reads Claude Code's Keychain token, so it is opt-in: setting `usage_endpoint`
  (default off, Settings › Usage "Poll the usage endpoint"). While it is off the app's chain skips the endpoint, so no
  Keychain secret is read and no request is sent; the other sources run as before. → `App/AppUsageTests` ›
  EndpointOptInTests, `App/LaunchSafetyTests`

## U5 Threshold events
- **U5.1** Per account and window (5-hour, 7-day), a fresh figure rising to or past a threshold of
  `notifyThresholds` (default 80, 95) above the last level reached fires one event for the highest threshold reached;
  staying at or above fires nothing; falling below lowers the level (re-arms); stale and unknown readings never fire.
  The first reading counts from zero. → `Usage/UsageThresholdTests`
- **U5.2** The event names the other account with the lowest fresh usage (the higher of its known windows; ties by
  account id) when that is lower than the crossing figure; else none. → `Usage/UsageThresholdTests`
