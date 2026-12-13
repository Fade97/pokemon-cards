// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of android `data/scan/ScanTargetTest.kt`: scanning into a chosen collection (#139), live scans and review
/// confirmations, and a deleted target.
@MainActor
final class ScanTargetTests: XCTestCase {
    private var db: AppDatabase!
    private var settings: AppSettingsStore!
    private var choice: ScanTargetChoice!
    private var scans: ScanRepository!
    private var queue: ReviewQueueRepository!
    private var dir: URL!

    override func setUp() async throws {
        db = try inMemoryDatabase()
        settings = AppSettingsStore(defaults: freshTestDefaults())
        choice = ScanTargetChoice(database: db, settings: settings)
        let now: @Sendable () -> Instant = { Instant(epochMilliseconds: 1_000) }
        scans = ScanRepository(database: db, clock: now)
        dir = makeRepositoryTestDirectory()
        queue = ReviewQueueRepository(database: db, filesDir: dir, clock: now)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func observed() async throws -> CollectionEntity? { try await first(choice.observe()) }

    func testByDefaultAScanGoesIntoAllCardsOnly() async throws {
        let binder = try await db.customCollection("Binder")
        XCTAssertNil(choice.uuid)
        try await scans.addFromScan(refCard("006"), targetUuid: choice.uuid)
        let copies = try await db.allCopies()
        XCTAssertEqual(copies.count, 1)
        let members = try await db.copiesInCollection(binder.id)
        XCTAssertTrue(members.isEmpty)
        let shown = try await observed()
        XCTAssertNil(shown)
    }

    func testALiveScanGoesIntoAllCardsAndTheChosenCollectionAndUndoTakesBothBack() async throws {
        let binder = try await db.customCollection("Binder")
        let other = try await db.customCollection("Trade")
        try await choice.choose(binder.id)
        XCTAssertEqual(choice.uuid, binder.uuid)
        let shown = try await observed()
        XCTAssertEqual(shown?.name, "Binder")

        let id = try await scans.addFromScan(refCard("006"), targetUuid: choice.uuid)
        let copies = try await db.allCopies()
        XCTAssertEqual(copies.map(\.copy.id), [id])
        let inBinder = try await db.copiesInCollection(binder.id)
        XCTAssertEqual(inBinder, [id])
        let inOther = try await db.copiesInCollection(other.id)
        XCTAssertTrue(inOther.isEmpty)

        let undone = try await scans.undo(copyId: id)
        XCTAssertTrue(undone)
        let afterUndo = try await db.copiesInCollection(binder.id)
        XCTAssertTrue(afterUndo.isEmpty)
    }

    func testAReviewConfirmationGoesIntoTheCollectionChosenWhenConfirming() async throws {
        let binder = try await db.customCollection("Binder")
        let item = try await queue.enqueue(
            cropJpeg: Data([1]), candidates: [Match(index: 0, card: refCard("006"), similarity: 0.6)], reading: nil,
            reason: .numberNotRead, checkVariant: false
        )
        try await choice.choose(binder.id) // chosen after the card was queued
        let confirmed = try await queue.confirm(
            itemId: item, rank: 0, finish: .normal, edition: .unlimited, condition: .nearMint, quantity: 1, targetUuid: choice.uuid
        )
        let members = try await db.copiesInCollection(binder.id)
        XCTAssertEqual(members, [confirmed.copyId])

        let restored = try await queue.undoConfirm(confirmed)
        XCTAssertTrue(restored)
        let afterUndo = try await db.copiesInCollection(binder.id)
        XCTAssertTrue(afterUndo.isEmpty)
        let waiting = try await first(queue.observeCount())
        XCTAssertEqual(waiting, 1)
    }

    func testADeletedTargetFallsBackToAllCardsAndClearsTheSetting() async throws {
        let binder = try await db.customCollection("Binder")
        try await choice.choose(binder.id)
        try await db.write { try CollectionDao($0).delete(binder) }

        // Saving still works, into All Cards only.
        try await scans.addFromScan(refCard("006"), targetUuid: choice.uuid)
        let item = try await queue.enqueue(
            cropJpeg: Data([1]), candidates: [Match(index: 0, card: refCard("025"), similarity: 0.6)], reading: nil,
            reason: .numberNotRead, checkVariant: false
        )
        try await queue.confirm(
            itemId: item, rank: 0, finish: .normal, edition: .unlimited, condition: .nearMint, quantity: 1, targetUuid: choice.uuid
        )
        let copies = try await db.allCopies()
        XCTAssertEqual(copies.count, 2)
        let memberships = try await db.memberships()
        XCTAssertTrue(memberships.isEmpty)

        // The chip shows All Cards and the setting forgets the collection.
        let shown = try await observed()
        XCTAssertNil(shown)
        XCTAssertNil(choice.uuid)
    }

    func testOnlyCustomCollectionsCanBeTheTarget() async throws {
        let all = try await db.customCollection("All", kind: .all)
        try await choice.choose(all.id)
        XCTAssertNil(choice.uuid)
        try await choice.choose(4711)
        XCTAssertNil(choice.uuid)

        // A stored uuid of a non-custom collection (an old or hand-edited setting) is ignored too.
        try await scans.addFromScan(refCard("006"), targetUuid: all.uuid)
        let memberships = try await db.memberships()
        XCTAssertTrue(memberships.isEmpty)
    }

    func testClearingOnlyForgetsTheCollectionItWasAskedFor() async throws {
        let binder = try await db.customCollection("Binder")
        let trade = try await db.customCollection("Trade")
        try await choice.choose(trade.id)
        settings.clearScanTarget(binder.uuid) // a stale clear must not drop a newer choice
        XCTAssertEqual(choice.uuid, trade.uuid)
        try await choice.choose(nil)
        XCTAssertNil(choice.uuid)
    }

    /// iOS: the stream follows the setting, as Kotlin's `flatMapLatest` over `scanTargetCollectionFlow` does.
    func testTheObservedTargetFollowsTheSetting() async throws {
        let binder = try await db.customCollection("Binder")
        let trade = try await db.customCollection("Trade")
        var values: [String?] = []
        for await collection in choice.observe() {
            values.append(collection?.uuid)
            if values.count == 1 { try await choice.choose(binder.id) }
            if values.count == 2 { try await choice.choose(trade.id) }
            if values.count == 3 { break }
        }
        XCTAssertEqual(values, [nil, binder.uuid, trade.uuid])
    }
}
