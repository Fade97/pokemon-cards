// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The texts of the Collections home that are built, not just looked up: Android's `@Composable` string helpers in
/// `CollectionsScreen.kt`, `CollectionComponents.kt`, `WeeklyChangeViews.kt` and `RecapViews.kt`.
extension CollectionsHome {
    // MARK: Lookup

    /// `stringResource(id, args…)`.
    static func text(_ key: String, _ args: CVarArg...) -> String {
        let format = NSLocalizedString(key, comment: "")
        return args.isEmpty ? format : String(format: format, arguments: args)
    }

    /// `pluralStringResource(id, count, args…)`: the catalog's plural variation (or substitution) for the arguments,
    /// `count` first when no other arguments are given.
    static func plural(_ key: String, _ count: Int, _ args: CVarArg...) -> String {
        // `String.localizedStringWithFormat` with an argument list: the catalog's format resolves its plural for them.
        String(format: NSLocalizedString(key, comment: ""), locale: .current, arguments: args.isEmpty ? [count] : args)
    }

    // MARK: Markets and dates

    /// `PriceSource.marketName()`: "Cardmarket", "TCGplayer".
    static func marketName(_ source: PriceSource) -> String {
        text(source == .cardmarket ? "settings_price_cardmarket_name" : "settings_price_tcgplayer_name")
    }

    /// `PriceSource.valueBasisName()`: "Cardmarket trend, all languages" (its trend pools the languages, #250), else the
    /// market's name.
    static func valueBasisName(_ source: PriceSource) -> String {
        source == .cardmarket ? text("price_cardmarket_value_basis") : marketName(source)
    }

    /// `formatDate(date.atZone(systemDefault).toLocalDate())`: "Nov 20, 2026".
    static func formatDate(_ instant: Instant, zone: TimeZone = .current, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.timeZone = zone
        formatter.locale = locale
        return formatter.string(from: instant.date)
    }

    /// `periodLabel`: "November 2026" or "2026".
    static func periodLabel(_ period: RecapPeriod, locale: Locale = .current) -> String {
        switch period.kind {
        case .month:
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.setLocalizedDateFormatFromTemplate("LLLLyyyy")
            return formatter.string(from: period.start.startOfDayUTC.date)
        case .year:
            return String(period.start.year)
        }
    }

    // MARK: Counts

    /// `secretText`: "+10 secret" for owned slots beyond the printed total (#132), nil without any.
    static func secretText(_ progress: SetProgress) -> String? {
        progress.secret > 0 ? text("collections_secret", progress.secret) : nil
    }

    /// `secretDescription`: "plus 10 secret cards", spoken, nil without any.
    static func secretDescription(_ progress: SetProgress) -> String? {
        progress.secret > 0 ? plural("collections_secret_description", progress.secret) : nil
    }

    /// `progressDescription`: "87 of 165 collected", with ", plus 10 secret cards" when there are any.
    static func progressDescription(_ progress: SetProgress) -> String {
        [text("collections_progress_description", progress.base, progress.printedTotal), secretDescription(progress)]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    static func cardsCount(_ copies: Int) -> String { plural("collections_cards_count", copies) }

    // MARK: Set values

    /// `valueCoverage`: how much of a set's value is known, when not all of it: "5 of 10 copies priced", or "No TCGplayer
    /// price" when none of its copies has one. Nil when every copy is priced (#218).
    static func valueCoverage(_ row: SetRowUi) -> String? {
        let value = row.value
        if row.completion.copies > 0, value == nil || value!.amountMinor <= 0 {
            return text("collections_not_priced", marketName(row.source))
        }
        if let value, value.unpricedCopies > 0 {
            return plural("collections_set_value_coverage", value.totalCopies, value.pricedCopies, value.totalCopies)
        }
        return nil
    }

    /// `partial`: some of the set's copies are priced and some are not; its value covers only part of them.
    static func partial(_ row: SetRowUi) -> Bool {
        guard let value = row.value else { return false }
        return value.amountMinor > 0 && value.unpricedCopies > 0
    }

    /// The set's value as money, nil without a price.
    static func amount(_ row: SetRowUi) -> String? {
        guard let value = row.value, value.amountMinor > 0 else { return nil }
        return Money.format(value.amountMinor, currency: value.currency)
    }

    /// `valueSourceParts`: where a set's value comes from, as its market and its date ("TCGplayer", "Nov 20, 2026"), the
    /// date said to be the oldest price when it sums more than one copy (#250). Nil without a price.
    static func valueSourceParts(_ row: SetRowUi) -> [String]? {
        guard let value = row.value, value.amountMinor > 0 else { return nil }
        let date = row.priceDate.map { instant -> String in
            // The calendar date never splits.
            let day = formatDate(instant).replacingOccurrences(of: " ", with: "\u{00A0}")
            return value.pricedCopies > 1 ? text("price_oldest_short", day) : day
        }
        return [valueBasisName(value.source), date].compactMap { $0 }
    }

    /// `valueSource`: "TCGplayer, Nov 20, 2026" as one unbreakable piece, so source and date move together (#218).
    static func valueSource(_ row: SetRowUi) -> String? {
        valueSourceParts(row)?.joined(separator: ",\u{00A0}")
    }

    /// `setDescription`: the spoken summary of a set, "151, 87 of 165 cards, main set, 30 copies, …".
    static func setDescription(_ row: SetRowUi, pinned: Bool = false, change: (any WeeklyTrend)? = nil) -> String {
        let set = row.completion
        let progress = row.progress
        let parts: [String?] = [
            plural("collections_set_row", set.printedTotal, set.name, progress.base, set.printedTotal),
            text("collections_main_set_description"),
            set.copies > 0 ? cardsCount(set.copies) : nil,
            secretDescription(progress),
            set.region == .jp ? text("collections_region_jp_description") : nil,
            partial(row) ? valueCoverage(row) : nil,
            amount(row),
            valueSource(row),
            partial(row) ? nil : valueCoverage(row),
            change.map(weeklyChangeDescription),
            pinned ? text("collections_featured_pinned_description") : nil,
        ]
        return parts.compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: Weekly change (#173, #186)

    /// "1,20 € (12 %)": the size of the change without a sign; the percentage only from a start above zero.
    private static func magnitude(_ change: WeeklyChange) -> String {
        let amount = Money.format(abs(change.deltaMinor), currency: change.currency)
        return percentChange(from: change.startMinor, to: change.endMinor).map { "\(amount) (\($0))" } ?? amount
    }

    private static func amountText(_ change: WeeklyChange) -> String {
        let sign = change.direction == .up ? "+" : "−"
        switch change.direction {
        case .flat:
            return text("weekly_change_flat")
        case .up, .down:
            let amount = sign + Money.format(abs(change.deltaMinor), currency: change.currency)
            let percent = percentChange(from: change.startMinor, to: change.endMinor).map { " (\(sign)\($0))" } ?? ""
            return text("weekly_change", amount + percent)
        }
    }

    /// `weeklyChangeParts`: Pro "+1,20 € (+12 %) …", free only the direction; then "8 of 10 priced copies" when the
    /// change doesn't cover every priced copy (#250).
    static func weeklyChangeParts(_ trend: any WeeklyTrend) -> [String] {
        let main: String
        if let change = trend as? WeeklyChange {
            main = amountText(change)
        } else {
            switch trend.direction {
            case .up: main = text("weekly_direction_up")
            case .down: main = text("weekly_direction_down")
            case .flat: main = text("weekly_change_flat")
            }
        }
        guard trend.partial else { return [main] }
        return [main, plural("weekly_change_covered", trend.pricedCopies, trend.coveredCopies, trend.pricedCopies)]
    }

    /// `weeklyChangeDescription`: what VoiceOver says, Pro the amounts, free only the direction, with the coverage.
    static func weeklyChangeDescription(_ trend: any WeeklyTrend) -> String {
        let main: String
        if let change = trend as? WeeklyChange {
            switch change.direction {
            case .up: main = text("weekly_change_up_description", magnitude(change))
            case .down: main = text("weekly_change_down_description", magnitude(change))
            case .flat: main = text("weekly_change_flat_description")
            }
        } else {
            switch trend.direction {
            case .up: main = text("weekly_direction_up_description")
            case .down: main = text("weekly_direction_down_description")
            case .flat: main = text("weekly_change_flat_description")
            }
        }
        guard trend.partial else { return main }
        let covered = plural("weekly_change_covered_description", trend.pricedCopies, trend.coveredCopies, trend.pricedCopies)
        return "\(main), \(covered)"
    }

    // MARK: Collection value

    /// The label above the collection value: "Collection value, TCGplayer market price", or "Priced copies, …" while
    /// some copies have no price, so the big number never reads as the whole collection's worth (#221).
    static func valueLabel(source: PriceSource, value: CollectionValue?) -> String {
        let partial = (value?.unpricedCopies ?? 0) > 0
        switch (source, partial) {
        case (.cardmarket, true): return text("collections_value_label_cardmarket_partial")
        case (.cardmarket, false): return text("collections_value_label_cardmarket")
        case (_, true): return text("collections_value_label_tcgplayer_partial")
        case (_, false): return text("collections_value_label_tcgplayer")
        }
    }

    /// The facts under the collection value: "6 of 12 copies priced in USD · Prices from Nov 17, 2026".
    static func valueDetails(value: CollectionValue?, priceDate: Instant?) -> [String] {
        var details: [String] = []
        if let value, value.unpricedCopies > 0, value.amountMinor > 0 {
            details.append(
                plural("collections_value_coverage", value.totalCopies, value.pricedCopies, value.totalCopies, value.currency)
            )
        }
        if let priceDate {
            // A total's date is its oldest price: said so once more than one copy is priced (#250).
            let key = (value?.pricedCopies ?? 0) > 1 ? "price_oldest_as_of" : "price_as_of"
            details.append(text(key, formatDate(priceDate)).replacingOccurrences(of: " ", with: "\u{00A0}"))
        }
        return details
    }

    // MARK: Recap

    static func recapRowTitle(_ period: RecapPeriod) -> String {
        text(period.kind == .month ? "recap_row_month" : "recap_row_year", periodLabel(period))
    }

    /// `recapDescription`: what VoiceOver reads for the recap image, the main facts in one sentence.
    static func recapDescription(_ recap: Recap) -> String {
        let added = recap.valueAdded
        let parts: [String?] = [
            periodLabel(recap.period),
            plural("recap_cards_added", recap.cardsAdded),
            added.pricedCopies > 0 ? text("recap_worth_now", Money.format(added.amountMinor, currency: added.currency)) : nil,
            recap.setsCompleted.isEmpty ? nil : plural("recap_sets_completed", recap.setsCompleted.count),
        ]
        return parts.compactMap { $0 }.joined(separator: ", ")
    }

    /// "Collection +12,40 € (+3 %)" on the recap image (Pro).
    static func recapValueChange(_ change: RecapValueChange) -> String {
        let sign = change.deltaMinor >= 0 ? "+" : "−"
        let percent = percentChange(from: change.startMinor, to: change.endMinor).map { " (\(sign)\($0))" } ?? ""
        return text("recap_value_change", sign + Money.format(abs(change.deltaMinor), currency: change.currency) + percent)
    }
}
