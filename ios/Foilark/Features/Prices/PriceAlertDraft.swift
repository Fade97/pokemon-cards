// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The form of a new price alert (#76), Android `PriceAlertDialog`'s state: which of the shown prices to watch, the
/// direction and the threshold as typed. Picking another market puts that market's current price into the field. The
/// threshold must parse (`Money.parseMinor`, `24,50` and `24.50` alike) and be above zero; until then Add is off.
struct PriceAlertDraft: Sendable, Hashable {
    /// The prices the price box shows, main market first; never empty.
    let quotes: [PriceQuote]
    private(set) var market: Int = 0
    var direction: AlertDirection = .above
    /// The threshold as typed, in the quote's currency.
    var amount: String
    private let locale: Locale

    /// Nil without a price to watch.
    init?(quotes: [PriceQuote], locale: Locale = .current) {
        guard let first = quotes.first else { return nil }
        self.quotes = quotes
        self.locale = locale
        amount = Money.formatPlain(first.amountMinor, locale: locale)
    }

    /// The watched price: the chosen market's printing.
    var quote: PriceQuote { quotes[min(max(market, 0), quotes.count - 1)] }

    /// Picks the market at `index` and starts the threshold at its current price.
    mutating func selectMarket(_ index: Int) {
        guard quotes.indices.contains(index) else { return }
        market = index
        amount = Money.formatPlain(quotes[index].amountMinor, locale: locale)
    }

    /// The threshold in minor units, nil while the field holds no positive amount.
    var threshold: Int64? {
        guard let minor = Money.parseMinor(amount), minor > 0 else { return nil }
        return minor
    }

    var isValid: Bool { threshold != nil }

    /// "Now $0.96 (Holo)" under the market choice (`alerts_current`).
    func currentText(locale: Locale = .current) -> String {
        PriceLabels.format("alerts_current", Money.format(quote.amountMinor, currency: quote.currency, locale: locale), PriceLabels.variant(quote.variant))
    }
}

extension PriceAlertDraft: Identifiable {
    /// One form per set of prices, for `.sheet(item:)`.
    var id: [PriceQuote] { quotes }
}

/// The texts of one alert in a list (Android `PriceAlertRow`).
enum PriceAlertTexts {
    /// "Rises to $15.00 or more" / "Falls to $15.00 or less".
    static func rule(_ alert: PriceAlert, locale: Locale = .current) -> String {
        let amount = Money.format(alert.thresholdMinor, currency: alert.currency, locale: locale)
        return PriceLabels.format(alert.direction == .above ? "alerts_rule_above" : "alerts_rule_below", amount)
    }

    /// The market, the printing and whether it already notified.
    static func details(_ alert: PriceAlert, zone: TimeZone = .current, locale: Locale = .current) -> [String] {
        var parts = [PriceLabels.market(alert.source), PriceLabels.variant(alert.variant)]
        if let triggered = alert.triggeredAt {
            let date = PriceLabels.date(PriceLabels.localDate(triggered, zone: zone), locale: locale)
            parts.append(PriceLabels.format(alert.armed ? "alerts_last_notified" : "alerts_notified", date))
        }
        return parts
    }

    static func directionLabel(_ direction: AlertDirection) -> String {
        PriceLabels.string(direction == .above ? "alerts_direction_above" : "alerts_direction_below")
    }
}
