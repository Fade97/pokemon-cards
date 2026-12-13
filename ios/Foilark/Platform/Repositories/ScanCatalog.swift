// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

/// Catalog rows for scanned cards. Port of android `data/scan/ScanCatalog.kt`.
///
/// Owned copies and review candidates point to `cards`, but until language packs fill the catalog (ADR 0003) the
/// recognition index is the only source. Its rows are inserted only where nothing is there yet, so pack data always
/// wins; the set's series and the card's rarity and type stay empty until then.
enum ScanCatalog {
    static func set(_ card: RefCard) -> CardSetEntity {
        CardSetEntity(
            id: card.setId,
            name: card.setName,
            series: "",
            language: card.lang,
            printedTotal: card.official,
            // TCGdex keeps JP prints in their own sets; every other language shares the international set.
            region: card.lang == "ja" ? .jp : .international
        )
    }

    static func card(_ card: RefCard) -> CardEntity {
        CardEntity(
            id: card.cardId,
            setId: card.setId,
            localId: card.localId,
            name: card.name,
            language: card.lang,
            rarity: nil,
            energyType: nil,
            imageUrl: card.imageUrl,
            printings: card.printings.flatMap { Printings.ofKeys($0) }
        )
    }

    /// Gap-fills the catalog for `cards`; call inside the transaction that adds what points to them.
    static func ensure(_ cards: [RefCard], in db: Database) throws {
        let dao = CatalogDao(db)
        try dao.insertSetsIfMissing(distinct(cards, by: \.setId).map(set))
        try dao.insertCardsIfMissing(distinct(cards) { CardKey(id: $0.cardId, language: $0.lang) }.map(card))
    }

    /// Kotlin `distinctBy`: the first element per key, in order.
    private static func distinct<Key: Hashable>(_ cards: [RefCard], by key: (RefCard) -> Key) -> [RefCard] {
        var seen = Set<Key>()
        return cards.filter { seen.insert(key($0)).inserted }
    }
}
