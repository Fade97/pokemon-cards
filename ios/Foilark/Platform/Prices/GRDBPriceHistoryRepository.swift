// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

/// Pro price history (#17), cached in GRDB per card and month: android `PriceHistoryRepository` (the
/// `PriceHistoryRepository` protocol of FoilarkCore is its contract). The backend's files are per set and month, so a
/// refresh asks for every month of the range once per 20 sets, and keeps only the cards it was asked about.
///
/// Past months are final a few days after the backend's rebuild window (`PriceHistorySelection.isFinal`) and are
/// fetched once; the current month again when older than `maxAge` (the backend adds a day each night).
///
/// Gated by `Entitlements` (ADR 0012): without a token nothing is asked (`.notPro`); the backend enforces Pro on every
/// request and answers 401/403 for a token without it, which is `.notPro` too.
final class GRDBPriceHistoryRepository: PriceHistoryRepository, Sendable {
    static let defaultMaxAgeSeconds: Int64 = 12 * 3600
    static let maxAttempts = 3

    private let database: AppDatabase
    private let api: any PriceHistoryApi
    private let entitlements: any Entitlements
    private let clock: @Sendable () -> Instant
    private let maxAgeSeconds: Int64
    private let sleep: @Sendable (_ milliseconds: Int64) async -> Void
    private let lock = AsyncLock()

    init(
        database: AppDatabase,
        api: any PriceHistoryApi,
        entitlements: any Entitlements,
        clock: @escaping @Sendable () -> Instant = { Instant.now() },
        maxAgeSeconds: Int64 = GRDBPriceHistoryRepository.defaultMaxAgeSeconds,
        sleep: @escaping @Sendable (_ milliseconds: Int64) async -> Void = { await PriceHTTP.sleep(milliseconds: $0) }
    ) {
        self.database = database
        self.api = api
        self.entitlements = entitlements
        self.clock = clock
        self.maxAgeSeconds = maxAgeSeconds
        self.sleep = sleep
    }

    /// The app's repository: the deployed backend, the real clock. `entitlements` is `Entitlements.makeDefault`'s.
    static func makeDefault(database: AppDatabase, settings: AppSettingsStore? = nil, entitlements: any Entitlements) -> GRDBPriceHistoryRepository {
        GRDBPriceHistoryRepository(database: database, api: HTTPPriceHistoryApi(), entitlements: entitlements)
    }

    // MARK: Observing

    func today() -> LocalDate { clock().utcDate }

    func observeCard(cardId: String, from: LocalDate) -> AsyncStream<[PriceHistoryEntity]> {
        database.observePriceHistory(cardId: cardId, fromMonth: from.yearMonth.description)
    }

    func observeAll(from: LocalDate) -> AsyncStream<[String: [PriceHistoryEntity]]> {
        let month = from.yearMonth.description
        return database.observe { db in Dictionary(grouping: try PriceHistoryDao(db).allHistory(fromMonth: month), by: { $0.cardId }) }
    }

    /// The portfolio chart (#17): today's copies valued with each day's price from the cache, in one consistent
    /// snapshot of copies and history (Android `CollectionsViewModels`: `PriceHistorySelection.portfolio`).
    func observePortfolio(from: LocalDate, source: PriceSource) -> AsyncStream<[PortfolioPoint]> {
        let month = from.yearMonth.description
        return database.observe { db in
            let copies = try CopyDao(db).allCopies().map { $0.copy }
            let rows = try PriceHistoryDao(db).allHistory(fromMonth: month)
            return PriceHistorySelection.portfolio(copies, historyByCard: Dictionary(grouping: rows, by: { $0.cardId }), source: source, from: from)
        }
    }

    // MARK: Refreshing

    func refresh(cardIds: Set<String>, from: LocalDate) async -> HistoryRefresh {
        do {
            return try await lock.withLock { await self.refreshLocked(cardIds, from: from) }
        } catch {
            return .failed(reason: PriceHTTP.reason(error))
        }
    }

    private func refreshLocked(_ cardIds: Set<String>, from: LocalDate) async -> HistoryRefresh {
        guard let token = entitlements.token() else { return .notPro }
        let now = clock()
        let current = today().yearMonth
        var months: [YearMonth] = []
        var cursor = from.yearMonth
        while cursor <= current {
            months.append(cursor)
            cursor = cursor.plus(months: 1)
        }
        let ids = cardIds.sorted().filter(PriceHistorySelection.isBackendCardId)
        guard !ids.isEmpty, let first = months.first else { return .updated(cards: 0) }
        let fetched: [String: Instant]
        do {
            let rows = try await database.read { try PriceHistoryDao($0).fetchesSince(first.description) }
            fetched = Dictionary(rows.map { ("\($0.cardId)|\($0.month)", $0.fetchedAt) }, uniquingKeysWith: { $1 })
        } catch {
            return .failed(reason: PriceHTTP.reason(error))
        }

        var updated = 0
        for month in months {
            let due = ids.filter { isDue(month, fetchedAt: fetched["\($0)|\(month)"], now: now) }
            for chunk in Self.bySet(due).chunked(PriceHistoryLimits.maxSets) {
                let result: [String: HistoryMonth]
                do {
                    result = try await PriceHTTP.withRetry(maxAttempts: Self.maxAttempts, sleep: sleep) {
                        try await api.fetchMonth(month, sets: chunk.map { $0.set }, token: token)
                    }
                } catch PriceAPIError.proRequired {
                    return .notPro
                } catch {
                    return .failed(reason: PriceHTTP.reason(error))
                }
                if Task.isCancelled { return .failed(reason: PriceHTTP.reason(CancellationError())) }
                let cards = chunk.flatMap { $0.cards }
                let rows = chunk.flatMap { group in group.cards.flatMap { result[group.set]?.cards[$0] ?? [] } }
                do {
                    try await database.write { try PriceHistoryDao($0).replaceMonth(month.description, cardIds: cards, rows: rows, fetchedAt: now) }
                } catch {
                    return .failed(reason: PriceHTTP.reason(error))
                }
                updated += cards.count
            }
        }
        // A year is the longest range; one more month keeps the start of a year-long chart.
        let keepFrom = current.minus(months: PriceHistorySelection.keepMonths).description
        do {
            try await database.write { try PriceHistoryDao($0).pruneBefore(keepFrom) }
        } catch {
            return .failed(reason: PriceHTTP.reason(error))
        }
        return .updated(cards: updated)
    }

    private func isDue(_ month: YearMonth, fetchedAt: Instant?, now: Instant) -> Bool {
        guard let fetchedAt else { return true }
        if PriceHistorySelection.isFinal(month, fetchedAt: fetchedAt) { return false }
        return fetchedAt < now.minus(seconds: maxAgeSeconds)
    }

    /// The cards grouped by their set file, in order of first appearance (Kotlin `groupBy`).
    static func bySet(_ ids: [String]) -> [(set: String, cards: [String])] {
        var order: [String] = []
        var groups: [String: [String]] = [:]
        for id in ids {
            let set = PriceShards.of(id)
            if groups[set] == nil { order.append(set) }
            groups[set, default: []].append(id)
        }
        return order.map { ($0, groups[$0]!) }
    }
}
