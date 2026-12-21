// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The container wiring: every data slot that has an implementation is filled, and the services work together on
/// one database (the in-memory variant previews and tests use).
@MainActor
final class AppBootstrapTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = makeRepositoryTestDirectory()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    // Review d5a: a database that doesn't open is an error state with a retry, not an empty collection.
    func testADatabaseThatFailsToOpenIsAStartupErrorAndARetryConnectsIt() async throws {
        struct Locked: Error {}
        let container = AppContainer(defaults: freshTestDefaults())
        let importer = DeferredPackCatalogImporter()
        let images = CardImageService(
            disk: DiskImageCache(directory: dir.appendingPathComponent("card_images", isDirectory: true)),
            scans: ScanImageStore(directory: dir.appendingPathComponent("scans", isDirectory: true))
        )
        let uploader = HTTPContributionUploader(baseURL: AppBootstrap.apiBaseURL)
        func connect(_ open: () throws -> AppDatabase) -> Bool {
            AppBootstrap.connect(
                container, open: open, importer: importer, defaults: freshTestDefaults(), filesDirectory: dir,
                images: images, uploader: uploader, launching: false
            )
        }

        XCTAssertFalse(connect { throw Locked() })
        XCTAssertNotNil(container.startupError)
        XCTAssertNil(container.database)
        XCTAssertNil(container.collections)
        XCTAssertNotNil(container.images, "images still work")
        XCTAssertFalse(importer.isReady, "packs wait instead of failing every sync")

        XCTAssertTrue(connect { try AppDatabase.inMemory() })
        XCTAssertNil(container.startupError)
        XCTAssertNotNil(container.database)
        XCTAssertNotNil(container.collections)
        XCTAssertTrue(importer.isReady)
    }

    func testEverySlotWithAnImplementationIsFilled() throws {
        let container = try AppBootstrap.inMemory(defaults: freshTestDefaults(), filesDirectory: dir)

        XCTAssertNotNil(container.database)
        XCTAssertNotNil(container.catalog)
        XCTAssertNotNil(container.catalogImporter)
        XCTAssertNotNil(container.collections)
        XCTAssertNotNil(container.collectionRepository)
        XCTAssertNotNil(container.collections as? any CollectionStore, "search finds the store through this slot")
        XCTAssertNotNil(container.scans)
        XCTAssertNotNil(container.scanSessions)
        XCTAssertNotNil(container.reviewQueue)
        XCTAssertNotNil(container.wishlist)
        XCTAssertNotNil(container.scanTarget)
        XCTAssertNotNil(container.milestones)
        XCTAssertNotNil(container.priceAlertStore)
        XCTAssertNotNil(container.images)
        XCTAssertNotNil(container.imageService)
        XCTAssertNotNil(container.imageLoader)
        XCTAssertNotNil(container.contributions)
        XCTAssertNotNil(container.contributionRepository)
        XCTAssertNotNil(container.contributions as? any ContributionRecords, "the contribution screens read this slot")
        XCTAssertNotNil(container.prices)
        XCTAssertNotNil(container.prices as? any PriceRepository, "Update prices now")
        XCTAssertNotNil(container.prices as? any PriceAlertStore, "the alerts list")
        XCTAssertNotNil(container.prices as? any PriceHistoryRepository, "charts")
        XCTAssertNotNil(container.cardDetailServices.store)
        XCTAssertNotNil(container.cardDetailServices.history)
        XCTAssertNotNil(container.collectionsHomeSource)
        XCTAssertNotNil(container.setShareSource)
        XCTAssertNotNil(container.setDetailSource)
        XCTAssertNotNil(container.priceRepository)
        XCTAssertNotNil(container.priceHistory)
        XCTAssertNotNil(container.priceAlerts)
        XCTAssertNotNil(container.entitlements)
        XCTAssertNotNil(container.backupService)
        XCTAssertNotNil(container.priceRefresher)
        XCTAssertNotNil(container.alertsSource)
        XCTAssertNotNil(container.contributionRecords)
        XCTAssertNotNil(container.resolvedReviewRepository, "the Review screen finds the queue")
        XCTAssertNotNil(container.resolvedReviewContributions)
        XCTAssertNotNil(container.wishlistStore)
        XCTAssertNotNil(container.collectionDetailServices.store)
        // Recognition: the engine lives in FoilarkVision, which the app target does not link yet. The in-memory
        // container has no packs service; `live()` has one.
        XCTAssertNil(container.recognition)
        XCTAssertNil(container.packs)
        XCTAssertNil(container.searchSource, "no packs service, so no installed languages")
    }

    func testAScanShowsUpInTheCollectionsAndItsTargetCollection() async throws {
        let container = try AppBootstrap.inMemory(defaults: freshTestDefaults(), filesDirectory: dir)
        let collections = try XCTUnwrap(container.collectionRepository)
        let binder = try await collections.createCollection(name: "Binder", description: nil)
        try await XCTUnwrap(container.scanTarget).choose(binder)

        let hit = try await XCTUnwrap(container.scans).addHit(refCard("006"), targetUuid: container.scanTarget?.uuid)
        let copies = try await first(collections.observeAllCopies())
        XCTAssertEqual(copies.map(\.copy.id), [hit.copyId])
        let inBinder = try await first(collections.observeCopiesInCollection(id: binder))
        XCTAssertEqual(inBinder.map(\.copy.id), [hit.copyId])
    }

    func testTheContributionConsentCountsOnlyForTheCurrentText() {
        let defaults = freshTestDefaults()
        let stored = StoredSettings(defaults: defaults)
        XCTAssertNil(stored.acceptedContributionConsent)
        defaults.set("train-0", forKey: AppSettingsStore.Keys.contributionConsent)
        XCTAssertNil(stored.acceptedContributionConsent, "an older text needs a new consent")
        defaults.set(ContributionConsent.version, forKey: AppSettingsStore.Keys.contributionConsent)
        XCTAssertEqual(stored.acceptedContributionConsent, "train-1")
    }

    func testMilestonesAreRememberedInTheSettings() async throws {
        let defaults = freshTestDefaults()
        let container = try AppBootstrap.inMemory(defaults: defaults, filesDirectory: dir)
        let milestones = try XCTUnwrap(container.milestones)
        try await milestones.seed()
        XCTAssertTrue(defaults.bool(forKey: AppSettingsStore.Keys.milestonesSeeded))
        XCTAssertTrue(AppSettingsStore(defaults: defaults).milestonesSeeded, "the screens read the same key")
    }

    func testThePackManagerReportsItsInstalledLanguagesToSearch() async throws {
        let defaults = freshTestDefaults()
        let preferences = Foilark.PackPreferences(defaults: defaults)
        let manager = try PackManager.live(preferences: preferences, defaults: defaults, root: dir.appendingPathComponent("packs"))
        let languages = try await first(manager.observeInstalledLanguages())
        XCTAssertEqual(languages, [])
        let container = try AppBootstrap.inMemory(defaults: defaults, filesDirectory: dir)
        container.packs = manager
        XCTAssertNotNil(container.searchSource)
    }

    func testTheContributionScreensSeeTheQueue() async throws {
        let defaults = freshTestDefaults()
        let container = try AppBootstrap.inMemory(defaults: defaults, filesDirectory: dir)
        let records = try XCTUnwrap(container.contributionRecords)
        let empty = try await first(records.observe())
        XCTAssertTrue(empty.isEmpty)

        let item = ContributionQueueItem(
            contribution: ContributionRecord(
                id: 3, cardId: "sv03.5-006", language: "de", cropPath: nil, consentVersion: "train-1", createdAt: .epoch,
                uploadedAt: Instant(epochSeconds: 5), kind: "not_card"
            ),
            cardName: "Card 006", localId: "006"
        )
        let entry = ContributionService.entry(item)
        XCTAssertEqual(entry.id, 3)
        XCTAssertEqual(entry.kind, .notCard)
        XCTAssertEqual(entry.state, .shared)
        XCTAssertEqual(entry.cardName, "Card 006")
    }

    func testTheMainMarketFollowsTheSetting() throws {
        let container = try AppBootstrap.inMemory(defaults: freshTestDefaults(), filesDirectory: dir)
        container.settings.priceSource = .tcgplayer
        XCTAssertEqual(container.mainPriceSource, .tcgplayer)
        container.settings.priceSource = .cardmarket
        XCTAssertEqual(container.mainPriceSource, .cardmarket)
    }

    /// The Review screen's path: the queue found through the container, confirming into the scan target chosen now.
    func testTheReviewScreenConfirmsIntoTheScanTargetThroughTheContainer() async throws {
        let container = try AppBootstrap.inMemory(defaults: freshTestDefaults(), filesDirectory: dir)
        let collections = try XCTUnwrap(container.collectionRepository)
        let binder = try await collections.createCollection(name: "Binder", description: nil)
        let itemId = try await XCTUnwrap(container.reviewQueue).enqueue(
            cropJpeg: Data([1]), candidates: [Match(index: 0, card: refCard("006"), similarity: 0.6)], reading: nil,
            reason: .numberNotRead, checkVariant: false
        )
        try await XCTUnwrap(container.scanTarget).choose(binder)

        let review = try XCTUnwrap(container.resolvedReviewRepository)
        let items = try await first(review.observeItems())
        XCTAssertEqual(items.map(\.id), [itemId])
        let target = try await first(review.observeScanTarget())
        XCTAssertEqual(target?.id, binder)
        let uuid = await review.scanTargetUuid()
        let confirmed = try await review.confirm(
            itemId: itemId, rank: 0, finish: .normal, edition: .unlimited, condition: .nearMint, quantity: 1, targetUuid: uuid
        )
        let inBinder = try await first(collections.observeCopiesInCollection(id: binder))
        XCTAssertEqual(inBinder.map(\.copy.id), [confirmed.copyId])
        let waiting = try await first(review.observeCount())
        XCTAssertEqual(waiting, 0)
    }

    func testAStoreWithoutAQueueShowsAnEmptyReview() async throws {
        let db = try inMemoryDatabase()
        let review: any ReviewRepository = CollectionRepository(database: db)
        let items = try await first(review.observeItems())
        XCTAssertTrue(items.isEmpty)
        let count = try await first(review.observeCount())
        XCTAssertEqual(count, 0)
        let skipped = try await review.skip(itemId: 1)
        XCTAssertFalse(skipped)
    }
}
