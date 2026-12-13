// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Every screen finds its source in the app's container (d1 integration): no screen falls back to its preview or
/// empty state while the service exists. `AppBootstrapTests` covers the slots; these cover what the screens resolve.
@MainActor
final class ScreenWiringTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = makeRepositoryTestDirectory()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func container() throws -> AppContainer {
        try AppBootstrap.inMemory(defaults: freshTestDefaults(), filesDirectory: dir)
    }

    // MARK: Scan

    func testTheScanScreenGetsEveryService() throws {
        let services = try container().scanServices
        XCTAssertNotNil(services.scans, "hits, Undo and the session receipt")
        XCTAssertNotNil(services.reviewQueue, "unsure scans and the review count")
        XCTAssertNotNil(services.collections, "the Scanning into chip")
        XCTAssertNotNil(services.prices, "the price of a hit")
        XCTAssertNotNil(services.milestones, "set milestones")
        XCTAssertNotNil(services.contributions, "scan contributions")
    }

    func testAScanGoesThroughTheRepositoriesIntoTheSessionAndTheReviewQueue() async throws {
        let container = try container()
        let services = container.scanServices
        let scans = try XCTUnwrap(services.scans)
        let queue = try XCTUnwrap(services.reviewQueue)

        let hit = try await scans.addHit(card: refCard("006", lang: "en"), targetUuid: nil, sessionId: "s1")
        let session = try await first(scans.observeSession("s1"))
        XCTAssertEqual(session.map(\.copy.id), [hit.copyId])
        let count = try await first(scans.observeCardCount())
        XCTAssertEqual(count, 1)
        let owned = try await scans.allCopies()
        XCTAssertEqual(owned.map(\.id), [hit.copyId])

        let match = Match(index: 0, card: refCard("025", lang: "en"), similarity: 0.7)
        let item = try await queue.enqueue(
            cropJpeg: Data([0xFF, 0xD8, 0xFF]), candidates: [match], numberRead: "025/165", reason: .numberDiffers,
            checkVariant: false
        )
        let waiting = try await first(queue.observeCount())
        XCTAssertEqual(waiting, 1)
        let stored = try await XCTUnwrap(container.database).reviewItem(item)
        XCTAssertEqual(stored?.numberRead, "025/165")
        let discarded = try await queue.discard(itemId: item)
        XCTAssertTrue(discarded)
        let undone = try await scans.undo(copyId: hit.copyId)
        XCTAssertTrue(undone)
    }

    // MARK: The other screens

    func testEveryScreenResolvesItsSourceFromTheLiveContainer() throws {
        let container = try container()
        XCTAssertNotNil(container.collectionsHomeSource, "Collections")
        XCTAssertNotNil(container.collectionDetailServices.store, "a binder")
        XCTAssertNotNil(container.wishlistStore, "the wishlist")
        XCTAssertNotNil(container.setDetailSource, "a set")
        XCTAssertNotNil(container.setShareSource, "the set share sheet")
        XCTAssertNotNil(container.cardDetailServices.store, "a card")
        XCTAssertNotNil(container.cardDetailServices.prices, "a card's prices")
        XCTAssertNotNil(container.cardDetailServices.history, "a card's price history")
        XCTAssertNotNil(container.cardDetailServices.alerts, "a card's price alerts")
        XCTAssertNotNil(container.cardDetailServices.images, "a card's images")
        XCTAssertNotNil(container.resolvedReviewRepository, "Review")
        XCTAssertNotNil(container.resolvedReviewContributions, "Review's contributions")
        XCTAssertNotNil(container.backupService, "Settings: backup")
        XCTAssertNotNil(container.priceRefresher, "Settings: Update prices now")
        XCTAssertNotNil(container.alertsSource, "Settings: alerts")
        XCTAssertNotNil(container.contributionRecords, "the contributions screen")
        XCTAssertNotNil(container.priceAlerts, "Settings: Check alerts now")
        #if DEBUG
        XCTAssertNotNil(container.addSampleDataAction, "Settings and Collections: Add sample data")
        XCTAssertNotNil(container.checkAlertsAction, "Settings: Check alerts now")
        #endif
    }

    func testSearchScanAndLanguagesFindThePacksInTheDemoContainer() async throws {
        let container = DemoMode.makeContainer()
        XCTAssertNotNil(container.packManager)
        XCTAssertNotNil(container.searchSource, "search needs the store and the installed languages")
        XCTAssertNotNil(container.scanPacks, "the scripted scanner")
        XCTAssertNotNil(LanguagesViewModel(container: container), "the languages screen")
        XCTAssertFalse(container.isPickingLanguages)
        XCTAssertEqual(Set(container.packManager?.installed.packs.keys.map { $0 } ?? []), ["en", "de"])
        XCTAssertNotNil(container.packManager?.catalog, "the stored catalog")
    }

    func testTheDemoCatalogRequestIsAnsweredNotModified() async throws {
        let manager = try DemoMode.makePacks(
            root: dir.appendingPathComponent("packs"), preferences: PackPreferences(defaults: freshTestDefaults())
        )
        let catalog = try await manager.refreshCatalog()
        XCTAssertEqual(Set(catalog.packs.keys), ["en", "de", "fr", "ja"])
    }

    func testTheLicensesScreenReadsTheBundledList() async {
        let libraries = await BundledLicenseSource().load()
        XCTAssertTrue(libraries.contains { $0.id == "groue/GRDB.swift" && $0.version == "7.12.1" })
    }

    // MARK: Demo data

    func testTheDemoDataFillsEveryScreen() async throws {
        let container = try container()
        let database = try XCTUnwrap(container.database)
        let now = try XCTUnwrap(Instant.parse("2026-12-13T12:00:00Z"))
        try await DemoMode.seed(database: database, reviewQueue: container.reviewQueue, now: now)

        let copies = try await database.allCopies()
        XCTAssertEqual(copies.count, 10)
        XCTAssertEqual(Set(copies.map(\.card.language)), ["de", "en", "ja"])
        XCTAssertEqual(Set(copies.map(\.card.setId)), ["sv03.5", "sv08", "SV2a"])
        XCTAssertTrue(copies.contains { $0.copy.grader == .psa })
        let wanted = try await first(database.observeWishlistOpenCount())
        XCTAssertEqual(wanted, 4)
        let reviews = try await first(database.observeReviewCount())
        XCTAssertEqual(reviews, 3)
        let alerts = try await database.read { try PriceAlertDao($0).count() }
        XCTAssertEqual(alerts, 2)
        let history = try await database.read { try PriceHistoryDao($0).history(cardId: "sv03.5-006", fromMonth: "2026-09") }
        XCTAssertFalse(history.isEmpty)
        // The last day ends on today's cached price, and every month counts as fetched: no chart asks the network.
        let fetches = try await database.read { try PriceHistoryDao($0).fetchesSince("2026-09") }
        XCTAssertTrue(fetches.contains { $0.cardId == "sv03.5-006" && $0.month == "2026-12" })
        let prices = try await database.read { try CatalogDao($0).prices("sv03.5-006") }
        XCTAssertTrue(prices.allSatisfy { $0.fetchedAt == now })
    }
}
