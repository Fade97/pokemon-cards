// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

// Port of android `data/prices/Prices.kt`.

/// One price as the UI shows it: an amount from one market for one printing, with the date the market set it.
public struct PriceQuote: Sendable, Hashable {
    public var source: PriceSource
    public var variant: PriceVariant
    public var amountMinor: Int64
    public var currency: String
    public var priceDate: Instant?
    public var fetchedAt: Instant

    public init(source: PriceSource, variant: PriceVariant, amountMinor: Int64, currency: String, priceDate: Instant?, fetchedAt: Instant) {
        self.source = source
        self.variant = variant
        self.amountMinor = amountMinor
        self.currency = currency
        self.priceDate = priceDate
        self.fetchedAt = fetchedAt
    }

    /// Cardmarket's free price guide mixes all card languages (DESIGN.md, Prices); the UI says so next to it.
    public var mixesLanguages: Bool { source == .cardmarket }
}

/// Picks the cached price that values a copy. All price lookups go through here and `PriceVariant.candidates`.
public enum PriceSelection {
    /// The best cached price from `source` for a copy of this finish and edition: the first candidate printing with a
    /// headline amount (Cardmarket trend, TCGplayer market). Nil when the market has no fitting price.
    public static func quote(_ prices: [CachedPriceEntity], source: PriceSource, finish: Finish, edition: Edition) -> PriceQuote? {
        for variant in PriceVariant.candidates(source, finish, edition) {
            if let row = prices.first(where: { $0.source == source && $0.variant == variant && $0.trend != nil }) {
                return PriceQuote(source: source, variant: variant, amountMinor: row.trend!, currency: row.currency,
                                  priceDate: row.priceDate, fetchedAt: row.fetchedAt)
            }
        }
        return nil
    }

    /// The price of `copy` from `source`; nil when that market has none for the copy's language or printing.
    public static func quote(_ prices: [CachedPriceEntity], source: PriceSource, copy: OwnedCopyEntity) -> PriceQuote? {
        source.prices(cardLanguage: copy.cardLanguage) ? quote(prices, source: source, finish: copy.finish, edition: copy.edition) : nil
    }

    /// A copy's own price, from `primary` or, where TCGplayer has none for its language, from Cardmarket.
    public static func copyQuote(_ prices: [CachedPriceEntity], primary: PriceSource, copy: OwnedCopyEntity) -> PriceQuote? {
        quote(prices, source: primary.forLanguage(copy.cardLanguage), copy: copy)
    }

    /// Main and secondary price of a printing in `cardLanguage`, main from the user's `primary` market (DESIGN.md:
    /// secondary smaller). A print TCGplayer doesn't price gets Cardmarket as its main price and no secondary one.
    public static func pair(
        _ prices: [CachedPriceEntity], primary: PriceSource, finish: Finish, edition: Edition, cardLanguage: String
    ) -> (main: PriceQuote?, secondary: PriceQuote?) {
        let main = primary.forLanguage(cardLanguage)
        let other = main.other
        let secondary = other.prices(cardLanguage: cardLanguage) ? other : nil
        return (quote(prices, source: main, finish: finish, edition: edition),
                secondary.flatMap { quote(prices, source: $0, finish: finish, edition: edition) })
    }

    /// The oldest price date among the quotes `total` sums for `copies`, so a total never reads fresher than its oldest
    /// price (#218); nil when none of them has a date.
    public static func totalDate(_ copies: [OwnedCopyEntity], pricesByCard: [String: [CachedPriceEntity]], source: PriceSource) -> Instant? {
        copies.compactMap { quote(pricesByCard[$0.cardId] ?? [], source: source, copy: $0)?.priceDate }.min()
    }

    /// Sum of `quote` × quantity over copies with a price from `source`, and how many copies had none. Copies
    /// TCGplayer doesn't price count as unpriced in a TCGplayer total: their Cardmarket price is in another currency.
    public static func total(_ copies: [OwnedCopyEntity], pricesByCard: [String: [CachedPriceEntity]], source: PriceSource) -> CollectionValue {
        var sum: Int64 = 0
        var priced = 0
        var unpriced = 0
        for copy in copies {
            if let quote = quote(pricesByCard[copy.cardId] ?? [], source: source, copy: copy) {
                sum = sum.addingValue(quote.amountMinor, times: copy.quantity)
                priced = priced.saturatingAdd(copy.quantity)
            } else {
                unpriced = unpriced.saturatingAdd(copy.quantity)
            }
        }
        return CollectionValue(amountMinor: sum, source: source, unpricedCopies: unpriced, pricedCopies: priced)
    }
}

/// The value of a list of copies in one market's currency: `amountMinor` sums the `pricedCopies`, the
/// `unpricedCopies` add nothing, so the value line says what it covers ("for 6 of 12 copies", #161).
public struct CollectionValue: Sendable, Hashable {
    public var amountMinor: Int64
    public var source: PriceSource
    public var unpricedCopies: Int
    public var pricedCopies: Int

    public init(amountMinor: Int64, source: PriceSource, unpricedCopies: Int, pricedCopies: Int = 0) {
        self.amountMinor = amountMinor
        self.source = source
        self.unpricedCopies = unpricedCopies
        self.pricedCopies = pricedCopies
    }

    public var currency: String { source.currency }
    public var totalCopies: Int { pricedCopies + unpricedCopies }

    /// Both values together; only of the same market, so EUR and USD never mix.
    public static func + (a: CollectionValue, b: CollectionValue) -> CollectionValue {
        precondition(a.source == b.source, "can't add \(a.source) and \(b.source) values")
        return CollectionValue(amountMinor: a.amountMinor + b.amountMinor, source: a.source,
                               unpricedCopies: a.unpricedCopies + b.unpricedCopies, pricedCopies: a.pricedCopies + b.pricedCopies)
    }

    public static func empty(_ source: PriceSource) -> CollectionValue { CollectionValue(amountMinor: 0, source: source, unpricedCopies: 0) }
}

extension PriceSource {
    public var currency: String { self == .cardmarket ? "EUR" : "USD" }

    /// Whether this market prices cards in `cardLanguage`. TCGplayer's prices come from its English Pokémon category,
    /// but English and other prints share the TCGdex id, so its price would value a German copy as the English print.
    /// Cardmarket's guide mixes all languages and is labelled so.
    public func prices(cardLanguage: String) -> Bool { self != .tcgplayer || cardLanguage.lowercased() == "en" }

    /// This market, or Cardmarket for a card language it doesn't price.
    public func forLanguage(_ cardLanguage: String) -> PriceSource { prices(cardLanguage: cardLanguage) ? self : .cardmarket }

    public var other: PriceSource { self == .cardmarket ? .tcgplayer : .cardmarket }
}

/// The user's choice of main market; `.auto` follows the region.
public enum PriceSourcePreference: String, Sendable, Codable, Hashable, CaseIterable {
    case auto = "AUTO"
    case cardmarket = "CARDMARKET"
    case tcgplayer = "TCGPLAYER"
}

public enum PriceRegion {
    /// TCGplayer is a US marketplace and also what Canada and the US territories trade on; everyone else gets
    /// Cardmarket (DESIGN.md: EU locales → Cardmarket EUR, US → TCGplayer USD). Regions with neither market (e.g.
    /// Japan) get Cardmarket, whose guide at least covers international prints.
    static let tcgplayerRegions: Set<String> = ["US", "CA", "PR", "GU", "VI", "AS", "MP", "UM"]

    /// By ISO 3166 region code (`DE`, `US`); nil or empty (a locale without a country) is Cardmarket.
    public static func defaultSource(regionCode: String?) -> PriceSource {
        tcgplayerRegions.contains((regionCode ?? "").uppercased()) ? .tcgplayer : .cardmarket
    }

    public static func defaultSource(locale: Locale = .current) -> PriceSource {
        defaultSource(regionCode: regionCode(of: locale))
    }

    public static func effective(_ preference: PriceSourcePreference, regionCode: String?) -> PriceSource {
        switch preference {
        case .auto: return defaultSource(regionCode: regionCode)
        case .cardmarket: return .cardmarket
        case .tcgplayer: return .tcgplayer
        }
    }

    public static func effective(_ preference: PriceSourcePreference, locale: Locale = .current) -> PriceSource {
        effective(preference, regionCode: regionCode(of: locale))
    }

    /// The region a locale names itself (`de_DE` → `DE`, `en` → nil). Not the user's region preference that iOS
    /// may infer for a language-only locale, to match Android's `Locale.country`.
    static func regionCode(of locale: Locale) -> String? {
        let parts = locale.identifier.split(whereSeparator: { $0 == "_" || $0 == "-" || $0 == "@" })
        return parts.dropFirst().first { $0.count == 2 && $0.allSatisfy(\.isLetter) }.map { $0.uppercased() }
    }
}

/// Links to a card's product page; built from the product ids the price API returns.
public enum MarketLinks {
    /// Cardmarket's article-language filter ids (`?language=`). Languages Cardmarket doesn't list get no filter.
    static let cardmarketLanguages: [String: Int] = [
        "en": 1, "fr": 2, "de": 3, "es": 4, "it": 5, "zh-cn": 6, "ja": 7, "pt": 8, "ko": 10, "zh-tw": 11,
    ]

    /// Site languages Cardmarket serves; other UI languages get the English site.
    static let cardmarketSites: Set<String> = ["en", "de", "fr", "it", "es"]

    /// `/Products?idProduct=` redirects to the product page and keeps simple filters, so the link opens the offers in
    /// the card's language: the free guide's price mixes languages, the offers don't (#11).
    public static func cardmarket(productId: Int64, cardLanguage: String, uiLanguage: String) -> String {
        let site = cardmarketSites.contains(uiLanguage.lowercased()) ? uiLanguage.lowercased() : "en"
        let language = cardmarketLanguages[cardLanguage.lowercased()]
        return "https://www.cardmarket.com/\(site)/Pokemon/Products?idProduct=\(productId)" + (language.map { "&language=\($0)" } ?? "")
    }

    public static func cardmarket(productId: Int64, cardLanguage: String, uiLocale: Locale = .current) -> String {
        let language = uiLocale.identifier.split(whereSeparator: { $0 == "_" || $0 == "-" }).first.map(String.init) ?? "en"
        return cardmarket(productId: productId, cardLanguage: cardLanguage, uiLanguage: language)
    }

    public static func filtersLanguage(_ cardLanguage: String) -> Bool { cardmarketLanguages[cardLanguage.lowercased()] != nil }

    public static func tcgplayer(productId: Int64) -> String { "https://www.tcgplayer.com/product/\(productId)" }
}

/// How current one market's price is (#133): the date that market set it, or the download time when it gave none.
/// Each market is judged on its own date, so a fresh TCGplayer price can't hide an old Cardmarket one.
public struct MarketDate: Sendable, Hashable {
    public var source: PriceSource
    public var date: Instant
    public var stale: Bool

    public init(source: PriceSource, date: Instant, stale: Bool) {
        self.source = source
        self.date = date
        self.stale = stale
    }
}

public enum PriceFreshness {
    /// Older than this is called out (the backend imports both markets once a night): three days, in seconds.
    public static let staleAfterSeconds: Int64 = 3 * 86_400

    public static func of(_ quote: PriceQuote, now: Instant) -> MarketDate {
        let date = quote.priceDate ?? quote.fetchedAt
        return MarketDate(source: quote.source, date: date, stale: date < now.minus(seconds: staleAfterSeconds))
    }
}

/// The hit reveal threshold (#168, DESIGN.md "Reveal"): a valuable scan gets a halo, its own haptic and hint line.
/// **Valuable** is the hit's own price in the user's main market, at or above the threshold there, in that market's
/// own currency: €20 on Cardmarket, $20 on TCGplayer. No conversion and no fallback: a card the main market has no
/// price for is not valuable, so EUR and USD never mix. Android: `ui/scan/HitReveal.kt`.
public enum HitReveal {
    /// €20 / $20: about where a single pulled from a pack stops being bulk and becomes a card worth sleeving.
    public static let thresholdMinor: Int64 = 2_000

    public struct Threshold: Sendable, Hashable {
        public var amountMinor: Int64
        public var currency: String

        public init(amountMinor: Int64, currency: String) {
            self.amountMinor = amountMinor
            self.currency = currency
        }
    }

    /// The threshold in `source`'s own currency.
    public static func threshold(_ source: PriceSource) -> Threshold { Threshold(amountMinor: thresholdMinor, currency: source.currency) }

    /// Whether a hit whose own price in the main market is `quote` (nil: none) is valuable for main market `primary`.
    /// Android: `LastScan.Added.isValuable` with `marketQuote(primary)`.
    public static func isValuable(_ quote: PriceQuote?, primary: PriceSource) -> Bool {
        guard let quote else { return false }
        let threshold = threshold(primary)
        return quote.source == primary && quote.currency == threshold.currency && quote.amountMinor >= threshold.amountMinor
    }

    /// The hit's own price in market `source`, as the scan tray computes it (`ScanTray.marketQuote`): no fallback to
    /// the other market, nil for a language `source` doesn't price.
    public static func marketQuote(
        _ prices: [CachedPriceEntity], source: PriceSource, cardLanguage: String, finish: Finish, edition: Edition
    ) -> PriceQuote? {
        source.prices(cardLanguage: cardLanguage) ? PriceSelection.quote(prices, source: source, finish: finish, edition: edition) : nil
    }
}
