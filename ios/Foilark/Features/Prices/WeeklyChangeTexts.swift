// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The texts of the weekly price change (#173) and the free weekly direction (#186). Port of the text helpers of
/// `ui/collections/WeeklyChangeViews.kt`: Pro gets the amounts, free users only the direction in words, never an
/// amount or a percentage. Both say "8 of 10 priced copies" when the change doesn't cover every priced copy (#250).
enum WeeklyChangeTexts {
    /// The facts of the line, for `JoinedText` (`weeklyChangeParts`): "7-day price trend +$1.20 (+12%)", then the
    /// coverage when partial.
    static func parts(_ trend: any WeeklyTrend, locale: Locale = .current) -> [String] {
        let main: String
        if let change = trend as? WeeklyChange {
            main = amountText(change, locale: locale)
        } else {
            main = directionText(trend.direction)
        }
        guard trend.partial else { return [main] }
        return [main, PriceLabels.plural("weekly_change_covered", trend.coveredCopies, trend.pricedCopies)]
    }

    /// `weeklyChangeText`: the facts on one line.
    static func text(_ trend: any WeeklyTrend, locale: Locale = .current) -> String {
        parts(trend, locale: locale).joined(separator: PartSeparator)
    }

    /// What VoiceOver says (`weeklyChangeDescription`): Pro the amounts, free only the direction (#186), both with
    /// their coverage when partial. Words instead of "minus" and symbols.
    static func description(_ trend: any WeeklyTrend, locale: Locale = .current) -> String {
        let main: String
        if let change = trend as? WeeklyChange {
            switch change.direction {
            case .up: main = PriceLabels.format("weekly_change_up_description", magnitude(change, locale: locale))
            case .down: main = PriceLabels.format("weekly_change_down_description", magnitude(change, locale: locale))
            case .flat: main = PriceLabels.string("weekly_change_flat_description")
            }
        } else {
            switch trend.direction {
            case .up: main = PriceLabels.string("weekly_direction_up_description")
            case .down: main = PriceLabels.string("weekly_direction_down_description")
            case .flat: main = PriceLabels.string("weekly_change_flat_description")
            }
        }
        guard trend.partial else { return main }
        let covered = PriceLabels.plural("weekly_change_covered_description", trend.coveredCopies, trend.pricedCopies)
        return "\(main), \(covered)"
    }

    /// "+12% · 7 days" for a narrow price column (`weeklyChangeShortText`): the percentage, or the amount when there is
    /// none. Free keeps the full direction line, which already fits.
    static func shortText(_ trend: any WeeklyTrend, locale: Locale = .current) -> String {
        guard let change = trend as? WeeklyChange else { return text(trend, locale: locale) }
        if change.direction == .flat { return PriceLabels.string("weekly_change_short_flat") }
        let sign = change.direction == .up ? "+" : "−"
        let size = PriceLabels.percentChange(from: change.startMinor, to: change.endMinor, locale: locale)
            ?? Money.format(Int64(change.deltaMinor.magnitude), currency: change.currency, locale: locale)
        return PriceLabels.format("weekly_change_short", sign + size)
    }

    private static func directionText(_ direction: PriceDirection) -> String {
        switch direction {
        case .up: PriceLabels.string("weekly_direction_up")
        case .down: PriceLabels.string("weekly_direction_down")
        case .flat: PriceLabels.string("weekly_change_flat")
        }
    }

    /// "$1.20 (12%)": the size of the change without a sign; the percentage only from a start above zero.
    private static func magnitude(_ change: WeeklyChange, locale: Locale) -> String {
        let amount = Money.format(Int64(change.deltaMinor.magnitude), currency: change.currency, locale: locale)
        guard let percent = PriceLabels.percentChange(from: change.startMinor, to: change.endMinor, locale: locale) else { return amount }
        return "\(amount) (\(percent))"
    }

    private static func amountText(_ change: WeeklyChange, locale: Locale) -> String {
        if change.direction == .flat { return PriceLabels.string("weekly_change_flat") }
        let sign = change.direction == .up ? "+" : "−"
        let amount = sign + Money.format(Int64(change.deltaMinor.magnitude), currency: change.currency, locale: locale)
        let percent = PriceLabels.percentChange(from: change.startMinor, to: change.endMinor, locale: locale).map { " (\(sign)\($0))" } ?? ""
        return PriceLabels.format("weekly_change", amount + percent)
    }
}
