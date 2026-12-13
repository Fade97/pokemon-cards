// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@testable import Foilark

@MainActor
final class AppRouterTests: XCTestCase {
    func testStartsOnScanWithEmptyStacks() {
        let router = AppRouter()
        XCTAssertEqual(router.selectedTab, .scan)
        XCTAssertEqual(router.currentRoute, .scanHome)
        for tab in TopLevelDestination.allCases {
            XCTAssertEqual(router[path: tab], [])
        }
    }

    /// A tab left keeps its stack, the tab opened shows its own (`navigateTopLevel` with saveState/restoreState).
    func testSwitchingTabsKeepsEachStack() {
        let router = AppRouter()
        router.navigateTopLevel(.collections)
        router.navigate(.wishlist)
        router.navigate(.collectionsCard(cardId: "a", language: "en"))
        router.navigateTopLevel(.search)
        router.navigate(.searchCard(cardId: "b", language: "de"))
        router.navigateTopLevel(.collections)

        XCTAssertEqual(router[path: .collections], [.wishlist, .collectionsCard(cardId: "a", language: "en")])
        XCTAssertEqual(router[path: .search], [.searchCard(cardId: "b", language: "de")])
        XCTAssertEqual(router.currentRoute, .collectionsCard(cardId: "a", language: "en"))
    }

    /// "Find a card" promises the search field: Search from its start, not a card opened there before (#249).
    func testFreshStartsTheTabAtItsFirstScreen() {
        let router = AppRouter()
        router.navigateTopLevel(.search)
        router.navigate(.searchCard(cardId: "b", language: "de"))
        router.navigateTopLevel(.collections)
        router.navigateTopLevel(.search, fresh: true)
        XCTAssertEqual(router.selectedTab, .search)
        XCTAssertEqual(router[path: .search], [])
    }

    /// The header shortcut switches to Scan and keeps what Scan showed.
    func testScanShortcutSwitchesToScan() {
        let router = AppRouter()
        router.navigate(.review)
        router.navigateTopLevel(.settings)
        router.navigateTopLevel(.scan)
        XCTAssertEqual(router.currentRoute, .review)
    }

    /// Scan's "open set": switch to Collections, then open the set there.
    func testOpenSwitchesToTheRoutesTab() {
        let router = AppRouter()
        router.open(.set(setId: "sv1", languages: []))
        XCTAssertEqual(router.selectedTab, .collections)
        XCTAssertEqual(router[path: .collections], [.set(setId: "sv1", languages: [])])
        XCTAssertEqual(router[path: .scan], [])

        router.open(.settingsHome)
        XCTAssertEqual(router.selectedTab, .settings)
        XCTAssertEqual(router[path: .settings], [])
    }

    func testBackPopsTheSelectedTabOnly() {
        let router = AppRouter()
        router.navigate(.review)
        router.navigate(.reviewPick(itemId: 1, query: ""))
        XCTAssertTrue(router.popBack())
        XCTAssertEqual(router.currentRoute, .review)
        XCTAssertTrue(router.popBack())
        XCTAssertFalse(router.popBack())
        XCTAssertEqual(router.currentRoute, .scanHome)
    }

    /// The Review picker hands its card back and closes (#129).
    func testPickedCardGoesBackToReview() {
        let router = AppRouter()
        router.navigate(.review)
        router.navigate(.reviewPick(itemId: 9, query: "25"))
        router.returnPickedCard(PickedCard(itemId: 9, cardId: "base1-4", language: "en"))
        XCTAssertEqual(router.currentRoute, .review)
        XCTAssertEqual(router.pickedCard, PickedCard(itemId: 9, cardId: "base1-4", language: "en"))
    }

    /// A price alert opens its card in Collections above the Collections home, whatever was open before (#76).
    func testDeepLinkOpensTheCardInCollections() throws {
        let router = AppRouter()
        router.navigateTopLevel(.collections)
        router.navigate(.wishlist)
        router.navigateTopLevel(.search)

        XCTAssertTrue(router.handle(url: try XCTUnwrap(URL(string: "foilark://card/base1-4/en"))))
        XCTAssertEqual(router.selectedTab, .collections)
        XCTAssertEqual(router[path: .collections], [.collectionsCard(cardId: "base1-4", language: "en")])
    }

    func testOtherUrlsChangeNothing() throws {
        let router = AppRouter()
        router.navigate(.review)
        XCTAssertFalse(router.handle(url: try XCTUnwrap(URL(string: "https://foilark.app/card/a/en"))))
        XCTAssertEqual(router.selectedTab, .scan)
        XCTAssertEqual(router[path: .scan], [.review])
    }

    /// The iPad sidebar always has one tab selected; deselecting keeps it.
    func testSidebarSelectionIsTheSelectedTab() {
        let router = AppRouter()
        router.sidebarSelection = .settings
        XCTAssertEqual(router.selectedTab, .settings)
        router.sidebarSelection = nil
        XCTAssertEqual(router.sidebarSelection, .settings)
    }
}
