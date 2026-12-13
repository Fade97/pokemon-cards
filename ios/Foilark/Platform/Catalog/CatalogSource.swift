// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// Card metadata (sets, cards in each language) as the collection screens need it. Port of android
/// `data/catalog/CatalogSource.kt`: the catalog comes from the language packs that `PackCatalogImporter` writes.
protocol CatalogSource: Sendable {
    func observeSet(_ setId: String) -> AsyncStream<CardSetEntity?>

    /// Every print of every card in the set, all languages.
    func observeCardsInSet(_ setId: String) -> AsyncStream<[CardEntity]>

    /// One card in every language the catalog has it in.
    func observePrints(_ cardId: String) -> AsyncStream<[CardEntity]>
}

/// Android `RoomCatalogSource`: the catalog tables of the app database.
struct DatabaseCatalogSource: CatalogSource {
    let database: AppDatabase

    func observeSet(_ setId: String) -> AsyncStream<CardSetEntity?> { database.observeSet(setId) }

    func observeCardsInSet(_ setId: String) -> AsyncStream<[CardEntity]> { database.observeCardsInSet(setId) }

    func observePrints(_ cardId: String) -> AsyncStream<[CardEntity]> { database.observeCardPrints(cardId) }
}
