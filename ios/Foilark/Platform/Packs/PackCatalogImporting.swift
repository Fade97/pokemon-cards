// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore

/// Writes a language pack's card metadata into the card catalog the collection screens read (Android
/// `data/catalog/PackCatalogImporter`). The catalog database belongs to the collections service; it implements this
/// and hands it to `PackManager`. Without one, `PackManager` does not mark packs as imported, so a later importer
/// still gets every installed pack once.
protocol PackCatalogImporting: Sendable {
    /// Idempotent and crash-safe: the manager calls it again for a pack until it succeeded once.
    func importPack(lang: String, sets: [PackSet], cards: [PackCard]) async throws
}

/// The pure rules of `PackCatalogImporter`, so the database implementation and its tests share them.
enum PackCatalogImportRules {
    /// Packs whose sets are the Japanese ones (`ko` and `zh-tw` borrow them, docs/packs.md). TCGdex gives them no
    /// abbreviation, but their set id is the code printed on the card (`SV2a`, `M6a`).
    static let japaneseSetLanguages: Set<String> = ["ja", "ko", "zh-tw"]

    /// The set's printed code: its abbreviation, else the set id for the Japanese-set languages.
    static func setCode(for set: PackSet, lang: String) -> String? {
        let abbreviation = set.abbreviation?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let abbreviation, !abbreviation.isEmpty { return abbreviation }
        return japaneseSetLanguages.contains(lang) ? set.id : nil
    }

    /// Sets are shared by all languages of the international prints, but a set row has one name. The name comes from
    /// the pack in the first of `preferred` (the phone's language, then English) that is installed; a set row from a
    /// scan or a backup (empty series) is always replaced.
    static func shouldReplaceSet(
        existingSeries: String?, existingLanguage: String?, newLanguage: String, preferred: [String]
    ) -> Bool {
        guard let existingLanguage, let existingSeries else { return true }
        func rank(_ language: String) -> Int { preferred.firstIndex(of: language) ?? Int.max }
        return existingSeries.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || existingLanguage == newLanguage || rank(newLanguage) < rank(existingLanguage)
    }

    /// `official ?? total ?? 0`, the printed total of a set.
    static func printedTotal(of set: PackSet) -> Int { set.official ?? set.total ?? 0 }

    /// TCGdex keeps JP prints in their own sets; every other language shares the international set.
    static func isJapaneseRegion(lang: String) -> Bool { lang == "ja" }
}
