// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The catalog half of android `data/packs/PackSyncTest.kt` (`setNamesFollowThePreferredLanguage…`, set codes,
/// retiring) against `PackCatalogImporter`, plus import → query round trips.
final class PackCatalogImporterTests: XCTestCase {
    private var db: AppDatabase!

    override func setUp() async throws {
        db = try inMemoryDatabase()
    }

    private func importer(_ languages: [String]) -> PackCatalogImporter {
        PackCatalogImporter(database: db, preferredLanguages: { languages })
    }

    private func set(_ id: String) async throws -> CardSetEntity? {
        try await first(db.observeSet(id))
    }

    func testSetNamesFollowThePreferredLanguageAndCardsKeepBackupDetails() async throws {
        let importer = self.importer(["de", "en"])
        // A card from a backup import with a type the pack doesn't know.
        try await db.write { db in
            try CatalogDao(db).upsertSets([CardSetEntity(id: "sv1", name: "Backup", series: "", language: "en", printedTotal: 10, region: .international)])
            try CatalogDao(db).insertCardsIfMissing([
                CardEntity(id: "sv1-001", setId: "sv1", localId: "001", name: "n", language: "en", rarity: "Rare", energyType: .fire),
            ])
        }

        try await importer.`import`(lang: "en", sets: [try packSet("sv1")], cards: [try packCard("sv1-001")])
        let first = try await set("sv1")
        XCTAssertEqual(first?.name, "Set sv1")
        let cards = try await db.read { try CatalogDao($0).cardsInLanguage("en") }
        XCTAssertEqual(cards.map(\.energyType), [.fire])
        XCTAssertEqual(cards.map(\.rarity), ["Rare"])
        XCTAssertEqual(cards.map(\.name), ["Card 001"])

        try await importer.`import`(lang: "de", sets: [try packSet("sv1", name: "Karmesin")], cards: [try packCard("sv1-001")])
        let german = try await set("sv1")
        XCTAssertEqual(german?.name, "Karmesin")
        XCTAssertEqual(german?.language, "de")
        // English comes after German in the preference: it doesn't take the name back.
        try await importer.`import`(lang: "en", sets: [try packSet("sv1", name: "Scarlet")], cards: [try packCard("sv1-001")])
        let kept = try await set("sv1")
        XCTAssertEqual(kept?.name, "Karmesin")
    }

    func testSetCodesReachTheCatalog_JapaneseSetsUseTheirId() async throws {
        try await importer(["en"]).import(
            lang: "en", sets: [try packSet("sv1", abbreviation: " SVI "), try packSet("sv2", abbreviation: "  ")],
            cards: [try packCard("sv1-001"), try packCard("sv2-001")]
        )
        let sv1 = try await set("sv1")
        let sv2 = try await set("sv2")
        XCTAssertEqual(sv1?.code, "SVI")
        XCTAssertNil(sv2?.code)

        try await importer(["en"]).`import`(lang: "ja", sets: [try packSet("SV2a")], cards: [try packCard("SV2a-001")])
        let jp = try await set("SV2a")
        XCTAssertEqual(jp?.code, "SV2a")
        XCTAssertEqual(jp?.region, .jp)
        XCTAssertEqual(sv1?.region, .international)
    }

    func testCardsThePackDropsAreRetired_neverDeleted_andTheirCopiesStay() async throws {
        let importer = self.importer(["en"])
        try await importer.import(
            lang: "en", sets: [try packSet("sv1"), try packSet("sv2")],
            cards: [try packCard("sv1-001"), try packCard("sv1-002"), try packCard("sv2-001")]
        )
        let copy = OwnedCopyEntity(cardId: "sv1-002", cardLanguage: "en", createdAt: .epoch)
        try await db.write { try CopyDao($0).insert(copy) }

        // The next version lists neither sv1-002 nor anything of sv2.
        try await importer.`import`(lang: "en", sets: [try packSet("sv1")], cards: [try packCard("sv1-001")])

        let cards = try await db.read { try CatalogDao($0).cardsInLanguage("en") }
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0.retired) }), ["sv1-001": false, "sv1-002": true, "sv2-001": true])
        let sv1 = try await set("sv1")
        let sv2 = try await set("sv2")
        XCTAssertEqual(sv1?.retired, false)
        XCTAssertEqual(sv2?.retired, true)
        let copies = try await first(db.observeAllCopies())
        XCTAssertEqual(copies.map(\.card.retired), [true])
        // Search leaves retired cards out.
        let search = try await first(db.observeSearch(SearchTerms.parse("card")!, languages: ["en"]))
        XCTAssertEqual(search.hits.map(\.card.id), ["sv1-001"])
    }

    func testPrintingsAndNumberKeysReachTheCatalog() async throws {
        try await importer(["en"]).import(
            lang: "en", sets: [try packSet("sv1", official: 198)],
            cards: [try packCard("sv1-006", printings: ["holo", "reverse"]), try packCard("sv1-007", printings: ["bogus"]), try packCard("sv1-008")]
        )
        let cards = try await db.read { try CatalogDao($0).cardsInSet("sv1") }.sorted { $0.id < $1.id }
        XCTAssertEqual(cards.map(\.printings), [Printings.ofKeys(["reverse", "holo"]), nil, nil])
        XCTAssertEqual(cards.map(\.numberKey), ["6", "7", "8"])
        XCTAssertEqual(cards.first?.imageUrl, "https://assets.tcgdex.net/en/x/sv1-006")
        let sv1 = try await set("sv1")
        XCTAssertEqual(sv1?.printedTotal, 198)
        XCTAssertEqual(sv1?.series, "Scarlet & Violet")
    }

    func testCatalogSourceStreamsWhatThePackWrote() async throws {
        try await importer(["en"]).`import`(lang: "en", sets: [try packSet("sv1")], cards: [try packCard("sv1-001")])
        try await importer(["en"]).`import`(lang: "de", sets: [try packSet("sv1")], cards: [try packCard("sv1-001")])
        let source = DatabaseCatalogSource(database: db)
        let set = try await first(source.observeSet("sv1"))
        XCTAssertEqual(set?.id, "sv1")
        let inSet = try await first(source.observeCardsInSet("sv1"))
        XCTAssertEqual(Set(inSet.map(\.language)), ["de", "en"])
        let prints = try await first(source.observePrints("sv1-001"))
        XCTAssertEqual(prints.map(\.language), ["de", "en"])
    }
}
