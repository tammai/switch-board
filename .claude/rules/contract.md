---
paths:
  - "contract/**/*"
---

# Contract rules

- A behaviour change lands here before or with the code that implements it; mac is the reference implementation.
- Fixtures hold shapes only: no real tokens, emails or account ids. Redact before recording.
- `schema.sql` is the SQLite DDL both apps use; it holds no secrets (see `docs/schema.md`).
- `orca.md` records only what was observed from Orca's CLI or RPC, with the Orca version it was seen on.
