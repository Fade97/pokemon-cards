// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The texts of the set detail screen that are built, not just looked up: Android's `progressText`-adjacent helpers of
/// `CollectionComponents.kt`, `PriceViews.kt` and `CopyLabels.kt` as `SetDetailScreen.kt` uses them. Kept in an enum of
/// their own so they do not clash with the same helpers of the other Collections screens.
enum SetDetailLabels {
    /// A string of `Localizable.xcstrings` with `%@` and `%lld` arguments (Android `stringResource(id, args)`).
    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: NSLocalizedString(key, comment: ""), arguments: arguments)
    }

    /// "Scarlet & Violet · All languages" is made of the series and this: "All languages" while no language is chosen
    /// and the set has more than one, else "English and German cards".
    static func languageLabel(setLanguages: [String], selected: Set<String>) -> String {
        let codes = (selected.isEmpty ? Set(setLanguages) : selected).sorted()
        if selected.isEmpty && codes.count != 1 {
            return String(localized: "collections_all_languages")
        }
        let list = SearchLabels.languageList(codes, and: String(localized: "collections_and"))
        return format("collections_languages_label", list)
    }

    /// The same count spoken: "87 of 165 collected", with ", 12 of 42 secret rares collected" when the set has secret
    /// rares (the line showing them is left out of the spoken count, #218) or ", plus 2 secret cards" otherwise.
    static func progressDescription(_ progress: SetProgress, secretTotal: Int) -> String {
        let count = format("collections_progress_description", progress.base, progress.printedTotal)
        if secretTotal > 0 {
            return count + ", " + format("collections_secret_of_description", progress.secret, secretTotal)
        }
        guard progress.secret > 0 else { return count }
        return count + ", " + SearchLabels.plural("collections_secret_description", progress.secret)
    }

    /// The line under the count: "Main set / Secret rares 12/42" when the catalog knows the set's secret rares, else
    /// "+12 secret" for owned ones, else nil.
    static func secretLine(_ progress: SetProgress, secretTotal: Int) -> String? {
        if secretTotal > 0 {
            return format("collections_base_and_secret", progress.secret, secretTotal)
        }
        return progress.secret > 0 ? format("collections_secret", progress.secret) : nil
    }

    /// The set's secret slots: numbers past the printed total, or lettered ones (#169).
    static func secretTotal(_ detail: SetDetail) -> Int {
        detail.slots.filter { isSecretNumber($0.localId, printedTotal: detail.progress.printedTotal) }.count
    }

    /// Just the market's name (`PriceSource.marketName`).
    static func marketName(_ source: PriceSource) -> String {
        NSLocalizedString(source == .cardmarket ? "settings_price_cardmarket_name" : "settings_price_tcgplayer_name", comment: "")
    }

    /// The market as the basis of a summed value: "Cardmarket trend, all languages" (its trend pools the languages, so
    /// a language-filtered set must not read as language-specific prices, #250), else the market's name
    /// (`PriceSource.valueBasisName`).
    static func valueBasisName(_ source: PriceSource) -> String {
        source == .cardmarket ? String(localized: "price_cardmarket_value_basis") : marketName(source)
    }

    /// "Nov 20, 2026": a calendar date in the UI language, never split over two lines (Android `formatDate`, with the
    /// spaces made non-breaking).
    static func shortDate(_ instant: Instant, locale: Locale = UiLocale.current, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: Date(timeIntervalSince1970: Double(instant.epochMilliseconds) / 1000))
            .replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    /// The date behind a set's value: its newest price day, or "oldest price …" once it sums more than one copy (#250).
    static func valueDate(_ instant: Instant?, pricedCopies: Int) -> String? {
        guard let instant else { return nil }
        let day = shortDate(instant)
        return pricedCopies > 1 ? format("price_oldest_short", day) : day
    }

    /// "3 of 5 copies priced" when not every copy has a price in this market (#176).
    static func coverage(priced: Int, total: Int) -> String {
        format(total == 1 ? "collections_set_value_coverage_one" : "collections_set_value_coverage_other", priced, total)
    }

    /// What VoiceOver says for a slot: "006 Bulbasaur, owned" (`slotDescription`).
    static func slotDescription(_ slot: SetSlot, printedTotal: Int) -> String {
        let number = padCollectorNumber(slot.localId, printedTotal)
        let label = [number, slot.card?.name].compactMap { $0 }.joined(separator: " ")
        return format(slot.owned ? "collections_slot_owned_description" : "collections_slot_missing_description", label)
    }

    /// Why a slot is missing, in the bar below the grid.
    static func missingReason(_ slot: SetSlot) -> String {
        if slot.otherLanguagesOnly { return String(localized: "collections_slot_other_languages") }
        if slot.card == nil { return String(localized: "collections_slot_unknown") }
        return String(localized: "collections_slot_missing")
    }

    /// The milestone's headline: "50 % of 151 (EN)", or "151 (EN) complete".
    static func milestoneTitle(_ milestone: Milestone) -> String {
        let label = "\(milestone.set.name) (\(milestone.language.uppercased()))"
        return milestone.complete
            ? format("milestone_complete", label)
            : format("milestone_reached", milestone.level, label)
    }
}
