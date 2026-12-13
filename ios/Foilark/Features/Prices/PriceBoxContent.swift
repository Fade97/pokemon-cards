// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The card detail's own price refresh (#133): running, done (with or without a price), or failed. Android `PriceLoad`.
enum PriceLoad: Sendable, Hashable, CaseIterable {
    case loading, done, failed

    /// `RefreshResult.toLoad`.
    init(_ result: RefreshResult) {
        switch result {
        case .updated: self = .done
        case .failed: self = .failed
        }
    }
}

/// What the price box says when it has no price to show (#133). Android `NoPrice`.
enum NoPrice: Sendable, Hashable {
    /// Nothing cached yet and the refresh still runs.
    case loading
    /// Nothing cached and the refresh failed: an error with Try again, not "no price".
    case failed
    /// The markets have no price for this card or printing.
    case none

    /// `noPrice`: cached prices for other printings mean no price for this one, whatever the refresh did.
    static func of(_ prices: [CachedPriceEntity], load: PriceLoad) -> NoPrice {
        if !prices.isEmpty { return .none }
        switch load {
        case .loading: return .loading
        case .failed: return .failed
        case .done: return .none
        }
    }
}

/// What the price block of the card detail shows (Android `PriceBox`), worked out apart from the view so it can be
/// tested: the main market's price big, the other market's on a data row below it (DESIGN.md), each labelled with what
/// it is and the printing it prices. Then each market's own price date, a note when the two are in different currencies
/// (never converted) or a market's price is old (judged on that market's date, #133), and links to the offers.
/// Cardmarket's link filters the offers by the card's language because the free price mixes languages. Without any
/// price it says why. It never shows a zero.
struct PriceBoxContent: Sendable, Hashable {
    enum Body: Sendable, Hashable {
        case noPrice(NoPrice)
        /// `first` is the big price; `second` the other market's, smaller; `notes` the lines under them.
        case quotes(first: PriceQuote, second: PriceQuote?, notes: [String])
    }

    /// A link to a market's offers for this card.
    struct Link: Sendable, Hashable {
        let source: PriceSource
        let label: String
        let url: String
    }

    let body: Body
    /// In the order the prices show above: the leading market's link first (#218).
    let links: [Link]

    init(
        prices: [CachedPriceEntity],
        primary: PriceSource,
        finish: Finish,
        edition: Edition,
        cardLanguage: String,
        load: PriceLoad = .done,
        now: Instant = .now(),
        zone: TimeZone = .current,
        locale: Locale = .current
    ) {
        let (main, secondary) = PriceSelection.pair(prices, primary: primary, finish: finish, edition: edition, cardLanguage: cardLanguage)
        if let first = main ?? secondary {
            let second = main != nil ? secondary : nil
            body = .quotes(first: first, second: second, notes: Self.notes(first: first, second: second, now: now, zone: zone, locale: locale))
        } else {
            body = .noPrice(NoPrice.of(prices, load: load))
        }

        let cardmarketId = prices.first { $0.source == .cardmarket && $0.productId != nil }?.productId
        let tcgplayerId = prices.first { $0.source == .tcgplayer && $0.productId != nil }?.productId
        var cardmarket: Link?
        if let cardmarketId {
            let label = MarketLinks.filtersLanguage(cardLanguage)
                ? PriceLabels.format("price_open_cardmarket_language", SearchLabels.languageName(cardLanguage))
                : PriceLabels.string("price_open_cardmarket")
            cardmarket = Link(source: .cardmarket, label: label, url: MarketLinks.cardmarket(productId: cardmarketId, cardLanguage: cardLanguage, uiLocale: locale))
        }
        let tcgplayer = tcgplayerId.map {
            Link(source: .tcgplayer, label: PriceLabels.string("price_open_tcgplayer"), url: MarketLinks.tcgplayer(productId: $0))
        }
        let tcgplayerFirst = ((main ?? secondary)?.source ?? primary) == .tcgplayer
        links = (tcgplayerFirst ? [tcgplayer, cardmarket] : [cardmarket, tcgplayer]).compactMap { $0 }
    }

    /// The lines under the prices: their dates, that they are not for a condition, the currencies, old prices.
    private static func notes(first: PriceQuote, second: PriceQuote?, now: Instant, zone: TimeZone, locale: Locale) -> [String] {
        // One date per market shown (#133): with two on different days, each names its market; on the same day, one.
        let dates = [first, second].compactMap { $0 }.map { PriceFreshness.of($0, now: now) }
        let days = dates.map { PriceLabels.localDate($0.date, zone: zone) }
        let datesText: String
        if Set(days).count == 1 {
            datesText = PriceLabels.format("price_as_of", PriceLabels.date(days[0], locale: locale))
        } else {
            // One line per market, the date unbreakable: no "·" stranded at a line end, no date split (#221).
            datesText = zip(dates, days).map { date, day in
                PriceLabels.format("price_market_as_of", PriceLabels.marketName(date.source), PriceLabels.unbreakableDate(day, locale: locale))
            }.joined(separator: "\n")
        }
        var notes = [datesText, PriceLabels.string("price_not_condition")]
        if let second, second.currency != first.currency { notes.append(PriceLabels.string("price_currencies")) }
        for (date, day) in zip(dates, days) where date.stale {
            notes.append(PriceLabels.format("price_stale", PriceLabels.marketName(date.source), PriceLabels.date(day, locale: locale)))
        }
        return notes
    }
}
