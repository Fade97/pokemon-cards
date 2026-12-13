// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

// Port of android `data/prices/PriceHistory.kt` and the pure rule of `PriceHistoryRepository.isFinal`.

/// One day's price.
public struct PricePoint: Sendable, Hashable {
    public var date: LocalDate
    public var amountMinor: Int64

    public init(date: LocalDate, amountMinor: Int64) {
        self.date = date
        self.amountMinor = amountMinor
    }
}

/// One day of the portfolio chart: today's copies valued with that day's prices.
public struct PortfolioPoint: Sendable, Hashable {
    public var date: LocalDate
    public var valueMinor: Int64
    public var pricedCopies: Int

    public init(date: LocalDate, valueMinor: Int64, pricedCopies: Int) {
        self.date = date
        self.valueMinor = valueMinor
        self.pricedCopies = pricedCopies
    }
}

/// The chart ranges. A year is the most the app keeps.
public enum HistoryRange: String, Sendable, Hashable, CaseIterable {
    case month = "MONTH"
    case quarter = "QUARTER"
    case year = "YEAR"

    public var days: Int64 {
        switch self {
        case .month: return 30
        case .quarter: return 90
        case .year: return 365
        }
    }

    public func from(_ today: LocalDate) -> LocalDate { today.minus(days: days) }
}

/// The backend's history and price files are per set; this is its `shardOf` (backend/src/price-data.ts), kept identical.
public enum PriceShards {
    public static func of(_ cardId: String) -> String {
        guard let cut = cardId.lastIndex(of: "-"), cut > cardId.startIndex else { return "_misc" }
        let set = String(cardId[..<cut])
        return (!set.isEmpty && !set.hasPrefix(".")) ? set : "_misc"
    }
}

/// Packs a month's series into `PriceHistoryEntity`'s two text columns and back.
public enum PriceHistoryCodec {
    public static func entity(
        cardId: String, source: PriceSource, variant: PriceVariant, month: YearMonth, points: [(LocalDate, Int64?)]
    ) -> PriceHistoryEntity {
        PriceHistoryEntity(
            cardId: cardId,
            source: source,
            variant: variant,
            month: month.description,
            days: points.map { String($0.0.day) }.joined(separator: ","),
            amounts: points.map { $0.1.map(String.init) ?? "" }.joined(separator: ",")
        )
    }

    /// The days with a price; days without one are left out. A malformed row decodes to nothing.
    public static func points(_ row: PriceHistoryEntity) -> [PricePoint] {
        guard let month = YearMonth.parse(row.month), !row.days.isEmpty else { return [] }
        let days = row.days.split(separator: ",", omittingEmptySubsequences: false)
        let amounts = row.amounts.split(separator: ",", omittingEmptySubsequences: false)
        guard days.count == amounts.count else { return [] }
        return days.indices.compactMap { i in
            guard let day = Int(days[i]), (1...month.lengthOfMonth).contains(day), let amount = Int64(amounts[i]) else { return nil }
            return PricePoint(date: month.atDay(day)!, amountMinor: amount)
        }
    }
}

/// History counterpart of `PriceSelection`: the same printings value a copy on every day.
public enum PriceHistorySelection {
    /// Daily price of a printing in `source`, from `PriceVariant.candidates` like the current price: the series of the
    /// first candidate with any price in `rows`. One printing for the whole series, so a day the market skipped shows
    /// as a gap instead of the fallback printing's price. Ascending by date.
    public static func series(_ rows: [PriceHistoryEntity], source: PriceSource, finish: Finish, edition: Edition) -> [PricePoint] {
        let bySource = rows.filter { $0.source == source }
        for variant in PriceVariant.candidates(source, finish, edition) {
            let points = bySource.filter { $0.variant == variant }.flatMap(PriceHistoryCodec.points)
            if !points.isEmpty { return distinctSortedByDate(points) }
        }
        return []
    }

    /// Value of `copies` on each day from `from` on, in `source`'s currency: today's holdings with that day's prices.
    /// A copy's last known price carries over days without one; before its first price the copy counts as unpriced.
    /// Copies `source` doesn't price in their language are left out, as in `PriceSelection.total`.
    public static func portfolio(
        _ copies: [OwnedCopyEntity], historyByCard: [String: [PriceHistoryEntity]], source: PriceSource, from: LocalDate
    ) -> [PortfolioPoint] {
        struct GroupKey: Hashable { let cardId: String, finish: Finish, edition: Edition }
        let priced = copies.filter { source.prices(cardLanguage: $0.cardLanguage) }
        var order: [GroupKey] = []
        var quantities: [GroupKey: Int] = [:]
        for copy in priced {
            let key = GroupKey(cardId: copy.cardId, finish: copy.finish, edition: copy.edition)
            if quantities[key] == nil { order.append(key) }
            quantities[key] = (quantities[key] ?? 0).saturatingAdd(copy.quantity)
        }
        let groups: [(points: [PricePoint], quantity: Int)] = order.compactMap { key in
            let points = series(historyByCard[key.cardId] ?? [], source: source, finish: key.finish, edition: key.edition)
            return points.isEmpty ? nil : (points, quantities[key]!)
        }
        let dates = Set(groups.flatMap { $0.points.map(\.date) }.filter { !$0.isBefore(from) }).sorted()
        if dates.isEmpty { return [] }

        var cursor = [Int](repeating: 0, count: groups.count)
        var last = [Int64?](repeating: nil, count: groups.count)
        return dates.map { date in
            var value: Int64 = 0
            var count = 0
            for (g, group) in groups.enumerated() {
                while cursor[g] < group.points.count, !group.points[cursor[g]].date.isAfter(date) {
                    last[g] = group.points[cursor[g]].amountMinor
                    cursor[g] += 1
                }
                if let price = last[g] {
                    value = value.addingValue(price, times: group.quantity)
                    count = count.saturatingAdd(group.quantity)
                }
            }
            return PortfolioPoint(date: date, valueMinor: value, pricedCopies: count)
        }
    }

    /// The backend rebuilds the previous month until the 3rd (importer/history.ts); the days up to the 8th leave time
    /// for a manual rebuild before the app stops asking. A month fetched on or after the 8th of the next month (UTC) is
    /// final and never asked for again. Android: `PriceHistoryRepository.isFinal`.
    public static func isFinal(_ month: YearMonth, fetchedAt: Instant) -> Bool {
        !(fetchedAt < month.plus(months: 1).atDay(finalDay)!.startOfDayUTC)
    }

    static let finalDay = 8

    /// Months the history cache keeps (Android `KEEP_MONTHS`).
    public static let keepMonths = 13

    /// The id pattern the backend accepts (`CARD_ID` in backend/src/price-data.ts): `^[A-Za-z0-9._-]{1,40}$`.
    /// Used for both price and history requests; ids that don't fit are skipped instead of failing the batch.
    public static func isBackendCardId(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 40 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-") }
    }
}

/// One printing's points without duplicate days (the first wins, as Kotlin `distinctBy`), ascending.
func distinctSortedByDate(_ points: [PricePoint]) -> [PricePoint] {
    var seen = Set<LocalDate>()
    return points.filter { seen.insert($0.date).inserted }.sorted { $0.date < $1.date }
}
