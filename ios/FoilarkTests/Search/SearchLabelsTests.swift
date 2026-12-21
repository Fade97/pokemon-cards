// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The strings of the search screen: the catalog has every key, plurals pick the right form, and the built labels read
/// as the Android ones do.
final class SearchLabelsTests: XCTestCase {
    private let en = Locale(identifier: "en")

    func testEveryKeyOfTheScreenIsInTheCatalog() {
        let keys = [
            "search_title", "search_field", "search_clear", "search_scope", "search_hint",
            "search_hint_examples_1", "search_hint_examples_2", "search_hint_examples_3", "search_hint_examples_4",
            "search_hint_narrow", "search_hint_narrow_examples_1", "search_hint_narrow_examples_2",
            "search_loading", "search_none_title", "search_none_hint", "search_none_scan", "search_failed",
            "search_no_languages", "search_choose_languages", "search_show_more", "review_set_language",
            "collections_and", "packs_retry",
        ]
        for key in keys {
            XCTAssertNotEqual(NSLocalizedString(key, value: "MISSING", comment: ""), "MISSING", "\(key) is not in Localizable.xcstrings")
        }
    }

    func testAndroidTexts() {
        XCTAssertEqual(String(localized: "search_title"), "Find a card")
        XCTAssertEqual(String(localized: "search_field"), "Name, set or number")
        XCTAssertEqual(String(localized: "search_none_title"), "No cards found")
        XCTAssertEqual(String(localized: "search_loading"), "Searching…")
        XCTAssertEqual(NSLocalizedString("search_hint_examples_4", comment: ""), "025/165")
        XCTAssertEqual(NSLocalizedString("search_hint_narrow_examples_2", comment: ""), "30C 25")
    }

    // MARK: Plurals

    func testSearchCount() {
        XCTAssertEqual(SearchLabels.plural("search_count", 1), "1 card")
        XCTAssertEqual(SearchLabels.plural("search_count", 2), "2 cards")
        XCTAssertEqual(SearchLabels.plural("search_count", 0), "0 cards")
    }

    func testSearchMore() {
        XCTAssertEqual(SearchLabels.plural("search_more", 1), "Showing the first 1 card")
        XCTAssertEqual(SearchLabels.plural("search_more", 50), "Showing the first 50 cards")
    }

    func testOwnedCopies() {
        XCTAssertEqual(SearchLabels.plural("card_owned_copies", 1), "1 copy in your collection")
        XCTAssertEqual(SearchLabels.plural("card_owned_copies", 3), "3 copies in your collection")
    }

    func testCountLineIsReplacedWhileTheResultsAreStale() {
        XCTAssertEqual(SearchLabels.count(hitCount: 4, more: false, stale: true), "Searching…")
        XCTAssertEqual(SearchLabels.count(hitCount: 4, more: false, stale: false), "4 cards")
        XCTAssertEqual(SearchLabels.count(hitCount: 50, more: true, stale: false), "Showing the first 50 cards")
        XCTAssertEqual(SearchLabels.count(hitCount: 50, more: true, stale: true), "Searching…", "no count for text the field no longer holds (#250)")
    }

    // MARK: Languages

    func testLanguageName() {
        XCTAssertEqual(SearchLabels.languageName("en", locale: en), "English")
        XCTAssertEqual(SearchLabels.languageName("de", locale: en), "German")
        XCTAssertEqual(SearchLabels.languageName("ja", locale: en), "Japanese")
        XCTAssertEqual(SearchLabels.languageName("de", locale: Locale(identifier: "de")), "Deutsch")
    }

    func testLanguageList() {
        XCTAssertEqual(SearchLabels.languageList([], and: "and", locale: en), "")
        XCTAssertEqual(SearchLabels.languageList(["en"], and: "and", locale: en), "English")
        XCTAssertEqual(SearchLabels.languageList(["en", "de"], and: "and", locale: en), "English and German")
        XCTAssertEqual(SearchLabels.languageList(["en", "de", "ja"], and: "and", locale: en), "English, German and Japanese")
    }

    func testScopeNamesUpToTwoLanguagesThenCountsThem() {
        XCTAssertEqual(SearchLabels.scope(["en"]), "Searches the English cards on this device.")
        XCTAssertEqual(SearchLabels.scope(["de", "en"]), "Searches the German and English cards on this device.")
        XCTAssertEqual(SearchLabels.scope(["de", "en", "ja"]), "Searches the cards of 3 languages on this device.")
        XCTAssertEqual(SearchLabels.scopeNames(["de", "en", "ja"]), "Searches the German, English and Japanese cards on this device.")
    }

    // MARK: Rows

    func testSetAndLanguage() {
        XCTAssertEqual(SearchLabels.setAndLanguage(setName: "151", language: "en"), "151, English")
        XCTAssertEqual(SearchLabels.setAndLanguage(setName: nil, language: "de"), "German")
    }

    func testSpokenRowNamesNumberNameSetLanguageAndCopies() {
        let card = CardEntity(id: "sv03.5-025", setId: "sv03.5", localId: "025", name: "Pikachu", language: "en")
        XCTAssertEqual(
            SearchLabels.spoken(CardSearchHit(card: card, setName: "151", printedTotal: 165, owned: 1)),
            "Number 025 of 165, Pikachu, 151, English, 1 copy in your collection"
        )
        XCTAssertEqual(
            SearchLabels.spoken(CardSearchHit(card: card, setName: nil, printedTotal: nil, owned: 0)),
            "025, Pikachu, English"
        )
    }
}

/// `SearchNavigation.kt`: where the tab leads.
@MainActor
final class SearchNavigationTests: XCTestCase {
    func testAResultOpensInsideTheSearchTab() {
        let router = AppRouter(selectedTab: .search)
        SearchNavigation.openCard(cardId: "base1-4", language: "en", router: router)
        XCTAssertEqual(router[path: .search], [.searchCard(cardId: "base1-4", language: "en")])
        XCTAssertEqual(router.selectedTab, .search, "the tab bar stays on Search")
        XCTAssertEqual(router.currentRoute.path, "search/card/base1-4/en")
        XCTAssertTrue(router.popBack(), "Back returns to the results")
        XCTAssertEqual(router.currentRoute, .searchHome)
    }

    func testChoosingLanguagesOpensSettingsAndScanningOpensScan() {
        let router = AppRouter(selectedTab: .search)
        SearchNavigation.openLanguages(router: router)
        XCTAssertEqual(router.selectedTab, .settings)
        SearchNavigation.openScan(router: router)
        XCTAssertEqual(router.selectedTab, .scan)
    }

    func testWithoutARouterNothingHappens() {
        SearchNavigation.openCard(cardId: "a", language: "en", router: nil)
        SearchNavigation.openScan(router: nil)
        SearchNavigation.openLanguages(router: nil)
    }
}
