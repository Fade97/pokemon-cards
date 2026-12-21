// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The contribution queue on the real table: `ContributionRepository` over `GRDBContributionStore` (the queue rules
/// themselves are tested against `InMemoryContributionStore` in `ContributionRepositoryTests`).
final class GRDBContributionStoreTests: XCTestCase {
    private let now = Instant(epochSeconds: 1_794_996_000)

    func testAQueuedScanIsStoredUploadedAndListedWithItsCard() async throws {
        let db = try inMemoryDatabase()
        try await db.seedCatalog()
        let store = GRDBContributionStore(database: db)
        let api = FakeUploader()
        let directory = makeRepositoryTestDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let instant = now
        let repo = ContributionRepository(
            store: store, filesDir: directory, api: api, acceptedConsent: { ContributionConsent.version },
            clock: { instant }, sanitize: { try JpegMetadata.strip($0) }
        )

        let id = try await XCTUnwrapAsync(try await repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture))
        let queued = try await XCTUnwrapAsync(try await store.byId(id))
        XCTAssertEqual(queued.consentVersion, ContributionConsent.version)
        XCTAssertNotNil(queued.cropPath)
        let pending = try await store.pendingUploads()
        XCTAssertEqual(pending.map(\.id), [id])

        let outcome = try await repo.processQueue()
        XCTAssertEqual(outcome, .done)
        let uploaded = try await XCTUnwrapAsync(try await store.byId(id))
        XCTAssertEqual(uploaded.uploadedAt, now)
        XCTAssertNil(uploaded.cropPath)
        XCTAssertEqual(uploaded.remoteId, queued.remoteId)
        XCTAssertEqual(uploaded.withdrawToken, queued.withdrawToken)

        let items = try await first(store.observeAll())
        XCTAssertEqual(items.map(\.contribution.id), [id])
        XCTAssertEqual(items.first?.cardName, "Card 006")
        XCTAssertEqual(items.first?.localId, "006")

        try await repo.withdrawAll()
        let withdrawals = try await store.pendingWithdrawals()
        XCTAssertEqual(withdrawals.map(\.id), [id])
    }

    func testRecordsAndRowsCarryTheSameFields() {
        let record = ContributionRecord(
            id: 7, cardId: "a-1", language: "en", cropPath: "contributions/x.jpg", consentVersion: "train-1", createdAt: now,
            remoteId: "r", withdrawToken: "t", uploadedAt: now.plus(seconds: 1), withdrawRequested: true, kind: "not_card",
            predictedCardId: "b-2", predictedLanguage: "de"
        )
        XCTAssertEqual(ContributionRecord(ContributionEntity(record)), record)
    }
}
