# 0012. Price history from the snapshots, Pro gated by test tokens until billing

Status: accepted (2026-11-18), for #17; amended 2026-11-19 for #186, 2026-12-14 for #270 and 2026-12-20 for #300

## Context

Pro (ADR 0007) includes price history and portfolio charts. The nightly import keeps a full daily snapshot from day
one (ADR 0004, 0011), but a snapshot is several MB and the Worker must stay on the free plan. Collections stay on the
device (ADR 0006), so the server can't compute a user's portfolio. Sign-in and billing (#16) don't exist yet.

## Decision

- The importer derives **one history file per set and month** from the snapshots (`history/<set>/YYYY-MM.json`:
  cents per card, market, printing and day). The snapshots stay the source of truth; history files are rebuilt.
- The Worker serves them through `GET /v1/history/<month>?sets=…`, streaming up to 20 files into one answer without
  parsing them. The app caches what it needs per card and month and computes the portfolio on the device: today's
  copies valued with each day's prices.
- Pro is checked behind an **`Entitlements` interface** on both sides. Until #16 the backend accepts bearer tokens whose
  SHA-256 is in the `PRO_TEST_TOKENS` secret (none = nobody is Pro), and only debug builds can switch Pro on. #16
  replaces both implementations.
- Price alerts are a separate issue (#76): checked on the device they'd only be a soft gate, which needs a decision.
- **Free week-ago price (2026-11-19, #186):** the free price files (`current/<set>.json`) also carry each printing's
  price of 7 days ago (`weekAgo`, carried over from at most 3 days earlier), read from the same snapshots.
  Lists use this for weekly percentage changes. The comparison value is public for compatibility with existing clients.
- **Free card chart (2026-12-14, #270):** the current price response also includes a fixed seven-day
  window per printing and market. Use the existing snapshots and today's quote. The app caches the
  window separately from the monthly history, so a previous Pro session cannot extend the free chart.
  Single-card views start on 7D and use the public week even with a local Pro entitlement. A refused
  monthly request cannot block the week. Portfolio history still uses the protected monthly data.
  Scrubbing reveals daily prices. Longer ranges, changes in currency units, portfolio history
  and alerts remain Pro. External archives are candidates for a separate, provenance-checked backfill.

- **Development builds (2026-12-20, #300)** can test Pro without putting a bearer token in a shared APK.
  The build includes the available monthly importer files. Dev merges them with observed public weeks by
  card, market, printing and day. Only the Pro switch enables this path. Release excludes these assets and
  code. The protected API still requires a valid tester token.

## Alternatives considered

Client-side snapshots (history starts at install, gaps when the app isn't opened, lost with the phone); a per-card
API that parses the files (CPU grows with file size and the portfolio needs hundreds of calls); history rows in the
importer's SQLite (millions of rows a year, while the snapshots already hold the data).
