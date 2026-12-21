// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/*
 * Price contracts, from the public APIs of android `PriceRepository` and `PriceHistoryRepository`. The brief named
 * them `PriceSource` / `PriceHistorySource`; `PriceSource` is already the market enum (Kotlin `model.PriceSource`), so
 * the protocols keep their Kotlin names. Wire formats and batching are in `PriceJSON`, `PriceHistoryJSON` and
 * `PriceBatches`; implementations do HTTP, caching and retries.
 */

/// The result of `PriceRepository.refresh` (Kotlin `RefreshResult`).
public enum RefreshResult: Sendable, Hashable {
    /// `cards` got fresh prices; the rest were fresh enough already or unknown to the backend.
    case updated(cards: Int)
    /// The backend could not be reached (offline, not deployed, rate-limited too often). Cached prices stay.
    case failed(cards: Int, reason: String)
}

/// Last-known prices, cached so the collection is valued offline (#11). `refresh` asks the backend
/// (`POST /v1/prices`, batches from `PriceBatches`, ids filtered by `PriceHistorySelection.isBackendCardId`) only for
/// cards whose cache is older than the max age (12 h on Android): the backend imports once a night.
public protocol PriceRepository: Sendable {
    /// Every cached price, grouped by card id.
    func observeAll() -> AsyncStream<[String: [CachedPriceEntity]]>

    /// One card's cached prices.
    func observe(cardId: String) -> AsyncStream<[CachedPriceEntity]>

    /// One card's cached prices, read once.
    func cached(cardId: String) async throws -> [CachedPriceEntity]

    /// Refreshes stale cards; `force` ignores the cache age (the alert check). A 429 waits `Retry-After` and retries.
    /// Replaces all cached prices of a fetched card, so printings a market dropped don't linger.
    func refresh(cardIds: Set<String>, force: Bool) async -> RefreshResult
}

/// The result of `PriceHistoryRepository.refresh` (Kotlin `HistoryRefresh`).
public enum HistoryRefresh: Sendable, Hashable {
    /// `cards` got history for at least one month.
    case updated(cards: Int)
    /// No Pro token, or the backend refused it (401/403): nothing was asked, the cache stays.
    case notPro
    /// Offline or the backend failed; the cache stays.
    case failed(reason: String)
}

/// The Pro price history cache (#17, ADR 0012): one month per row (`PriceHistoryEntity`), fetched per set from
/// `GET /v1/history/{month}?sets=…` with the bearer token, at most 20 sets per request. Final months
/// (`PriceHistorySelection.isFinal`) are fetched once, the current one when older than the max age; months older than
/// `PriceHistorySelection.keepMonths` are dropped.
public protocol PriceHistoryRepository: Sendable {
    /// Today in UTC, the day the history's months are counted in.
    func today() -> LocalDate

    /// One card's history rows from `from` on.
    func observeCard(cardId: String, from: LocalDate) -> AsyncStream<[PriceHistoryEntity]>

    /// Every cached card's history rows from `from` on, grouped by card id.
    func observeAll(from: LocalDate) -> AsyncStream<[String: [PriceHistoryEntity]]>

    /// Fetches what is missing or stale for `cardIds` from `from` to today.
    func refresh(cardIds: Set<String>, from: LocalDate) async -> HistoryRefresh
}

/// The name the iOS brief used for the history contract.
public typealias PriceHistorySource = PriceHistoryRepository

/// Where price alerts live (Kotlin `PriceAlertStore`): on the phone the database; with #16 the backend's store.
public protocol PriceAlertStore: Sendable {
    func observeAll() -> AsyncStream<[PriceAlert]>
    func all() async throws -> [PriceAlert]
    func count() async throws -> Int
    func save(_ alert: PriceAlert) async throws
    func update(_ alerts: [PriceAlert]) async throws
    func delete(uuid: String) async throws
}
