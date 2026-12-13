// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// Last-known prices in the GRDB cache, so the collection is valued offline (#11): android `PriceRepository` (the
/// `PriceRepository` protocol of FoilarkCore is its contract).
///
/// `refresh` asks the backend only for cards whose cache is older than `maxAge`: the backend imports once a night, so
/// asking more often only spends the shared rate limit (120 requests a minute per IP). Refreshes run one at a time
/// (Kotlin `Mutex`; an `AsyncLock`, because an actor's methods interleave at every `await`). Offline, the cached
/// prices stay and the result is `.failed`.
final class GRDBPriceRepository: PriceRepository, Sendable {
    /// Android `maxAge`: the backend imports once a night.
    static let defaultMaxAgeSeconds: Int64 = 12 * 3600
    static let maxAttempts = 3

    private let database: AppDatabase
    private let api: any PriceApi
    private let clock: @Sendable () -> Instant
    private let maxAgeSeconds: Int64
    private let sleep: @Sendable (_ milliseconds: Int64) async -> Void
    private let lock = AsyncLock()
    /// Cards the backend doesn't know (no market product, or an id its pattern refuses); not asked again until the app
    /// restarts.
    private let unknown = PriceGuarded<Set<String>>([])

    init(
        database: AppDatabase,
        api: any PriceApi,
        clock: @escaping @Sendable () -> Instant = { Instant.now() },
        maxAgeSeconds: Int64 = GRDBPriceRepository.defaultMaxAgeSeconds,
        sleep: @escaping @Sendable (_ milliseconds: Int64) async -> Void = { await PriceHTTP.sleep(milliseconds: $0) }
    ) {
        self.database = database
        self.api = api
        self.clock = clock
        self.maxAgeSeconds = maxAgeSeconds
        self.sleep = sleep
    }

    /// The app's repository: the deployed backend, the real clock.
    static func makeDefault(database: AppDatabase, settings: AppSettingsStore? = nil) -> GRDBPriceRepository {
        GRDBPriceRepository(database: database, api: HTTPPriceApi())
    }

    // MARK: Observing

    func observeAll() -> AsyncStream<[String: [CachedPriceEntity]]> {
        database.observe { db in Dictionary(grouping: try CatalogDao(db).allPrices(), by: { $0.cardId }) }
    }

    func observe(cardId: String) -> AsyncStream<[CachedPriceEntity]> {
        database.observePrices(cardId: cardId)
    }

    /// The cached prices of one card, as they are now (no network).
    func cached(cardId: String) async throws -> [CachedPriceEntity] {
        try await database.read { try CatalogDao($0).prices(cardId) }
    }

    // MARK: Refreshing

    func refresh(cardIds: Set<String>, force: Bool) async -> RefreshResult {
        do {
            return try await lock.withLock { await self.refreshLocked(cardIds, force: force) }
        } catch {
            return .failed(cards: 0, reason: PriceHTTP.reason(error))
        }
    }

    private func refreshLocked(_ cardIds: Set<String>, force: Bool) async -> RefreshResult {
        // The backend rejects a whole batch with 400 if one id breaks its pattern, which would stop every later chunk
        // too. Such cards can't have prices there anyway, so they are treated as unknown.
        let sorted = cardIds.sorted()
        let invalid = sorted.filter { !PriceHistorySelection.isBackendCardId($0) }
        unknown.withValue { $0.formUnion(invalid) }
        let skipped = unknown.withValue { $0 }
        let ids = sorted.filter { PriceHistorySelection.isBackendCardId($0) && !skipped.contains($0) }
        let due: [String]
        do {
            due = force ? ids : try await stale(ids)
        } catch {
            return .failed(cards: 0, reason: PriceHTTP.reason(error))
        }
        var updated = 0
        for chunk in PriceBatches.of(due) {
            let batch: PriceBatch
            do {
                batch = try await PriceHTTP.withRetry(maxAttempts: Self.maxAttempts, sleep: sleep) { try await api.fetch(ids: chunk) }
            } catch {
                return .failed(cards: updated, reason: PriceHTTP.reason(error))
            }
            // A cancelled refresh commits nothing more (the contract has no throwing result to carry it).
            if Task.isCancelled { return .failed(cards: updated, reason: PriceHTTP.reason(CancellationError())) }
            // Replace, not upsert: a printing the market stopped pricing must not keep its old amount.
            let fetchedIds = Array(batch.prices.keys)
            let rows = batch.prices.values.flatMap { $0 }
            do {
                try await database.write { try CatalogDao($0).replacePrices(fetchedIds, rows) }
            } catch {
                return .failed(cards: updated, reason: PriceHTTP.reason(error))
            }
            unknown.withValue { $0.formUnion(batch.missing) }
            updated += batch.prices.count
        }
        return .updated(cards: updated)
    }

    /// The ids whose cache is missing or not newer than `maxAge`.
    private func stale(_ ids: [String]) async throws -> [String] {
        let cutoff = clock().minus(seconds: maxAgeSeconds)
        var fresh = Set<String>()
        // Chunked because SQLite before 3.32 allows only 999 bound parameters.
        for chunk in ids.chunked(500) {
            let ages = try await database.read { try CatalogDao($0).priceAges(chunk) }
            for age in ages where age.fetchedAt > cutoff { fresh.insert(age.cardId) }
        }
        return ids.filter { !fresh.contains($0) }
    }
}
