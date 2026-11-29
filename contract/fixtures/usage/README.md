# Usage fixtures

Hand-written from the documented shapes (`docs/SPEC.md` §5, `docs/orca-learnings.md` §3), never recorded from the
real endpoint or a real Claude session. No tokens, emails or real ids. Rules: `contract/usage.md`.

| File | Shape | Used for |
|---|---|---|
| `endpoint.full.json` | endpoint 200: `used_percentage`, ISO `resets_at`, `limits[]` (one `weekly_scoped`, one other kind), `extra_usage` | U1, U3.2 |
| `endpoint.utilization-seconds.json` | `utilization`, epoch-second `resets_at`, `extra_usage: null` | U1 |
| `endpoint.millis.json` | epoch-millisecond `resets_at` | U1.2 |
| `endpoint.null-window.json` | `five_hour: null`, empty `limits` | U3.2 (one window unknown) |
| `endpoint.error-body.json` | an error object on a 200 | U3.2 → `unknown` |
| `endpoint.wrong-types.json` | `five_hour` as a string | U3.2 → `unknown` |
| `statusline-payload.json` | what Claude passes to a statusLine command (only the fields used here) **[verify S6]** | F5's wrapper input |
| `statusline-feed.json` | the feed file F5 writes and F3 reads; tests swap `configDir` for a temp path | U2 |

Times: `1764414000` = 2025-11-29T11:00:00Z, `1764752400` = 2025-12-03T09:00:00Z, `1764400000` = the tests' clock start.
