// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

// Port of android `data/prices/WeeklyPriceChange.kt`.

public enum PriceDirection: String, Sendable, Hashable, CaseIterable {
    case up = "UP"
    case down = "DOWN"
    case flat = "FLAT"

    public static func of(startMinor: Int64, endMinor: Int64) -> PriceDirection {
        endMinor > startMinor ? .up : endMinor < startMinor ? .down : .flat
    }
}

/// What a set row or copy row shows of the last week: Pro gets the amounts (`WeeklyChange`, from the history), free
/// users only the direction (`WeeklyDirection`, from the price files, #186). Both cover the same copies by the same rules.
public protocol WeeklyTrend: Sendable {
    var direction: PriceDirection { get }
    /// Copies priced at both ends of the week; the rest of `pricedCopies` are left out.
    var coveredCopies: Int { get }
    /// Copies with a current price in the list's market.
    var pricedCopies: Int { get }
}

extension WeeklyTrend {
    /// Some copies with a current price have no price a week ago and are left out of the change.
    public var partial: Bool { coveredCopies < pricedCopies }
}

/// How a price or a list's value moved over the last week (#173): `startMinor` on `start` against `endMinor` on `end`,
/// in one currency. Only copies priced at both ends are in it.
public struct WeeklyChange: WeeklyTrend, Hashable {
    public var startMinor: Int64
    public var endMinor: Int64
    public var currency: String
    public var start: LocalDate
    public var end: LocalDate
    public var coveredCopies: Int
    public var pricedCopies: Int

    public init(startMinor: Int64, endMinor: Int64, currency: String, start: LocalDate, end: LocalDate, coveredCopies: Int, pricedCopies: Int) {
        self.startMinor = startMinor
        self.endMinor = endMinor
        self.currency = currency
        self.start = start
        self.end = end
        self.coveredCopies = coveredCopies
        self.pricedCopies = pricedCopies
    }

    public var deltaMinor: Int64 { endMinor - startMinor }
    public var direction: PriceDirection { .of(startMinor: startMinor, endMinor: endMinor) }
}

/// The free weekly direction (#186, ADR 0010): only which way a price or a list's value moved in the last week, never
/// by how much. Amounts over time are Pro (`WeeklyChange`).
public struct WeeklyDirection: WeeklyTrend, Hashable {
    public var direction: PriceDirection
    public var coveredCopies: Int
    public var pricedCopies: Int

    public init(direction: PriceDirection, coveredCopies: Int, pricedCopies: Int) {
        self.direction = direction
        self.coveredCopies = coveredCopies
        self.pricedCopies = pricedCopies
    }
}

/// The weekly change of set rows and copy lists (#173), from the cached Pro price history (ADR 0012), and the free
/// weekly direction (#186) from the week-ago prices in the free price files. Nothing here invents a change.
///
/// The change runs from the newest history day back `days` days. A day the market skipped takes the last price before
/// it, but only within `maxGapDays`. History whose newest day is more than `maxGapDays` before today is stale.
/// Each copy is followed in the printing its current price comes from (`PriceSelection.quote`).
public enum WeeklyPriceChange {
    public static let days: Int64 = 7

    /// As `PriceFreshness.staleAfterSeconds`: the backend imports once a night, so three missed nights is the limit.
    public static let maxGapDays: Int64 = 3

    /// The share of a list's current value its covered copies must hold before the list shows a change.
    public static let minCoveredValue = 0.5

    /// The first day the history cache needs for a weekly change on `today`.
    public static func from(_ today: LocalDate) -> LocalDate { today.minus(days: days + maxGapDays) }

    /// The change of one card's price as `quote` shows it, per card, in the quote's market and printing. Nil when that
    /// printing has no price within `maxGapDays` of either end.
    public static func ofQuote(_ rows: [PriceHistoryEntity], quote: PriceQuote, today: LocalDate) -> WeeklyChange? {
        let points = series(rows, source: quote.source, variant: quote.variant)
        guard let end = points.last?.date, !end.isBefore(today.minus(days: maxGapDays)),
              let (startPrice, endPrice) = ends(points, end: end) else { return nil }
        return WeeklyChange(startMinor: startPrice, endMinor: endPrice, currency: quote.currency,
                            start: end.minus(days: days), end: end, coveredCopies: 1, pricedCopies: 1)
    }

    /// The change of `copies`' value in `source`'s currency: each copy with a current price, valued at both ends with
    /// its printing's history, times its quantity. Nil when no copy has a price at both ends, and when the copies that
    /// have one hold less than `minCoveredValue` of the list's current value.
    public static func ofCopies(
        _ copies: [OwnedCopyEntity], pricesByCard: [String: [CachedPriceEntity]], historyByCard: [String: [PriceHistoryEntity]],
        source: PriceSource, today: LocalDate
    ) -> WeeklyChange? {
        // Copies of the same card and printing share one series and one current price.
        struct Key: Hashable { let cardId: String, variant: PriceVariant }
        var order: [Key] = []
        var current: [Key: Int64] = [:]
        var quantity: [Key: Int] = [:]
        for copy in copies {
            guard let quote = PriceSelection.quote(pricesByCard[copy.cardId] ?? [], source: source, copy: copy) else { continue }
            let key = Key(cardId: copy.cardId, variant: quote.variant)
            if current[key] == nil {
                order.append(key)
                current[key] = quote.amountMinor
            }
            quantity[key] = (quantity[key] ?? 0).saturatingAdd(copy.quantity)
        }
        let groups = order.map { key in
            (points: series(historyByCard[key.cardId] ?? [], source: source, variant: key.variant), currentMinor: current[key]!, quantity: quantity[key]!)
        }
        let priced = groups.saturatingSum(\.quantity)
        let pricedValue = groups.reduce(Int64(0)) { $0.addingValue($1.currentMinor, times: $1.quantity) }
        guard let end = groups.compactMap({ $0.points.last?.date }).max(), !end.isBefore(today.minus(days: maxGapDays)) else { return nil }

        var startSum: Int64 = 0, endSum: Int64 = 0, coveredValue: Int64 = 0
        var covered = 0
        for group in groups {
            guard let (startPrice, endPrice) = ends(group.points, end: end) else { continue }
            startSum = startSum.addingValue(startPrice, times: group.quantity)
            endSum = endSum.addingValue(endPrice, times: group.quantity)
            covered = covered.saturatingAdd(group.quantity)
            coveredValue = coveredValue.addingValue(group.currentMinor, times: group.quantity)
        }
        if covered == 0 { return nil }
        if Double(coveredValue) < Double(pricedValue) * minCoveredValue { return nil }
        return WeeklyChange(startMinor: startSum, endMinor: endSum, currency: source.currency,
                            start: end.minus(days: days), end: end, coveredCopies: covered, pricedCopies: priced)
    }

    /// Free (#186): the direction of one card's price as `quote` shows it, from the week-ago price the price file
    /// carries for the quote's market and printing. Nil without one, or when the file's week ended more than
    /// `maxGapDays` before `today`.
    public static func directionOfQuote(_ prices: [CachedPriceEntity], quote: PriceQuote, today: LocalDate) -> WeeklyDirection? {
        guard let start = weekAgo(prices, source: quote.source, variant: quote.variant, today: today) else { return nil }
        return WeeklyDirection(direction: .of(startMinor: start, endMinor: quote.amountMinor), coveredCopies: 1, pricedCopies: 1)
    }

    /// Free (#186): the direction of `copies`' value in `source`'s currency, by the same rules as `ofCopies`, with the
    /// week-ago price from the price files instead of the Pro history.
    public static func directionOfCopies(
        _ copies: [OwnedCopyEntity], pricesByCard: [String: [CachedPriceEntity]], source: PriceSource, today: LocalDate
    ) -> WeeklyDirection? {
        var priced = 0, covered = 0
        var pricedValue: Int64 = 0, startSum: Int64 = 0, endSum: Int64 = 0
        for copy in copies {
            let prices = pricesByCard[copy.cardId] ?? []
            guard let quote = PriceSelection.quote(prices, source: source, copy: copy) else { continue }
            priced = priced.saturatingAdd(copy.quantity)
            pricedValue = pricedValue.addingValue(quote.amountMinor, times: copy.quantity)
            guard let start = weekAgo(prices, source: source, variant: quote.variant, today: today) else { continue }
            covered = covered.saturatingAdd(copy.quantity)
            startSum = startSum.addingValue(start, times: copy.quantity)
            endSum = endSum.addingValue(quote.amountMinor, times: copy.quantity)
        }
        if covered == 0 { return nil }
        if Double(endSum) < Double(pricedValue) * minCoveredValue { return nil }
        return WeeklyDirection(direction: .of(startMinor: startSum, endMinor: endSum), coveredCopies: covered, pricedCopies: priced)
    }

    /// The week-ago price of one printing from the cached price files. The week ends `days` after `weekAgoDate`; an end
    /// more than `maxGapDays` before `today` is stale.
    private static func weekAgo(_ prices: [CachedPriceEntity], source: PriceSource, variant: PriceVariant, today: LocalDate) -> Int64? {
        guard let row = prices.first(where: { $0.source == source && $0.variant == variant }), let date = row.weekAgoDate,
              !date.plus(days: days).isBefore(today.minus(days: maxGapDays)) else { return nil }
        return row.weekAgoMinor
    }

    /// One printing's daily prices in `source`, ascending; days without a price are left out.
    private static func series(_ rows: [PriceHistoryEntity], source: PriceSource, variant: PriceVariant) -> [PricePoint] {
        distinctSortedByDate(rows.filter { $0.source == source && $0.variant == variant }.flatMap(PriceHistoryCodec.points))
    }

    /// The prices on `end` and `days` before it, each the last known within `maxGapDays`; nil if either is missing.
    private static func ends(_ points: [PricePoint], end: LocalDate) -> (Int64, Int64)? {
        guard let endPrice = priceOn(points, end), let startPrice = priceOn(points, end.minus(days: days)) else { return nil }
        return (startPrice, endPrice)
    }

    private static func priceOn(_ points: [PricePoint], _ day: LocalDate) -> Int64? {
        guard let point = points.last(where: { !$0.date.isAfter(day) }), !point.date.isBefore(day.minus(days: maxGapDays)) else { return nil }
        return point.amountMinor
    }
}
