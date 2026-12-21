// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

// Port of android `data/collections/Recap.kt`. Zones are `TimeZone`s; a fixed-offset zone needs no tz database.

/// A recap's span (#175): a calendar month or year, `start` inclusive to `end` exclusive, in the phone's time zone.
public struct RecapPeriod: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable { case month = "MONTH", year = "YEAR" }

    public var kind: Kind
    public var start: LocalDate
    public var end: LocalDate

    public init(kind: Kind, start: LocalDate, end: LocalDate) {
        self.kind = kind
        self.start = start
        self.end = end
    }

    public func contains(_ instant: Instant, zone: TimeZone) -> Bool {
        let day = instant.localDate(in: zone)
        return !day.isBefore(start) && day.isBefore(end)
    }

    /// "2026-11" or "2026": remembers which recaps were opened.
    public var key: String { kind == .month ? start.yearMonth.description : String(start.year) }

    public static func month(_ month: YearMonth) -> RecapPeriod {
        RecapPeriod(kind: .month, start: month.firstDay, end: month.plus(months: 1).firstDay)
    }

    public static func year(_ year: Int) -> RecapPeriod {
        RecapPeriod(kind: .year, start: LocalDate(year: year, month: 1, day: 1)!, end: LocalDate(year: year + 1, month: 1, day: 1)!)
    }

    /// The recaps ready on `today`: last month all through this month, and in January also last year. No
    /// notifications (#175): the recap waits in the app until it is looked at.
    public static func ready(_ today: LocalDate) -> [RecapPeriod] {
        var out = [month(today.yearMonth.minus(months: 1))]
        if today.month == 1 { out.append(year(today.year - 1)) }
        return out
    }
}

/// The card with the biggest price in a recap: number, name, set and its price in the main market.
public struct RecapFind: Sendable, Hashable {
    public var card: CardEntity
    public var set: CardSetEntity
    public var quote: PriceQuote
}

/// The owned card whose price rose most over the period (Pro, from the price history).
public struct RecapRiser: Sendable, Hashable {
    public var card: CardEntity
    public var set: CardSetEntity
    public var startMinor: Int64
    public var endMinor: Int64
    public var currency: String

    public var deltaMinor: Int64 { endMinor - startMinor }
}

/// The collection's value at the period's start and end, each with the copies owned then (Pro).
public struct RecapValueChange: Sendable, Hashable {
    public var startMinor: Int64
    public var endMinor: Int64
    public var currency: String

    public init(startMinor: Int64, endMinor: Int64, currency: String) {
        self.startMinor = startMinor
        self.endMinor = endMinor
        self.currency = currency
    }

    public var deltaMinor: Int64 { endMinor - startMinor }
}

/// A completed set in a recap: its name and the language it was completed in.
public struct RecapSet: Sendable, Hashable {
    public var name: String
    public var language: String

    public init(name: String, language: String) {
        self.name = name
        self.language = language
    }
}

/// A monthly or yearly recap (#175), computed on the phone from the copies and prices it already has. `valueChange` and
/// `bestRiser` need the price history, so they are Pro only (ADR 0012) and nil without.
public struct Recap: Sendable, Hashable {
    public var period: RecapPeriod
    public var cardsAdded: Int
    /// What the cards added in the period are worth now, in the main market.
    public var valueAdded: CollectionValue
    public var topFind: RecapFind?
    public var setsCompleted: [RecapSet]
    public var valueChange: RecapValueChange?
    public var bestRiser: RecapRiser?

    public var isEmpty: Bool { cardsAdded == 0 && setsCompleted.isEmpty }
}

public enum Recaps {
    /// The recap of `period` for the collection as it is now (`copies`; deleted copies are gone). `history` is nil
    /// without Pro; with it, the value change and best riser come from each printing's daily prices.
    public static func build(
        _ period: RecapPeriod, copies: [CopyWithCard], pricesByCard: [String: [CachedPriceEntity]], source: PriceSource,
        history: [String: [PriceHistoryEntity]]?, zone: TimeZone = .current
    ) -> Recap {
        let added = copies.filter { period.contains($0.copy.createdAt, zone: zone) }
        var topFind: RecapFind?
        for item in added {
            guard let quote = PriceSelection.quote(pricesByCard[item.copy.cardId] ?? [], source: source, copy: item.copy) else { continue }
            if topFind == nil || quote.amountMinor > topFind!.quote.amountMinor {
                topFind = RecapFind(card: item.card, set: item.set, quote: quote)
            }
        }
        let groups = groupedInOrder(copies) { CardKey(id: $0.card.setId, language: $0.copy.cardLanguage) }
        let completed = groups.compactMap { key, group -> RecapSet? in
            let set = group[0].set
            guard let date = completionDate(group, printedTotal: set.printedTotal, zone: zone),
                  !date.isBefore(period.start), date.isBefore(period.end) else { return nil }
            return RecapSet(name: set.name, language: key.language)
        }
        .sorted { a, b in
            a.name != b.name ? a.name.utf16.lexicographicallyPrecedes(b.name.utf16) : a.language < b.language
        }
        return Recap(
            period: period,
            cardsAdded: added.saturatingSum(\.copy.quantity),
            valueAdded: PriceSelection.total(added.map(\.copy), pricesByCard: pricesByCard, source: source),
            topFind: topFind,
            setsCompleted: completed,
            valueChange: history.flatMap { valueChange(period, copies: copies, history: $0, source: source, zone: zone) },
            bestRiser: history.flatMap { bestRiser(period, copies: copies, history: $0, source: source, zone: zone) }
        )
    }

    /// The day the base numbers of one set and language (`copies`) were all owned: the latest of each number's first
    /// copy. Nil while one is missing. Also the certificate's date (#169).
    public static func completionDate(_ copies: [CopyWithCard], printedTotal: Int, zone: TimeZone) -> LocalDate? {
        guard printedTotal > 0 else { return nil }
        var firstByNumber: [String: Instant] = [:]
        for item in copies {
            let key = slotNumberKey(item.card.localId)
            guard let n = Int(key), n >= 1, n <= printedTotal else { continue }
            firstByNumber[key] = min(firstByNumber[key] ?? item.copy.createdAt, item.copy.createdAt)
        }
        guard firstByNumber.count >= printedTotal, let last = firstByNumber.values.max() else { return nil }
        return last.localDate(in: zone)
    }

    /// Value at the period's first and last day, each counting the copies owned by then.
    private static func valueChange(
        _ period: RecapPeriod, copies: [CopyWithCard], history: [String: [PriceHistoryEntity]], source: PriceSource, zone: TimeZone
    ) -> RecapValueChange? {
        let last = period.end.minus(days: 1)
        var start: Int64 = 0, end: Int64 = 0
        var any = false
        for item in copies where source.prices(cardLanguage: item.copy.cardLanguage) {
            let points = series(history, source, item)
            let owned = item.copy.createdAt.localDate(in: zone)
            if !owned.isAfter(period.start), let price = priceOn(points, period.start) {
                start = start.addingValue(price, times: item.copy.quantity)
                any = true
            }
            if !owned.isAfter(last), let price = priceOn(points, last) {
                end = end.addingValue(price, times: item.copy.quantity)
                any = true
            }
        }
        return any ? RecapValueChange(startMinor: start, endMinor: end, currency: source.currency) : nil
    }

    /// The owned card (by printing) with the biggest price rise from the period's start to its end.
    private static func bestRiser(
        _ period: RecapPeriod, copies: [CopyWithCard], history: [String: [PriceHistoryEntity]], source: PriceSource, zone: TimeZone
    ) -> RecapRiser? {
        struct Key: Hashable { let cardId: String, finish: Finish, edition: Edition }
        let last = period.end.minus(days: 1)
        var seen = Set<Key>()
        var best: RecapRiser?
        for item in copies {
            guard source.prices(cardLanguage: item.copy.cardLanguage), !item.copy.createdAt.localDate(in: zone).isAfter(last),
                  seen.insert(Key(cardId: item.copy.cardId, finish: item.copy.finish, edition: item.copy.edition)).inserted else { continue }
            let points = series(history, source, item)
            guard let from = priceOn(points, period.start), let to = priceOn(points, last) else { continue }
            let riser = RecapRiser(card: item.card, set: item.set, startMinor: from, endMinor: to, currency: source.currency)
            if riser.deltaMinor > 0, best == nil || riser.deltaMinor > best!.deltaMinor { best = riser }
        }
        return best
    }

    private static func series(_ history: [String: [PriceHistoryEntity]], _ source: PriceSource, _ item: CopyWithCard) -> [PricePoint] {
        PriceHistorySelection.series(history[item.copy.cardId] ?? [], source: source, finish: item.copy.finish, edition: item.copy.edition)
    }

    /// The last price on or before `day`; nil before the first one.
    private static func priceOn(_ points: [PricePoint], _ day: LocalDate) -> Int64? {
        points.last { !$0.date.isAfter(day) }?.amountMinor
    }
}
