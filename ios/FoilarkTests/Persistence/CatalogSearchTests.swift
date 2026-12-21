// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of the database tests of android `data/search/CardSearchTest.kt`, plus a check that the SQL and FoilarkCore's
/// `CardSearch` (the same filter and order in Swift) return the same pages.
final class CatalogSearchTests: XCTestCase {
    private var db: AppDatabase!

    override func setUp() async throws {
        db = try inMemoryDatabase()
    }

    private func seed() async throws {
        try await db.seedCatalog()
        try await db.write { db in
            try CatalogDao(db).upsertCards([
                card("sv03.5-025", "sv03.5", "025", "en").named("Pikachu"),
                card("sv03.5-025", "sv03.5", "025", "de").named("Pikachu"),
                card("sv03.5-006", "sv03.5", "006", "en").named("Charmeleon"),
                card("sv03.5-180", "sv03.5", "180", "en").named("Pikachu 100%"),
            ])
        }
    }

    private func find(_ input: String, _ languages: [String] = ["en", "de"], limit: Int = CardSearch.page, query: String? = nil) async throws -> SearchPage {
        try await first(db.observeSearch(SearchTerms.parse(input)!, languages: languages, limit: limit, query: query))
    }

    private func ids(_ page: SearchPage) -> Set<String> { Set(page.hits.map(\.card.id)) }

    // Review d5a: a catalog that can't be read ends the throwing search with the error, not as an empty success.
    func testAnUnreadableCatalogEndsTheThrowingSearchWithItsError() async throws {
        try await seed()
        let store = GRDBCollectionStore(database: db)
        let ok = store.observeSearchThrowing(SearchTerms.parse("Pikachu")!, languages: ["en"], limit: 10, query: nil)
        var okIterator = ok.makeAsyncIterator()
        let page = try await okIterator.next()
        XCTAssertEqual(page?.hits.contains { $0.card.id == "sv03.5-025" }, true)

        // The search counts owned copies; a table that is gone stands in for a damaged database.
        try await db.execute(sql: "DROP TABLE scan_session_copies")
        try await db.execute(sql: "DROP TABLE collection_copies")
        try await db.execute(sql: "DROP TABLE owned_copies")
        let broken = store.observeSearchThrowing(SearchTerms.parse("Pikachu")!, languages: ["en"], limit: 10, query: nil)
        do {
            for try await _ in broken {}
            XCTFail("the read failure must reach the consumer")
        } catch {
            XCTAssertFalse(error is CancellationError)
        }
    }

    /// #220: a set whose name ends in a number is found as the set, not as that card number.
    func testASetNameEndingInANumberFindsTheWholeSet() async throws {
        try await seed()
        try await db.write { db in
            try CatalogDao(db).insertSetsIfMissing([
                CardSetEntity(id: "pop5", name: "POP Series 5", series: "POP", language: "en", printedTotal: 17, region: .international),
            ])
            try CatalogDao(db).upsertCards([card("pop5-1", "pop5", "1", "en").named("Ho-Oh"), card("pop5-5", "pop5", "5", "en").named("Pikachu")])
        }
        let query = "pop  series 5"
        let set = try await find(query, ["en"], query: query)
        XCTAssertEqual(ids(set), ["pop5-1", "pop5-5"])
        // A name with a number is still both: Pikachu number 25 only.
        let pika = try await find("Pikachu 25", ["en"], query: "Pikachu 25")
        XCTAssertEqual(pika.hits.map(\.card.id), ["sv03.5-025"])
    }

    /// #241: the set code printed on the card finds the set, alone or with a number, in any case.
    func testASetCodeFindsItsSets_aloneOrWithANumber() async throws {
        try await seed()
        try await db.write { db in
            try CatalogDao(db).insertSetsIfMissing([
                CardSetEntity(id: "30th", name: "30th Celebration", series: "MEG", language: "en", printedTotal: 128, region: .international, code: "30C"),
                CardSetEntity(id: "30th-c", name: "30th Classic Collection", series: "MEG", language: "en", printedTotal: 30, region: .international, code: "30C"),
            ])
            try CatalogDao(db).upsertCards([
                card("30th-001", "30th", "001", "en").named("Bulbasaur"),
                card("30th-025", "30th", "025", "en").named("Pikachu"),
                card("30th-c-025", "30th-c", "025", "en").named("Charizard"),
            ])
        }
        let all = try await find("30C")
        XCTAssertEqual(ids(all), ["30th-001", "30th-025", "30th-c-025"])
        let both = try await find("30c 25")
        XCTAssertEqual(ids(both), ["30th-025", "30th-c-025"])
        let sized = try await find("30C 025/128")
        XCTAssertEqual(ids(sized), ["30th-025"])
        // A name is still a name: the 30C Pikachu is found with the others, not the whole set.
        let name = try await find("Pikachu", ["en"])
        XCTAssertEqual(ids(name), ["sv03.5-025", "sv03.5-180", "30th-025"])
    }

    func testByName_caseInsensitive_onlyInTheGivenLanguages() async throws {
        try await seed()
        let hits = try await find("pika", ["en"]).hits
        XCTAssertEqual(hits.map(\.card.id), ["sv03.5-025", "sv03.5-180"])
        XCTAssertTrue(hits.allSatisfy { $0.card.language == "en" })
        XCTAssertEqual(hits.first?.setName, "151")
        XCTAssertEqual(hits.first?.printedTotal, 165)
    }

    func testByNumber_ignoresLeadingZerosAndTheTotal_numberMatchesFirst() async throws {
        try await seed()
        let hits = try await find("6/165").hits
        XCTAssertEqual(hits.map { "\($0.card.id)/\($0.card.language)" }, ["sv03.5-006/de", "sv03.5-006/en"])
    }

    func testATypedTotalKeepsOnlySetsOfThatSize() async throws {
        try await seed()
        let right = try await find("6/165")
        XCTAssertEqual(right.hits.count, 2)
        let wrong = try await find("6/102")
        XCTAssertTrue(wrong.hits.isEmpty)
    }

    func testASetNameAndANumberAloneBothMatch() async throws {
        try await seed()
        // "151" is the set name of every seeded card; no card has number 151.
        let hits = try await find("151")
        XCTAssertEqual(hits.hits.count, 6)
    }

    func testNameAndNumberTogether_narrowToOneCard() async throws {
        try await seed()
        let hits = try await find("pikachu 25", ["en"])
        XCTAssertEqual(hits.hits.map(\.card.id), ["sv03.5-025"])
    }

    func testWildcardsInTheTextAreLiteral() async throws {
        try await seed()
        let percent = try await find("100%")
        XCTAssertEqual(percent.hits.map(\.card.id), ["sv03.5-180"])
        let underscore = try await find("_")
        XCTAssertTrue(underscore.hits.isEmpty)
    }

    func testRetiredCardsAreLeftOut_noMatchIsEmpty() async throws {
        try await seed()
        try await db.write { try CatalogDao($0).retireCardsInLanguage("de") }
        let retired = try await find("pikachu", ["de"])
        XCTAssertTrue(retired.hits.isEmpty)
        let none = try await find("mewtwo")
        XCTAssertTrue(none.hits.isEmpty)
    }

    func testCountsOwnedCopiesOfThatPrint_andSaysWhenThePageIsFull() async throws {
        try await seed()
        let copy = OwnedCopyEntity(cardId: "sv03.5-025", cardLanguage: "de", quantity: 2, createdAt: .epoch)
        try await db.write { try CopyDao($0).insert(copy) }
        let hits = try await find("pikachu 25").hits
        XCTAssertEqual(hits.first { $0.card.language == "de" }?.owned, 2)
        XCTAssertEqual(hits.first { $0.card.language == "en" }?.owned, 0)

        let page = try await find("151", limit: 2)
        XCTAssertEqual(page.hits.count, 2)
        XCTAssertTrue(page.more)
        let small = try await find("pikachu 25", limit: 2)
        XCTAssertFalse(small.more)
    }

    func testNumberMatchesFirst_thenNamesStartingWithTheText_thenByNameSetAndLanguage() async throws {
        try await seedMixed()
        let hits = try await find("25").hits.map { "\($0.card.language)/\($0.card.id)" }
        XCTAssertEqual(hits, ["de/sv03.5-025", "en/sv03.5-025", "en/swsh-025", "en/xy-006", "en/xy-125", "en/xy-tg25b"])
    }

    /// A search shows the new owned count when a copy is added (Room's search `Flow` follows `owned_copies`).
    func testSearchFollowsOwnedCopies() async throws {
        try await seed()
        var pages = db.observeSearch(SearchTerms.parse("pikachu 25")!, languages: ["de"]).makeAsyncIterator()
        let before = await pages.next()
        XCTAssertEqual(before?.hits.map(\.owned), [0])
        let copy = OwnedCopyEntity(cardId: "sv03.5-025", cardLanguage: "de", quantity: 3, createdAt: .epoch)
        try await db.write { try CopyDao($0).insert(copy) }
        let after = await pages.next()
        XCTAssertEqual(after?.hits.map(\.owned), [3])
    }

    /// The SQL and FoilarkCore's `CardSearch.search` agree on every query shape, page size and language set (the
    /// queries of Kotlin `sameHitsInTheSameOrderAsTheQueryBefore124`).
    func testSqlAndCoreCardSearchReturnTheSamePages() async throws {
        try await seedMixed()
        let owned = [
            OwnedCopyEntity(cardId: "sv03.5-025", cardLanguage: "de", quantity: 2, createdAt: .epoch),
            OwnedCopyEntity(cardId: "sv03.5-025", cardLanguage: "de", quantity: 1, createdAt: .epoch),
            OwnedCopyEntity(cardId: "swsh-025", cardLanguage: "en", quantity: 1, createdAt: .epoch),
        ]
        let catalog = try await db.write { db in
            for copy in owned { try CopyDao(db).insert(copy) }
            let dao = CatalogDao(db)
            let sets = try dao.setsByIds(["sv03.5", "SV2a", "swsh", "xy"])
            let cards = try ["en", "de", "ja"].flatMap { try dao.cardsInLanguage($0) }
            var counts: [CardKey: Int] = [:]
            for copy in try CopyDao(db).all() { counts[copy.cardKey, default: 0] += copy.quantity }
            return SearchCatalog(sets: sets, cards: cards, owned: counts)
        }
        let queries = [
            "p", "pi", "pikachu", "PIKACHU", "chu", "1", "15", "151", "0", "02", "025", "025/", "025/165", "25/202",
            "pikachu 25", "pikachu 025/165", "151 25", "mewthree", "tg25b", "tg", "100%", "_", "world", "ex", "Ex 199",
            "#6", "000", "Pikachu World Collection 25",
        ]
        for languages in [["de", "en"], ["de", "en", "ja"], ["ja"]] {
            for query in queries {
                for limit in [CardSearch.page, 2] {
                    let terms = SearchTerms.parse(query)!
                    let sql = try await find(query, languages, limit: limit, query: query)
                    let core = CardSearch.search(terms, in: catalog, languages: Set(languages), limit: limit, query: query)
                    XCTAssertEqual(sql.hits, core.hits, "\(query) \(languages) \(limit)")
                    XCTAssertEqual(sql.more, core.more, "\(query) \(languages) \(limit)")
                }
            }
        }
    }

    private func seedMixed() async throws {
        try await db.seedCatalog()
        try await db.write { db in
            let dao = CatalogDao(db)
            try dao.upsertSets([
                CardSetEntity(id: "swsh", name: "Sword & Shield", series: "SWSH", language: "en", printedTotal: 202, region: .international),
                CardSetEntity(id: "xy", name: "Pikachu World Collection 25", series: "XY", language: "en", printedTotal: 146, region: .international),
            ])
            var old = card("xy-old", "xy", "07", "en").named("Old Pikachu")
            old.retired = true
            try dao.upsertCards([
                card("sv03.5-025", "sv03.5", "025", "en").named("Pikachu"),
                card("sv03.5-025", "sv03.5", "025", "de").named("Pikachu"),
                card("sv03.5-026", "sv03.5", "026", "en").named("Raichu"),
                card("sv03.5-199", "sv03.5", "199", "en").named("Charizard ex"),
                card("sv03.5-180", "sv03.5", "180", "en").named("Pikachu 100%"),
                card("swsh-025", "swsh", "025", "en").named("Pikachu"),
                card("swsh-151", "swsh", "151", "en").named("Flying Pikachu"),
                card("swsh-199", "swsh", "199", "en").named("Pikachu ex"),
                card("xy-125", "xy", "125", "en").named("Detective Pikachu 25"),
                card("xy-tg25b", "xy", "TG25b", "en").named("Surfing Pikachu"),
                card("xy-006", "xy", "006", "en").named("Charmander"),
                old,
                card("SV2a-025", "SV2a", "025", "ja").named("ピカチュウ"),
            ])
        }
    }
}
