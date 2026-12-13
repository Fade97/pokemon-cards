// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The price texts that are built, not just looked up: market and printing labels, dates and percentages. Port of the
/// helpers in `ui/collections/PriceViews.kt`, `PriceHistoryViews.kt` and `CopyLabels.kt`. An enum of their own, so
/// they never clash with the same helpers of other features (as `SearchLabels` does for Search).
enum PriceLabels {
    /// A string of `Localizable.xcstrings` by its Android name.
    static func string(_ key: String) -> String {
        NSLocalizedString(key, comment: "")
    }

    /// `stringResource(id, args…)`: the string with its `%1$@` / `%1$lld` placeholders filled in.
    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: string(key), arguments: arguments)
    }

    /// `pluralStringResource`: the plural variation for the counts, which also fill the placeholders.
    static func plural(_ key: String, _ arguments: CVarArg...) -> String {
        // With a locale, as `String.localizedStringWithFormat`: that is what picks the plural variation.
        String(format: string(key), locale: Locale.current, arguments: arguments)
    }

    // MARK: Markets and printings

    /// "Cardmarket trend, all languages" / "TCGplayer market" (`PriceSource.label`).
    static func market(_ source: PriceSource) -> String {
        string(source == .cardmarket ? "price_label_cardmarket" : "price_label_tcgplayer")
    }

    /// The market's bare name, "Cardmarket" or "TCGplayer" (`PriceSource.marketName`).
    static func marketName(_ source: PriceSource) -> String {
        string(source == .cardmarket ? "settings_price_cardmarket_name" : "settings_price_tcgplayer_name")
    }

    /// The market as the basis of a summed value (`PriceSource.valueBasisName`): Cardmarket's trend pools the
    /// languages, so a language-filtered list must not read as language-specific prices (#250).
    static func valueBasisName(_ source: PriceSource) -> String {
        source == .cardmarket ? string("price_cardmarket_value_basis") : marketName(source)
    }

    /// Just the market's name with its currency, for a choice between the two (`PriceSource.shortLabel`).
    static func shortLabel(_ source: PriceSource) -> String {
        string(source == .cardmarket ? "settings_price_cardmarket" : "settings_price_tcgplayer")
    }

    /// `PriceVariant.label`.
    static func variant(_ variant: PriceVariant) -> String {
        switch variant {
        case .normal: string("finish_normal")
        case .holo: string("finish_holo")
        case .reverseHolo: string("finish_reverse_holo")
        case .firstEdition: string("edition_first")
        case .firstEditionHolo: string("edition_first_holo")
        }
    }

    /// "TCGplayer market · Holo": a market's label with the printing its price is for (`quoteLabel`). Cardmarket's
    /// plain trend is the card's price across its printings, so it says "All printings" (#221); its reverse holo trend
    /// names its printing (#218). Shown with `JoinedText`, so the printing gets its own line when both don't fit (#250).
    static func quote(_ quote: PriceQuote) -> [String] {
        let plainTrend = quote.source == .cardmarket && quote.variant == .normal
        return [market(quote.source), plainTrend ? string("price_all_printings") : variant(quote.variant)]
    }

    // MARK: Numbers and dates

    /// The relative change without sign, e.g. `12%` in the user's locale (`percentChange`); nil from a start of zero,
    /// and for a change that would round to `0%`, which would contradict the arrow and the amount next to it (#173).
    static func percentChange(from: Int64, to: Int64, locale: Locale = .current) -> String? {
        guard from > 0 else { return nil }
        var ratio = Decimal((to - from).magnitude) / Decimal(from)
        var rounded = Decimal()
        // Three places, half up, as `BigDecimal.divide(…, 3, HALF_UP)`.
        NSDecimalRound(&rounded, &ratio, 3, .plain)
        if rounded == 0 { return nil }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .percent
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = rounded < Decimal(string: "0.1")! ? 1 : 0
        return formatter.string(from: rounded as NSDecimalNumber)
    }

    /// A calendar day in the medium style, "Nov 17, 2026" (`formatDate`). The day is printed as it is: no time zone
    /// can move it to the day before.
    static func date(_ day: LocalDate, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: day.startOfDayUTC.date)
    }

    /// A date that must not break across lines: its spaces become non-breaking (#221).
    static func unbreakableDate(_ day: LocalDate, locale: Locale = .current) -> String {
        date(day, locale: locale).replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    /// The day an instant falls on in the device's time zone (`Instant.toLocalDate()` with the system zone).
    static func localDate(_ instant: Instant, zone: TimeZone = .current) -> LocalDate {
        instant.localDate(in: zone)
    }
}
