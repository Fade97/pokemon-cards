// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The texts of the search screen that are built, not just looked up. Kept in an enum of their own so they do not
/// clash with the same helpers of other features (Android keeps `languageName` in `ui/collections/CopyLabels.kt`).
enum SearchLabels {
    /// A plural string of `Localizable.xcstrings` (Android `pluralStringResource`): the variation for `count`, with
    /// `%lld` replaced by it.
    static func plural(_ key: String, _ count: Int) -> String {
        String.localizedStringWithFormat(NSLocalizedString(key, comment: ""), count)
    }

    /// `languageName`: a language code as its name in the UI language, `de` → "German". The code itself when the
    /// system knows no name for it.
    static func languageName(_ code: String, locale: Locale = UiLocale.current) -> String {
        let name = locale.localizedString(forLanguageCode: code) ?? ""
        guard !name.isEmpty else { return code }
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }

    /// `languageList`: "English and German"; commas and one conjunction for more.
    static func languageList(_ codes: [String], and conjunction: String, locale: Locale = UiLocale.current) -> String {
        let names = codes.map { languageName($0, locale: locale) }
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " \(conjunction) " + names[names.count - 1]
        }
    }

    /// The line above the field's results naming what is searched: up to two languages by name, more as a count, so
    /// the pinned block stays one line (#250).
    static func scope(_ languages: [String]) -> String {
        languages.count <= 2 ? scopeNames(languages) : plural("search_scope_count", languages.count)
    }

    /// "Searches the English and German cards on this device." The hint under an empty field names every language.
    static func scopeNames(_ languages: [String]) -> String {
        String(format: String(localized: "search_scope"), languageList(languages, and: String(localized: "collections_and")))
    }

    /// "Set name, English", or only the language for a card whose set is not known (`review_set_language`).
    static func setAndLanguage(setName: String?, language: String) -> String {
        let name = languageName(language)
        guard let setName else { return name }
        return String(format: String(localized: "review_set_language"), setName, name)
    }

    /// The text above the result list: "Searching…" while the field's text is newer than the hits, else the count (#250).
    static func count(hitCount: Int, more: Bool, stale: Bool) -> String {
        if stale { return String(localized: "search_loading") }
        return plural(more ? "search_more" : "search_count", hitCount)
    }

    /// The one spoken label of a result row: merged, the number's own description would replace the name, set and
    /// language (Android `SearchResultRow`).
    static func spoken(_ hit: CardSearchHit) -> String {
        let card = hit.card
        let parts: [String?] = [
            collectorNumberDescription(card.localId, hit.printedTotal),
            card.name,
            hit.setName,
            languageName(card.language),
            hit.owned > 0 ? plural("card_owned_copies", hit.owned) : nil,
        ]
        return parts.compactMap { $0 }.joined(separator: ", ")
    }
}
