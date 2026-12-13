// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// A value that streams like a Room flow: the current value first, then every change, until the consumer stops.
/// The in-memory stores of previews, screenshot tests and view model tests are built from these.
final class PreviewSubject<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Value
    private var continuations: [UUID: AsyncStream<Value>.Continuation] = [:]

    init(_ value: Value) {
        current = value
    }

    var value: Value {
        lock.withLock { current }
    }

    func stream() -> AsyncStream<Value> {
        let (stream, continuation) = AsyncStream<Value>.makeStream()
        let id = UUID()
        lock.withLock {
            continuation.yield(current)
            continuations[id] = continuation
        }
        continuation.onTermination = { [weak self] _ in
            self?.lock.withLock { _ = self?.continuations.removeValue(forKey: id) }
        }
        return stream
    }

    func send(_ value: Value) {
        let targets = lock.withLock {
            current = value
            return Array(continuations.values)
        }
        for continuation in targets { continuation.yield(value) }
    }

    func update(_ change: (inout Value) -> Void) {
        let (value, targets) = lock.withLock {
            change(&current)
            return (current, Array(continuations.values))
        }
        for continuation in targets { continuation.yield(value) }
    }
}

/// Cached prices in memory. `refreshResult` is what every refresh answers; `refreshDelay` holds it back.
final class PreviewPriceRepository: PriceRepository, @unchecked Sendable {
    let prices: PreviewSubject<[String: [CachedPriceEntity]]>
    let refreshResult: RefreshResult
    let refreshDelay: Duration
    private let lock = NSLock()
    private var refreshedIds: [Set<String>] = []

    init(prices: [CachedPriceEntity] = [], refreshResult: RefreshResult = .updated(cards: 1), refreshDelay: Duration = .zero) {
        self.prices = PreviewSubject(Dictionary(grouping: prices, by: \.cardId))
        self.refreshResult = refreshResult
        self.refreshDelay = refreshDelay
    }

    /// The card ids of every refresh so far.
    var refreshes: [Set<String>] { lock.withLock { refreshedIds } }

    func observeAll() -> AsyncStream<[String: [CachedPriceEntity]]> { prices.stream() }

    func observe(cardId: String) -> AsyncStream<[CachedPriceEntity]> {
        let source = prices.stream()
        return AsyncStream { continuation in
            let task = Task {
                for await all in source { continuation.yield(all[cardId] ?? []) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func cached(cardId: String) async throws -> [CachedPriceEntity] { prices.value[cardId] ?? [] }

    func refresh(cardIds: Set<String>, force: Bool) async -> RefreshResult {
        lock.withLock { refreshedIds.append(cardIds) }
        if refreshDelay > .zero { try? await Task.sleep(for: refreshDelay) }
        return refreshResult
    }
}

/// Pro price history in memory; `today` is fixed so charts and tests are stable.
final class PreviewPriceHistoryRepository: PriceHistoryRepository, @unchecked Sendable {
    let rows: PreviewSubject<[String: [PriceHistoryEntity]]>
    let fixedToday: LocalDate
    let refreshResult: HistoryRefresh
    private let lock = NSLock()
    private var refreshedFrom: [LocalDate] = []

    init(rows: [PriceHistoryEntity] = [], today: LocalDate, refreshResult: HistoryRefresh = .updated(cards: 1)) {
        self.rows = PreviewSubject(Dictionary(grouping: rows, by: \.cardId))
        fixedToday = today
        self.refreshResult = refreshResult
    }

    /// The first day of every refresh so far.
    var refreshes: [LocalDate] { lock.withLock { refreshedFrom } }

    func today() -> LocalDate { fixedToday }

    func observeCard(cardId: String, from: LocalDate) -> AsyncStream<[PriceHistoryEntity]> {
        let source = rows.stream()
        return AsyncStream { continuation in
            let task = Task {
                for await all in source { continuation.yield(all[cardId] ?? []) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func observeAll(from: LocalDate) -> AsyncStream<[String: [PriceHistoryEntity]]> { rows.stream() }

    func refresh(cardIds: Set<String>, from: LocalDate) async -> HistoryRefresh {
        lock.withLock { refreshedFrom.append(from) }
        return refreshResult
    }
}

/// Price alerts in memory (the Room `PriceAlertStore`).
final class PreviewPriceAlertStore: PriceAlertStore, @unchecked Sendable {
    let alerts: PreviewSubject<[PriceAlert]>

    init(alerts: [PriceAlert] = []) {
        self.alerts = PreviewSubject(alerts)
    }

    func observeAll() -> AsyncStream<[PriceAlert]> { alerts.stream() }
    func all() async throws -> [PriceAlert] { alerts.value }
    func count() async throws -> Int { alerts.value.count }

    func save(_ alert: PriceAlert) async throws {
        alerts.update { list in
            list.removeAll { $0.uuid == alert.uuid }
            list.append(alert)
        }
    }

    func update(_ changed: [PriceAlert]) async throws {
        alerts.update { list in
            for alert in changed {
                if let index = list.firstIndex(where: { $0.uuid == alert.uuid }) { list[index] = alert }
            }
        }
    }

    func delete(uuid: String) async throws {
        alerts.update { $0.removeAll { $0.uuid == uuid } }
    }
}

/// Sample prices and history: Venusaur ex from 151, as in the Android screenshots.
enum PreviewPrices {
    /// Nov 17, 2026, the price date of the samples.
    static let today = LocalDate(year: 2026, month: 11, day: 17)!
    static let fetchedAt = today.startOfDayUTC.plus(hours: 6)

    /// TCGplayer's holo and normal market price, Cardmarket's trend, with the product ids for the links.
    static func prices(cardId: String) -> [CachedPriceEntity] {
        [
            CachedPriceEntity(cardId: cardId, source: .tcgplayer, variant: .holo, currency: "USD", trend: 96, low: 70, avg: 101,
                              priceDate: today.startOfDayUTC, fetchedAt: fetchedAt, productId: 517_045, weekAgoMinor: 88,
                              weekAgoDate: today.minus(days: 7)),
            CachedPriceEntity(cardId: cardId, source: .tcgplayer, variant: .normal, currency: "USD", trend: 41, low: 25, avg: 44,
                              priceDate: today.startOfDayUTC, fetchedAt: fetchedAt, productId: 517_045),
            CachedPriceEntity(cardId: cardId, source: .cardmarket, variant: .normal, currency: "EUR", trend: 279, low: 150, avg: 260,
                              priceDate: today.startOfDayUTC, fetchedAt: fetchedAt, productId: 739_322, weekAgoMinor: 301,
                              weekAgoDate: today.minus(days: 7)),
            CachedPriceEntity(cardId: cardId, source: .cardmarket, variant: .reverseHolo, currency: "EUR", trend: 415, low: 300, avg: 398,
                              priceDate: today.startOfDayUTC, fetchedAt: fetchedAt, productId: 739_322),
        ]
    }

    /// A year of daily prices for both markets and printings, ending at today's cached price: a slow rise, a few
    /// swings, a dip in the late summer, some day-to-day noise, and a few days the markets skipped.
    static func history(cardId: String, days: Int = 365) -> [PriceHistoryEntity] {
        func series(_ source: PriceSource, _ variant: PriceVariant, base: Double) -> [PriceHistoryEntity] {
            var byMonth: [YearMonth: [(LocalDate, Int64?)]] = [:]
            for back in stride(from: days, through: 0, by: -1) {
                let day = today.minus(days: Int64(back))
                let t = Double(back) / Double(days)
                // 1 today; older days drift lower, with swings and a dip about 100 days ago.
                let dip = back > 85 && back < 125 ? 0.22 * sin(Double(back - 85) / 40 * .pi) : 0
                let noise = sin(Double(back) * 1.7) * 0.025 + sin(Double(back) * 0.61) * 0.02
                let factor = 1 - 0.3 * t + 0.12 * sin(t * .pi * 5) - dip + (back == 0 ? 0 : noise)
                let skipped = back % 23 == 5
                byMonth[day.yearMonth, default: []].append((day, skipped ? nil : Int64((base * factor).rounded())))
            }
            return byMonth.keys.sorted().map { month in
                PriceHistoryCodec.entity(cardId: cardId, source: source, variant: variant, month: month, points: byMonth[month]!)
            }
        }
        return series(.tcgplayer, .holo, base: 96) + series(.tcgplayer, .normal, base: 41)
            + series(.cardmarket, .normal, base: 279) + series(.cardmarket, .reverseHolo, base: 415)
    }

    /// One alert that fired once and is armed again.
    static func alerts(cardId: String, language: String) -> [PriceAlert] {
        [
            PriceAlert(uuid: "alert-1", cardId: cardId, cardLanguage: language, source: .tcgplayer, variant: .holo, direction: .above,
                       thresholdMinor: 150, currency: "USD", createdAt: today.minus(days: 40).startOfDayUTC,
                       triggeredAt: today.minus(days: 12).startOfDayUTC.plus(hours: 7), armed: true),
            PriceAlert(uuid: "alert-2", cardId: cardId, cardLanguage: language, source: .cardmarket, variant: .normal, direction: .below,
                       thresholdMinor: 200, currency: "EUR", createdAt: today.minus(days: 3).startOfDayUTC),
        ]
    }
}
