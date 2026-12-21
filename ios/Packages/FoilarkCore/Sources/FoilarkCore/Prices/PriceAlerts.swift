// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/*
 * Pro price alerts (#76, ADR 0013): port of android `data/alerts/PriceAlerts.kt` and the pure parts of
 * `PriceAlertRepository.kt`. Plain logic without storage or scheduling: the store is `PriceAlertStore` (Contracts),
 * the schedule is BGTaskScheduler on iOS. The rules are meant to move to the backend with sign-in and push (#16).
 */

/// One rule: a card's printing on one market, a direction and a threshold in that market's currency.
public struct PriceAlert: Sendable, Hashable {
    public var uuid: String
    public var cardId: String
    /// The print the user set it on, for the notification; the price is the same for every print language.
    public var cardLanguage: String
    public var source: PriceSource
    public var variant: PriceVariant
    public var direction: AlertDirection
    public var thresholdMinor: Int64
    public var currency: String
    public var createdAt: Instant
    public var triggeredAt: Instant?
    /// True while the alert may fire. A fired alert stays quiet until the price is back across the threshold.
    public var armed: Bool

    public init(
        uuid: String, cardId: String, cardLanguage: String, source: PriceSource, variant: PriceVariant,
        direction: AlertDirection, thresholdMinor: Int64, currency: String, createdAt: Instant,
        triggeredAt: Instant? = nil, armed: Bool = true
    ) {
        self.uuid = uuid
        self.cardId = cardId
        self.cardLanguage = cardLanguage
        self.source = source
        self.variant = variant
        self.direction = direction
        self.thresholdMinor = thresholdMinor
        self.currency = currency
        self.createdAt = createdAt
        self.triggeredAt = triggeredAt
        self.armed = armed
    }

    public var key: PriceKey { PriceKey(cardId: cardId, source: source, variant: variant) }

    /// Whether `amountMinor` is on the alert's side of the threshold (inclusive).
    public func isMet(_ amountMinor: Int64) -> Bool {
        switch direction {
        case .above: return amountMinor >= thresholdMinor
        case .below: return amountMinor <= thresholdMinor
        }
    }
}

extension PriceAlert {
    public init(_ entity: PriceAlertEntity) {
        self.init(uuid: entity.uuid, cardId: entity.cardId, cardLanguage: entity.cardLanguage, source: entity.source,
                  variant: entity.variant, direction: entity.direction, thresholdMinor: entity.thresholdMinor,
                  currency: entity.currency, createdAt: entity.createdAt, triggeredAt: entity.triggeredAt, armed: entity.armed)
    }

    public var entity: PriceAlertEntity {
        PriceAlertEntity(uuid: uuid, cardId: cardId, cardLanguage: cardLanguage, source: source, variant: variant,
                         direction: direction, thresholdMinor: thresholdMinor, currency: currency, createdAt: createdAt,
                         triggeredAt: triggeredAt, armed: armed)
    }

    /// A new armed alert as `PriceAlertRepository.create` makes it. Nil for a threshold that isn't positive.
    public static func new(
        cardId: String, cardLanguage: String, source: PriceSource, variant: PriceVariant, direction: AlertDirection,
        thresholdMinor: Int64, currency: String, now: Instant, uuid: String = newUUID()
    ) -> PriceAlert? {
        guard thresholdMinor > 0 else { return nil }
        return PriceAlert(uuid: uuid, cardId: cardId, cardLanguage: cardLanguage, source: source, variant: variant,
                          direction: direction, thresholdMinor: thresholdMinor, currency: currency, createdAt: now)
    }
}

/// The price an alert watches: one printing of one card on one market.
public struct PriceKey: Sendable, Hashable {
    public var cardId: String
    public var source: PriceSource
    public var variant: PriceVariant

    public init(cardId: String, source: PriceSource, variant: PriceVariant) {
        self.cardId = cardId
        self.source = source
        self.variant = variant
    }
}

/// A current headline price (Cardmarket trend, TCGplayer market) in minor units.
public struct MarketPrice: Sendable, Hashable {
    public var amountMinor: Int64
    public var currency: String

    public init(amountMinor: Int64, currency: String) {
        self.amountMinor = amountMinor
        self.currency = currency
    }

    /// The current prices of cached rows with a headline amount, as `CachedCurrentPrices` builds them.
    public static func of(_ rows: [CachedPriceEntity], cardIds: Set<String>) -> [PriceKey: MarketPrice] {
        var out: [PriceKey: MarketPrice] = [:]
        for row in rows where cardIds.contains(row.cardId) {
            guard let trend = row.trend else { continue }
            out[PriceKey(cardId: row.cardId, source: row.source, variant: row.variant)] = MarketPrice(amountMinor: trend, currency: row.currency)
        }
        return out
    }
}

/// An alert that fired in a check, with the price that made it fire.
public struct PriceAlertHit: Sendable, Hashable {
    public var alert: PriceAlert
    public var price: MarketPrice

    public init(alert: PriceAlert, price: MarketPrice) {
        self.alert = alert
        self.price = price
    }
}

public enum PriceAlertRules {
    /// The alert after seeing `price`, and whether it fires. It fires once when it is armed and the price is on its
    /// side of the threshold, then disarms; it re-arms (without firing) once the price is back on the other side. So
    /// a price hovering around the threshold notifies once per real crossing, not every day.
    ///
    /// No price, or a price in another currency than the threshold, changes nothing.
    public static func evaluate(_ alert: PriceAlert, price: MarketPrice?, now: Instant) -> (alert: PriceAlert, fired: Bool) {
        guard let price, price.currency == alert.currency else { return (alert, false) }
        let met = alert.isMet(price.amountMinor)
        var next = alert
        if alert.armed && met {
            next.armed = false
            next.triggeredAt = now
            return (next, true)
        }
        if !alert.armed && !met {
            next.armed = true
            return (next, false)
        }
        return (alert, false)
    }
}

public enum AlertCheckResult: Sendable, Hashable {
    /// Every alert was evaluated; `hits` fired and need a notification.
    case checked([PriceAlertHit])
    /// The prices could not be fetched; nothing changed, try again later.
    case pricesUnavailable
}

/// Notifications of fired alerts that the system has not accepted yet (iOS, review d5a). The check writes a hit here
/// before it stores the disarmed alert, and the worker removes it only once `UNUserNotificationCenter` took it, so a
/// crash, an expired background task or a refused notification never swallows a crossing. Hits are keyed by alert
/// uuid: a newer hit of the same alert replaces the older one, as the notification with that id does.
public protocol PendingAlertNotificationStore: Sendable {
    func pending() async throws -> [PriceAlertHit]
    /// Adds `hits`, replacing pending ones of the same alerts.
    func add(_ hits: [PriceAlertHit]) async throws
    func remove(uuids: Set<String>) async throws
}

/// The daily check: fetch the current prices of every alerted card once, evaluate each alert, store what changed.
public struct PriceAlertChecker: Sendable {
    let store: any PriceAlertStore
    /// Current prices for a check; nil when they could not be fetched (offline, backend down).
    let prices: @Sendable (Set<String>) async -> [PriceKey: MarketPrice]?
    let clock: @Sendable () -> Instant
    /// Where fired hits wait for delivery; nil keeps Android's fire-and-forget (`hits` are only returned).
    let outbox: (any PendingAlertNotificationStore)?

    public init(
        store: any PriceAlertStore,
        prices: @escaping @Sendable (Set<String>) async -> [PriceKey: MarketPrice]?,
        clock: @escaping @Sendable () -> Instant = { Instant.now() },
        outbox: (any PendingAlertNotificationStore)? = nil
    ) {
        self.store = store
        self.prices = prices
        self.clock = clock
        self.outbox = outbox
    }

    /// `.checked` carries this check's hits plus any still waiting in the outbox, oldest first.
    public func check() async throws -> AlertCheckResult {
        let waiting = try await outbox?.pending() ?? []
        let alerts = try await store.all()
        if alerts.isEmpty { return .checked(waiting) }
        guard let current = await prices(Set(alerts.map(\.cardId))) else { return .pricesUnavailable }
        try Task.checkCancellation()
        let now = clock()
        var changed: [PriceAlert] = []
        var hits: [PriceAlertHit] = []
        for alert in alerts {
            let price = current[alert.key]
            let (next, fired) = PriceAlertRules.evaluate(alert, price: price, now: now)
            if next != alert { changed.append(next) }
            if fired, let price { hits.append(PriceAlertHit(alert: next, price: price)) }
        }
        // Write-ahead: the notification is pending before its alert is disarmed. A crash in between leaves a pending
        // hit and an armed alert, which at worst notifies the same alert again under the same id.
        if !hits.isEmpty { try await outbox?.add(hits) }
        if !changed.isEmpty { try await store.update(changed) }
        return .checked(Self.merge(waiting, hits))
    }

    /// `waiting` then `fresh`, one hit per alert, the fresh one winning.
    static func merge(_ waiting: [PriceAlertHit], _ fresh: [PriceAlertHit]) -> [PriceAlertHit] {
        let freshIds = Set(fresh.map(\.alert.uuid))
        return waiting.filter { !freshIds.contains($0.alert.uuid) } + fresh
    }
}

/// An in-memory `PendingAlertNotificationStore`, for tests and previews.
public final class InMemoryPendingAlertNotifications: PendingAlertNotificationStore, @unchecked Sendable {
    private let lock = NSLock()
    private var hits: [PriceAlertHit]

    public init(_ hits: [PriceAlertHit] = []) { self.hits = hits }

    public func pending() async throws -> [PriceAlertHit] { lock.withLock { hits } }

    public func add(_ new: [PriceAlertHit]) async throws {
        lock.withLock { hits = PriceAlertChecker.merge(hits, new) }
    }

    public func remove(uuids: Set<String>) async throws {
        lock.withLock { hits.removeAll { uuids.contains($0.alert.uuid) } }
    }
}

public enum PriceAlertSchedule {
    /// The check runs from 07:00 Europe/Berlin; the import runs at 05:30 Berlin (backend/README.md) and takes well
    /// under an hour. A periodic job drifts by an hour when the clocks change, so the margin keeps a drifted run after
    /// the import.
    public static let checkHour = 7

    /// How long from `now` to the next 07:00 in Berlin, in seconds; always more than zero and at most a day.
    public static func secondsUntilNextCheck(_ now: Instant) -> Int64 {
        let nowSeconds = floorDiv(now.epochMilliseconds, 1000)
        var day = now.localDate(offsetSeconds: berlinOffsetSeconds(at: now))
        var next = berlinInstant(day, hour: checkHour)
        if next.epochMilliseconds <= now.epochMilliseconds {
            day = day.plus(days: 1)
            next = berlinInstant(day, hour: checkHour)
        }
        return floorDiv(next.epochMilliseconds, 1000) - nowSeconds
    }

    /// `secondsUntilNextCheck` as a `Duration`.
    public static func delayUntilNextCheck(_ now: Instant) -> Duration { .seconds(secondsUntilNextCheck(now)) }

    /// Europe/Berlin's UTC offset by the EU rule (CEST from the last Sunday of March 01:00 UTC to the last Sunday of
    /// October 01:00 UTC). Computed, not read from a tz database, so it is the same on Linux and Apple platforms.
    public static func berlinOffsetSeconds(at instant: Instant) -> Int {
        let year = instant.utcDate.year
        let start = lastSunday(year: year, month: 3).startOfDayUTC.plus(hours: 1)
        let end = lastSunday(year: year, month: 10).startOfDayUTC.plus(hours: 1)
        return instant >= start && instant < end ? 7200 : 3600
    }

    /// The instant of `hour`:00 Berlin local time on `day` (the hour is never inside a clock change for 07:00).
    static func berlinInstant(_ day: LocalDate, hour: Int) -> Instant {
        let guess = day.startOfDayUTC.plus(hours: Int64(hour))
        let offset = berlinOffsetSeconds(at: guess.minus(seconds: 3600))
        return guess.minus(seconds: Int64(offset))
    }

    private static func lastSunday(year: Int, month: Int) -> LocalDate {
        let last = LocalDate(year: year, month: month, day: LocalDate.lengthOfMonth(year: year, month: month))!
        // 1970-01-01 was a Thursday: weekday index 0 = Monday.
        let weekday = Int(floorMod(last.epochDay + 3, 7))
        return last.minus(days: Int64((weekday - 6 + 7) % 7))
    }
}
