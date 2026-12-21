// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import FoilarkCore

/// Port of android `data/search/CardSearchTest.kt` (`SearchTermsTest` and `CardSearchTest`). The Kotlin tests run the
/// Room SQL; these run the same cases through `CardSearch`, the Swift mirror of that SQL.
final class SearchTermsTests: XCTestCase {
    func testParseNameOnly() {
        XCTAssertEqual(SearchTerms.parse("  Pikachu "), SearchTerms(text: "Pikachu", number: nil, both: false))
        XCTAssertEqual(SearchTerms.parse("Mr.  Mime"), SearchTerms(text: "Mr. Mime", number: nil, both: false))
    }

    func testParseANumberAloneMatchesTheNumberOrANameLike151() {
        XCTAssertEqual(SearchTerms.parse("151"), SearchTerms(text: "151", number: "151", both: false))
        XCTAssertEqual(SearchTerms.parse("025/165"), SearchTerms(text: "025/165", number: "25", both: false, total: 165))
        XCTAssertEqual(SearchTerms.parse("#6"), SearchTerms(text: "#6", number: "6", both: false))
        XCTAssertEqual(SearchTerms.parse("tg05"), SearchTerms(text: "tg05", number: "TG05", both: false))
    }

    func testParseANumberAfterANameNeedsBoth() {
        XCTAssertEqual(SearchTerms.parse("Charizard ex 199/165"), SearchTerms(text: "Charizard ex", number: "199", both: true, total: 165))
        XCTAssertNil(SearchTerms.totalOf("199/"))
    }

    func testParseNothingOrNoNumber() {
        XCTAssertNil(SearchTerms.parse("   "))
        XCTAssertNil(SearchTerms.numberOf("ex"))
        XCTAssertNil(SearchTerms.numberOf("2.5"))
        XCTAssertEqual(SearchTerms.numberOf("000"), "")
    }

    func testEscapeLikeKeepsWildcardsLiteral() {
        XCTAssertEqual(SearchTerms.escapeLike("100%"), "100\\%")
        XCTAssertEqual(SearchTerms.escapeLike("a_b\\"), "a\\_b\\\\")
    }

    func testLikePatternIsSqlitesLike() {
        XCTAssertTrue(LikePattern("%pika%").matches("Pikachu"))
        XCTAssertTrue(LikePattern("pika%").matches("PIKACHU"))
        XCTAssertFalse(LikePattern("pika%").matches("Raichu"))
        XCTAssertTrue(LikePattern("%100\\%%").matches("Pikachu 100%"))
        XCTAssertFalse(LikePattern("%100\\%%").matches("Pikachu 100"))
        XCTAssertTrue(LikePattern("%\\_%").matches("a_b"))
        XCTAssertFalse(LikePattern("%\\_%").matches("ab"))
        XCTAssertTrue(LikePattern("p_ka%").matches("pika"))
        // ASCII only, as SQLite without ICU: a non-ASCII letter matches its own case only.
        XCTAssertFalse(LikePattern("%é%").matches("É"))
    }
}

final class CardSearchTests: XCTestCase {
    private func named(_ base: CardEntity, _ name: String) -> CardEntity {
        var c = base
        c.name = name
        return c
    }

    /// Room upsert: replaces a print with the same key in place, appends new ones.
    private func upsert(_ base: [CardEntity], _ cards: [CardEntity]) -> [CardEntity] {
        var out = base
        for card in cards {
            if let i = out.firstIndex(where: { $0.key == card.key }) { out[i] = card } else { out.append(card) }
        }
        return out
    }

    private var seeded: [CardEntity] {
        upsert(fxCatalogCards, [
            named(fxCard("sv03.5-025", "sv03.5", "025", "en"), "Pikachu"),
            named(fxCard("sv03.5-025", "sv03.5", "025", "de"), "Pikachu"),
            named(fxCard("sv03.5-006", "sv03.5", "006", "en"), "Charmeleon"),
            named(fxCard("sv03.5-180", "sv03.5", "180", "en"), "Pikachu 100%"),
        ])
    }

    private func find(
        _ input: String, _ catalog: SearchCatalog, languages: Set<String> = ["en", "de"], limit: Int = CardSearch.page
    ) -> SearchPage {
        CardSearch.search(SearchTerms.parse(input)!, in: catalog, languages: languages, limit: limit)
    }

    private func ids(_ page: SearchPage) -> [String] { page.hits.map(\.card.id) }

    /// #220: a set whose name ends in a number is found as the set, not as that card number.
    func testASetNameEndingInANumberFindsTheWholeSet() {
        let sets = fxCatalogSets + [CardSetEntity(id: "pop5", name: "POP Series 5", series: "POP", language: "en", printedTotal: 17, region: .international)]
        let cards = upsert(seeded, [named(fxCard("pop5-1", "pop5", "1", "en"), "Ho-Oh"), named(fxCard("pop5-5", "pop5", "5", "en"), "Pikachu")])
        let catalog = SearchCatalog(sets: sets, cards: cards)
        let query = "pop  series 5"
        let set = CardSearch.search(SearchTerms.parse(query)!, in: catalog, languages: ["en"], query: query)
        XCTAssertEqual(Set(ids(set)), ["pop5-1", "pop5-5"])
        // A name with a number is still both: Pikachu number 25 only.
        let pika = CardSearch.search(SearchTerms.parse("Pikachu 25")!, in: catalog, languages: ["en"], query: "Pikachu 25")
        XCTAssertEqual(ids(pika), ["sv03.5-025"])
    }

    /// #241: the set code printed on the card finds the set, alone or with a number, in any case.
    func testASetCodeFindsItsSetsAloneOrWithANumber() {
        let sets = fxCatalogSets + [
            CardSetEntity(id: "30th", name: "30th Celebration", series: "MEG", language: "en", printedTotal: 128, region: .international, code: "30C"),
            CardSetEntity(id: "30th-c", name: "30th Classic Collection", series: "MEG", language: "en", printedTotal: 30, region: .international, code: "30C"),
        ]
        let cards = upsert(seeded, [
            named(fxCard("30th-001", "30th", "001", "en"), "Bulbasaur"),
            named(fxCard("30th-025", "30th", "025", "en"), "Pikachu"),
            named(fxCard("30th-c-025", "30th-c", "025", "en"), "Charizard"),
        ])
        let catalog = SearchCatalog(sets: sets, cards: cards)
        XCTAssertEqual(Set(ids(find("30C", catalog))), ["30th-001", "30th-025", "30th-c-025"])
        XCTAssertEqual(Set(ids(find("30c 25", catalog))), ["30th-025", "30th-c-025"])
        XCTAssertEqual(Set(ids(find("30C 025/128", catalog))), ["30th-025"])
        // A name is still a name: the 30C Pikachu is found with the others, not the whole set.
        XCTAssertEqual(Set(ids(find("Pikachu", catalog, languages: ["en"]))), ["sv03.5-025", "sv03.5-180", "30th-025"])
    }

    func testByNameCaseInsensitiveOnlyInTheGivenLanguages() {
        let hits = find("pika", SearchCatalog(sets: fxCatalogSets, cards: seeded), languages: ["en"]).hits
        XCTAssertEqual(hits.map(\.card.id), ["sv03.5-025", "sv03.5-180"])
        XCTAssertTrue(hits.allSatisfy { $0.card.language == "en" })
        XCTAssertEqual(hits.first?.setName, "151")
        XCTAssertEqual(hits.first?.printedTotal, 165)
    }

    func testByNumberIgnoresLeadingZerosAndTheTotalNumberMatchesFirst() {
        let hits = find("6/165", SearchCatalog(sets: fxCatalogSets, cards: seeded)).hits
        XCTAssertEqual(hits.map { [$0.card.id, $0.card.language] }, [["sv03.5-006", "de"], ["sv03.5-006", "en"]])
    }

    func testATypedTotalKeepsOnlySetsOfThatSize() {
        let catalog = SearchCatalog(sets: fxCatalogSets, cards: seeded)
        XCTAssertEqual(find("6/165", catalog).hits.count, 2)
        XCTAssertTrue(find("6/102", catalog).hits.isEmpty)
    }

    func testASetNameAndANumberAloneBothMatch() {
        // "151" is the set name of every seeded card; no card has number 151.
        XCTAssertEqual(find("151", SearchCatalog(sets: fxCatalogSets, cards: seeded)).hits.count, 6)
    }

    func testNameAndNumberTogetherNarrowToOneCard() {
        XCTAssertEqual(ids(find("pikachu 25", SearchCatalog(sets: fxCatalogSets, cards: seeded), languages: ["en"])), ["sv03.5-025"])
    }

    func testWildcardsInTheTextAreLiteral() {
        let catalog = SearchCatalog(sets: fxCatalogSets, cards: seeded)
        XCTAssertEqual(ids(find("100%", catalog)), ["sv03.5-180"])
        XCTAssertTrue(find("_", catalog).hits.isEmpty)
    }

    func testRetiredCardsAreLeftOutNoMatchIsEmpty() {
        let retired = seeded.map { c -> CardEntity in
            var c = c
            if c.language == "de" { c.retired = true }
            return c
        }
        let catalog = SearchCatalog(sets: fxCatalogSets, cards: retired)
        XCTAssertTrue(find("pikachu", catalog, languages: ["de"]).hits.isEmpty)
        XCTAssertTrue(find("mewtwo", catalog).hits.isEmpty)
    }

    func testCountsOwnedCopiesOfThatPrintAndSaysWhenThePageIsFull() {
        let catalog = SearchCatalog(sets: fxCatalogSets, cards: seeded, owned: [CardKey(id: "sv03.5-025", language: "de"): 2])
        let hits = Dictionary(uniqueKeysWithValues: find("pikachu 25", catalog).hits.map { ($0.card.language, $0) })
        XCTAssertEqual(hits["de"]?.owned, 2)
        XCTAssertEqual(hits["en"]?.owned, 0)

        let page = find("151", catalog, limit: 2)
        XCTAssertEqual(page.hits.count, 2)
        XCTAssertTrue(page.more)
        XCTAssertFalse(find("pikachu 25", catalog, limit: 2).more)
    }

    private var mixed: (sets: [CardSetEntity], cards: [CardEntity]) {
        let sets = fxCatalogSets + [
            CardSetEntity(id: "swsh", name: "Sword & Shield", series: "SWSH", language: "en", printedTotal: 202, region: .international),
            CardSetEntity(id: "xy", name: "Pikachu World Collection 25", series: "XY", language: "en", printedTotal: 146, region: .international),
        ]
        var old = named(fxCard("xy-old", "xy", "07", "en"), "Old Pikachu")
        old.retired = true
        let cards = upsert(fxCatalogCards, [
            named(fxCard("sv03.5-025", "sv03.5", "025", "en"), "Pikachu"),
            named(fxCard("sv03.5-025", "sv03.5", "025", "de"), "Pikachu"),
            named(fxCard("sv03.5-026", "sv03.5", "026", "en"), "Raichu"),
            named(fxCard("sv03.5-199", "sv03.5", "199", "en"), "Charizard ex"),
            named(fxCard("sv03.5-180", "sv03.5", "180", "en"), "Pikachu 100%"),
            named(fxCard("swsh-025", "swsh", "025", "en"), "Pikachu"),
            named(fxCard("swsh-151", "swsh", "151", "en"), "Flying Pikachu"),
            named(fxCard("swsh-199", "swsh", "199", "en"), "Pikachu ex"),
            named(fxCard("xy-125", "xy", "125", "en"), "Detective Pikachu 25"),
            named(fxCard("xy-tg25b", "xy", "TG25b", "en"), "Surfing Pikachu"),
            named(fxCard("xy-006", "xy", "006", "en"), "Charmander"),
            old,
            named(fxCard("SV2a-025", "SV2a", "025", "ja"), "ピカチュウ"),
        ])
        return (sets, cards)
    }

    func testNumberMatchesFirstThenNamesStartingWithTheTextThenByNameSetAndLanguage() {
        let catalog = SearchCatalog(sets: mixed.sets, cards: mixed.cards)
        let hits = find("25", catalog).hits.map { "\($0.card.language)/\($0.card.id)" }
        // Number 25 first (by name, set name, language), then "25" in a card or set name (by card name).
        XCTAssertEqual(hits, ["de/sv03.5-025", "en/sv03.5-025", "en/swsh-025", "en/xy-006", "en/xy-125", "en/xy-tg25b"])
    }

    /// #221: among equally good matches, owned names come first, and within a name, owned prints.
    func testOwnedNamesAndPrintsComeFirstWithoutBeatingABetterMatch() {
        let owned: [CardKey: Int] = [CardKey(id: "sv03.5-025", language: "de"): 3, CardKey(id: "swsh-025", language: "en"): 1]
        let catalog = SearchCatalog(sets: mixed.sets, cards: mixed.cards, owned: owned)
        let hits = find("pi", catalog).hits.map { "\($0.card.language)/\($0.card.id)" }
        // Names starting with "pi" first; the owned name "Pikachu" leads them, and within it the owned prints
        // (DE 151, then the owned Sword & Shield print) come before the unowned EN 151.
        XCTAssertEqual(Array(hits.prefix(5)), ["de/sv03.5-025", "en/swsh-025", "en/sv03.5-025", "en/sv03.5-180", "en/swsh-199"])
        // Names that only contain it come after every prefix match.
        XCTAssertEqual(Array(hits.suffix(3)), ["en/xy-125", "en/swsh-151", "en/xy-tg25b"])
    }
}
