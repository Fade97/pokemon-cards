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
        // Not this task's: prices (b5) and recognition (the engine lives in FoilarkVision, which the app target does not
        // link yet). The in-memory container has no packs service; `live()` has one.
        XCTAssertNil(container.prices)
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
}
