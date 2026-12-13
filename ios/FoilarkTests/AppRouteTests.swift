// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@testable import Foilark

/// One of every route, with the Android route string it must encode to (`CardIndexApp.kt`, `CollectionsRoutes`,
/// `SearchRoutes`).
let routeTable: [(AppRoute, String)] = [
    (.scanHome, "scan/home"),
    (.lab, "lab"),
    (.review, "review"),
    (.reviewPick(itemId: 42, query: "25/102"), "review/pick/42?query=25%2F102"),
    (.reviewPick(itemId: 7, query: ""), "review/pick/7?query="),
    (.collectionsHome, "collections/home"),
    (.set(setId: "sv3pt5", languages: []), "collections/set/sv3pt5"),
    (.set(setId: "sv3pt5", languages: ["de", "en"]), "collections/set/sv3pt5?languages=de%2Cen"),
    (.collectionsCard(cardId: "base1-4", language: "en"), "collections/card/base1-4/en"),
    (.collection(id: 12), "collections/collection/12"),
    (.collection(id: AppRoute.allCards), "collections/collection/-1"),
    (.wishlist, "collections/wishlist"),
    (.searchHome, "search/home"),
    (.searchCard(cardId: "swsh1-25", language: "de"), "search/card/swsh1-25/de"),
    (.settingsHome, "settings/home"),
    (.consent, "contribute/consent"),
    (.contributions, "contribute/mine"),
    (.design, "design"),
    (.licenses, "settings/licenses"),
    (.languagePicker, "packs/picker"),
]

final class AppRouteTests: XCTestCase {
    func testPathsAreTheAndroidRouteStrings() {
        for (route, path) in routeTable {
            XCTAssertEqual(route.path, path, "\(route)")
        }
    }

    func testEveryRouteDecodesFromItsPath() {
        for (route, path) in routeTable {
            XCTAssertEqual(AppRoute(path: path), route, path)
        }
    }

    func testEveryRouteSurvivesCodable() throws {
        let routes = routeTable.map { $0.0 }
        let data = try JSONEncoder().encode(routes)
        XCTAssertEqual(try JSONDecoder().decode([AppRoute].self, from: data), routes)
    }

    /// Android sorts the languages when it builds the set route (#218), so the same choice is the same route.
    func testSetLanguagesAreEncodedAndDecodedSorted() {
        let route = AppRoute.set(setId: "sv1", languages: ["fr", "de", "en"])
        XCTAssertEqual(route.path, "collections/set/sv1?languages=de%2Cen%2Cfr")
        XCTAssertEqual(AppRoute(path: "collections/set/sv1?languages=fr,de"), .set(setId: "sv1", languages: ["de", "fr"]))
        XCTAssertEqual(AppRoute(path: "collections/set/sv1?languages="), .set(setId: "sv1", languages: []))
    }

    /// Arguments are escaped like `android.net.Uri.encode`: letters, digits and `_-!.~'()*` stay, the rest is %XX.
    func testArgumentsArePercentEncodedLikeUriEncode() {
        XCTAssertEqual(AppRoute.encode("a-b_c.d~e!f'g(h)i*j"), "a-b_c.d~e!f'g(h)i*j")
        XCTAssertEqual(AppRoute.encode("a b/c,d?e&f=g#h"), "a%20b%2Fc%2Cd%3Fe%26f%3Dg%23h")
        XCTAssertEqual(AppRoute.encode("é"), "%C3%A9")

        let odd = AppRoute.collectionsCard(cardId: "sv3pt5/1 a?b", language: "zh-tw")
        XCTAssertEqual(odd.path, "collections/card/sv3pt5%2F1%20a%3Fb/zh-tw")
        XCTAssertEqual(AppRoute(path: odd.path), odd)
        let query = AppRoute.reviewPick(itemId: 3, query: "SV 25/198 & co")
        XCTAssertEqual(AppRoute(path: query.path), query)
    }

    /// The query of the Review picker is optional on Android (default "").
    func testReviewPickWithoutQueryDecodesToEmptyQuery() {
        XCTAssertEqual(AppRoute(path: "review/pick/7"), .reviewPick(itemId: 7, query: ""))
    }

    func testRejectsPathsThatAreNoScreen() {
        for path in [
            "", "/", "scan", "nope", "scan/home/extra", "collections/card/base1-4", "collections/card//en",
            "collections/set/", "collections/collection/abc", "review/pick/abc", "search/card/a/b/c", "settings",
        ] {
            XCTAssertNil(AppRoute(path: path), path)
        }
    }

    func testTopLevelDestinationsInMockupOrder() {
        XCTAssertEqual(TopLevelDestination.allCases, [.scan, .collections, .search, .settings])
        XCTAssertEqual(TopLevelDestination.allCases.map(\.route), ["scan", "collections", "search", "settings"])
        XCTAssertEqual(
            TopLevelDestination.allCases.map(\.root),
            [.scanHome, .collectionsHome, .searchHome, .settingsHome]
        )
    }

    /// Each screen opens in the tab it belongs to, so that tab stays selected on it (#101).
    func testEveryRouteBelongsToItsTab() {
        let expected: [AppRoute: TopLevelDestination] = [
            .scanHome: .scan, .lab: .scan, .review: .scan, .reviewPick(itemId: 1, query: ""): .scan,
            .collectionsHome: .collections, .set(setId: "a", languages: []): .collections,
            .collectionsCard(cardId: "a", language: "en"): .collections, .collection(id: 1): .collections,
            .wishlist: .collections,
            .searchHome: .search, .searchCard(cardId: "a", language: "en"): .search,
            .settingsHome: .settings, .consent: .settings, .contributions: .settings, .design: .settings,
            .licenses: .settings, .languagePicker: .settings,
        ]
        for (route, tab) in expected {
            XCTAssertEqual(route.tab, tab, "\(route)")
            XCTAssertEqual(route.isTabRoot, route == tab.root, "\(route)")
        }
    }

    /// DESIGN.md: the header shortcut always means Scan; the Scan tab is that screen and has none.
    func testScanShortcutOnEveryTopLevelScreenButScan() {
        XCTAssertEqual(TopLevelDestination.allCases.filter(\.showsScanShortcut), [.collections, .search, .settings])
    }

    // MARK: Deep links

    func testPriceAlertDeepLinkOpensTheCardInCollections() throws {
        let url = try XCTUnwrap(URL(string: "foilark://card/base1-4/en"))
        XCTAssertEqual(AppRoute(deepLink: url), .collectionsCard(cardId: "base1-4", language: "en"))
    }

    func testCardDeepLinkRoundTrips() {
        let url = AppRoute.cardDeepLink(cardId: "sv3pt5/1 a", language: "zh-tw")
        XCTAssertEqual(url.absoluteString, "foilark://card/sv3pt5%2F1%20a/zh-tw")
        XCTAssertEqual(AppRoute(deepLink: url), .collectionsCard(cardId: "sv3pt5/1 a", language: "zh-tw"))
    }

    func testRejectsOtherLinks() throws {
        for link in [
            "https://card/base1-4/en", "foilark://set/base1/en", "foilark://card/base1-4", "foilark://card",
            "foilark://card/a/b/c",
        ] {
            XCTAssertNil(AppRoute(deepLink: try XCTUnwrap(URL(string: link))), link)
        }
    }

    // MARK: Strings

    /// The tab labels and the shortcut come from the string catalog under their Android names.
    func testLabelsResolveFromTheStringCatalog() {
        func text(_ key: String) -> String { Bundle.main.localizedString(forKey: key, value: nil, table: nil) }
        XCTAssertEqual(TopLevelDestination.allCases.map { text($0.labelKey) }, ["Scan", "Collections", "Search", "Settings"])
        XCTAssertEqual(text("shortcut_scan"), "Scan")
        XCTAssertEqual(text("packs_picker_later"), "Not now")
    }
}
