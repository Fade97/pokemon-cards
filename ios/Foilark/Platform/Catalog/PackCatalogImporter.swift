// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

/// Writes a language pack's card metadata into the catalog tables that `CatalogSource` reads. Port of android
/// `data/catalog/PackCatalogImporter.kt`. Pack rows win over the gap-filling rows from scans and backups
/// (`insert…IfMissing`), and cards a pack no longer lists are retired, never deleted, so owned copies keep their card.
///
/// Sets are shared by all languages of the international prints, but a set row has one name. The name comes from the
/// pack in the first of `preferredLanguages` (the phone's language, then English) that is installed; a set row from a
/// scan or a backup (empty series) is always replaced.
struct PackCatalogImporter: Sendable {
    let database: AppDatabase
    let preferredLanguages: @Sendable () -> [String]

    init(database: AppDatabase, preferredLanguages: @escaping @Sendable () -> [String]) {
        self.database = database
        self.preferredLanguages = preferredLanguages
    }

    /// Imports one pack in one transaction.
    func `import`(lang: String, sets: [PackSet], cards: [PackCard]) async throws {
        let preferred = preferredLanguages()
        try await database.write { db in
            try Self.`import`(lang: lang, sets: sets, cards: cards, preferredLanguages: preferred, in: db)
        }
    }

    static func `import`(lang: String, sets: [PackSet], cards: [PackCard], preferredLanguages: [String], in db: Database) throws {
        let dao = CatalogDao(db)
        var existingSets: [String: CardSetEntity] = [:]
        for chunk in sets.map(\.id).chunked(CatalogDao.maxParams) {
            for set in try dao.setsByIds(chunk) { existingSets[set.id] = set }
        }
        var rank: [String: Int] = [:]
        for (i, l) in preferredLanguages.enumerated() { rank[l] = i } // Kotlin `associate`: the last index wins
        func rankOf(_ l: String) -> Int { rank[l] ?? Int.max }
        try dao.upsertSets(
            sets.filter { s in
                guard let old = existingSets[s.id] else { return true }
                return isBlank(old.series) || old.language == lang || rankOf(lang) < rankOf(old.language)
            }.map { entity($0, lang: lang) }
        )
        // Rarity and type are not in packs yet; keep what a backup import brought.
        var existingCards: [String: CardEntity] = [:]
        for card in try dao.cardsInLanguage(lang) { existingCards[card.id] = card }
        try dao.retireCardsInLanguage(lang)
        try dao.upsertCards(cards.map { c in
            let old = existingCards[c.id]
            return CardEntity(
                id: c.id,
                setId: c.setId,
                localId: c.localId,
                name: c.name,
                language: lang,
                rarity: old?.rarity,
                energyType: old?.energyType,
                imageUrl: c.image,
                retired: false,
                printings: c.printings.flatMap { Printings.ofKeys($0) }
            )
        })
        try dao.refreshSetRetirement()
    }

    /// Packs whose sets are the Japanese ones (`ko` and `zh-tw` borrow them, docs/packs.md). TCGdex gives them no
    /// abbreviation, but their set id is the code printed on the card (`SV2a`, `M6a`).
    static let jpSetLanguages: Set<String> = ["ja", "ko", "zh-tw"]

    static func entity(_ set: PackSet, lang: String) -> CardSetEntity {
        let abbreviation = set.abbreviation?.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = (abbreviation?.isEmpty == false ? abbreviation : nil) ?? (jpSetLanguages.contains(lang) ? set.id : nil)
        return CardSetEntity(
            id: set.id,
            name: set.name,
            series: set.serieName ?? "",
            language: lang,
            printedTotal: set.official ?? set.total ?? 0,
            // TCGdex keeps JP prints in their own sets; every other language shares the international set.
            region: lang == "ja" ? .jp : .international,
            retired: false,
            code: code
        )
    }

    /// Kotlin `isBlank`: empty or only whitespace.
    private static func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }
}
