// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

@testable import Foilark

/// Cards, copies and collections for the sheet tests and screenshots: the 151 set's Venusaur ex in three languages,
/// as the Android mockups (`design/screenshots/pearl-101/light-2-card-sheets.png`) show it.
enum SheetFixtures {
    static let created = Instant.parse("2026-11-17T10:00:00Z")!

    static let set = CardSetEntity(
        id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international
    )

    /// Printed in normal and holo, so the finish chips list those two first, then reverse holo and other.
    static let venusaurPrintings = Printings.of([.normal, .holo])

    static let venusaurEn = CardEntity(
        id: "sv03.5-003", setId: "sv03.5", localId: "003", name: "Venusaur ex", language: "en", energyType: .grass,
        printings: venusaurPrintings
    )
    static let venusaurDe = CardEntity(
        id: "sv03.5-003", setId: "sv03.5", localId: "003", name: "Bisaflor-ex", language: "de", energyType: .grass,
        printings: venusaurPrintings
    )
    static let venusaurFr = CardEntity(
        id: "sv03.5-003", setId: "sv03.5", localId: "003", name: "Florizarre-ex", language: "fr", energyType: .grass
    )
    static let prints = [venusaurEn, venusaurDe, venusaurFr]

    /// A holo-only rare: one printing, so a new copy starts holo.
    static let holoOnly = CardEntity(
        id: "sv03.5-006", setId: "sv03.5", localId: "006", name: "Charizard ex", language: "en", energyType: .fire,
        printings: Printings.of([.holo])
    )

    static func newCopy() -> OwnedCopyEntity { newCopyOf(venusaurEn) }

    /// A saved raw copy: lightly played, 12.50 USD, bought on 12 March 2026.
    static func savedCopy() -> OwnedCopyEntity {
        OwnedCopyEntity(
            id: 7, uuid: "copy-7", cardId: "sv03.5-003", cardLanguage: "en", quantity: 2, finish: .holo,
            condition: .lightlyPlayed, purchasePriceCents: 1250, purchaseCurrency: "USD",
            purchaseDate: LocalDate(year: 2026, month: 3, day: 12), createdAt: created
        )
    }

    /// A saved graded copy: PSA 9, 1st edition.
    static func gradedCopy() -> OwnedCopyEntity {
        OwnedCopyEntity(
            id: 8, uuid: "copy-8", cardId: "sv03.5-003", cardLanguage: "en", quantity: 1, finish: .holo,
            edition: .firstEdition, condition: nil, grader: .psa, grade: "9",
            purchasePriceCents: 8500, purchaseCurrency: "EUR", createdAt: created
        )
    }

    static let collections = [
        CollectionSummary(id: 2, name: "Trade binder", description: nil, kind: .custom, cards: 12),
        CollectionSummary(id: 3, name: "Fire binder", description: "Everything red", kind: .custom, cards: 4),
        CollectionSummary(id: 4, name: "Favourites of the whole family", description: nil, kind: .custom, cards: 30),
    ]

    static let tradeBinder = CollectionEntity(
        id: 2, uuid: "col-2", name: "Trade binder", description: "Cards I am ready to swap", kind: .custom, updatedAt: created
    )

    static func cover(_ id: String, _ number: String, _ name: String, copy: String) -> CopyWithCard {
        CopyWithCard(
            copy: OwnedCopyEntity(id: 100, uuid: copy, cardId: id, cardLanguage: "en", createdAt: created),
            card: CardEntity(id: id, setId: "sv03.5", localId: number, name: name, language: "en", energyType: .fire),
            set: set
        )
    }

    static let coverChoices = [
        cover("sv03.5-006", "006", "Charizard ex", copy: "c-1"),
        cover("sv03.5-025", "025", "Pikachu", copy: "c-2"),
        cover("sv03.5-003", "003", "Venusaur ex", copy: "c-3"),
        cover("sv03.5-004", "004", "Charmander", copy: "c-4"),
        cover("sv03.5-005", "005", "Charmeleon", copy: "c-5"),
    ]
}
