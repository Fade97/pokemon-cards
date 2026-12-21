# 0017. Opt-in usage statistics with PostHog

Status: proposed (2026-11-30), prototype on #263. Release builds don't ship a token until Fabian decides.

## Context

The app had no analytics at all. The listing says "No account, no ads, no tracking", and #230 removed ML Kit's
telemetry instead of asking for consent. Play Console and Android vitals already cover installs, retention and
crashes. They can't show which features are used, how often a scan goes to Review or which languages matter. A
PostHog ID on the phone needs consent under § 25(1) TDDDG, and under 16 consent needs a parent (Art. 8 GDPR). A
planned F-Droid build would get the "Tracking" anti-feature for a non-optional SDK.

## Decision

- **Off by default, consent first.** Settings → Privacy → Share usage statistics opens a consent screen (version `stats-1`) with the
  16+ checkbox, as for contributions. `PostHogAndroid.setup` runs only after "I agree" (and at later app starts while
  the consent holds), so nothing is stored before consent. Both consent choices stay out of Android backups.
- **PostHog EU cloud** (`https://eu.i.posthog.com`), SDK `posthog-android` 4.3.4. The SDK now always requests remote
  configuration. Its dedicated HTTP client answers locally with an empty configuration and only forwards analytics
  posts to the configured host at `/i/v1/analytics/events`. Check the SDK-internal `httpClient` hook and this path
  on upgrades. The app owns the consent state (`persistOptOut = false`).
- **As little as possible:** `personProfiles = NEVER`, no default person properties, no session replay, autocapture,
  screen views, deep links, push, surveys, feature flags, remote config, error tracking or GeoIP. App lifecycle events
  stay on for retention. A `beforeSend` hook drops device name, carrier and network, user agent, time zone, screen
  size, app name/namespace and sideload flag. Model, Android version and locale stay.
- **Event allowlist in code** (`UsageEvent`): `card_added`, `scan_to_review`, `language_added`,
  `collection_created`. The only property is the card language, checked against a language-code pattern. No card
  IDs or collection content.
- **Withdrawal erases.** The switch off calls `optOut()` and `close()`, then deletes the SDK's preferences file
  and disk queues. `reset()` alone keeps PostHog's device ID.
- **No token, no switch.** `foilark.posthogToken` (Gradle property) sets `BuildConfig.POSTHOG_TOKEN`. Without it the
  build has no PostHog client, no Settings row and sends nothing.
- **PostHog project settings** (outside the code): discard client IP data, retention of at most 12 months, and a
  signed DPA.
- Consent and the PostHog ID are part of the user's own Android backup, as the contribution consent is. A restored
  phone continues with the same ID.

## Consequences

- The privacy policy has section 7 (EN/DE). The Data safety answers and the listing line change only once a release
  ships with a token (`docs/release/play-launch.md`).
- An F-Droid flavor (#19) builds without a token.
- Pro funnels can get events later. Each new event or property updates `UsageEvent`, the consent text (a new
  version) and section 7.

## Alternatives considered

No in-app analytics: Play Console, Android vitals and aggregate counters in the Worker (Workers Analytics Engine,
no ID on the phone, no consent needed). Self-hosted PostHog or Umami: less third-party exposure, but more
infrastructure to run. Always-on PostHog: needs consent anyway under § 25 TDDDG, so it isn't simpler.
