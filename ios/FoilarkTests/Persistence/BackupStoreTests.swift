// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of the database parts of android `data/backup/BackupTest.kt`: export from one database, import into another
/// through `CollectionStore.backupSnapshot` → `BackupFile` → `importState` → `BackupImportPlanner` → `apply`.
final class BackupStoreTests: XCTestCase {
    private var source: AppDatabase!
    private var target: AppDatabase!
    private let clock = TestClock()

    override func setUp() async throws {
        source = try inMemoryDatabase()
        target = try inMemoryDatabase()
    }

    private func store(_ db: AppDatabase) -> GRDBCollectionStore { GRDBCollectionStore(database: db, clock: clock.function) }

    /// Two copies (one graded, with purchase data) and a binder holding one of them.
    private func seedSource() async throws {
        try await source.seedCatalog()
        let repo = store(source)
        let binder = try await repo.createCollection(name: "Trade binder", description: "Doubles, \"for trade\"")
        try await repo.saveCopy(
            OwnedCopyEntity(
                cardId: "sv03.5-006", cardLanguage: "de", quantity: 2, finish: .holo, edition: .firstEdition,
                condition: .lightlyPlayed, purchasePriceCents: 2450, purchaseCurrency: "EUR",
                purchaseDate: LocalDate(year: 2025, month: 8, day: 2), createdAt: .epoch
            ),
            collectionIds: [binder]
        )
        clock.advance(seconds: 60)
        try await repo.saveCopy(
            OwnedCopyEntity(cardId: "SV2a-006", cardLanguage: "ja", grader: .psa, grade: "9", createdAt: .epoch),
            collectionIds: []
        )
    }

    private func seedAlerts() async throws {
        let armed = PriceAlertEntity(
            uuid: "8a6b3a52-0d55-4bb4-9a4e-2f0c3d1e5a01", cardId: "sv03.5-006", cardLanguage: "de", source: .cardmarket,
            variant: .holo, direction: .above, thresholdMinor: 5000, currency: "EUR",
            createdAt: Instant.parse("2026-11-01T08:00:00Z")!, triggeredAt: nil, armed: true
        )
        let fired = PriceAlertEntity(
            uuid: "8a6b3a52-0d55-4bb4-9a4e-2f0c3d1e5a02", cardId: "sv03.5-025", cardLanguage: "de", source: .tcgplayer,
            variant: .reverseHolo, direction: .below, thresholdMinor: 199, currency: "USD",
            createdAt: Instant.parse("2026-11-02T08:00:00Z")!, triggeredAt: Instant.parse("2026-11-10T06:00:00Z"), armed: false
        )
        try await source.write { db in
            try PriceAlertDao(db).upsert(armed)
            try PriceAlertDao(db).upsert(fired)
        }
    }

    private func export(_ db: AppDatabase, _ type: BackupFileType) async throws -> String {
        BackupFile.export(try await store(db).backupSnapshot(), type: type, exportedAt: clock.now)
    }

    /// Android `BackupRepository.import`: parse, plan against the device, apply in one transaction.
    @discardableResult
    private func importText(_ db: AppDatabase, _ text: String) async throws -> BackupImportPlan {
        let parsed = try BackupFile.parse(text, now: clock.now)
        let repo = store(db)
        let state = try await repo.importState(for: parsed.data)
        let plan = BackupImportPlanner.plan(parsed.data, collectionNamesByCopy: parsed.collectionNamesByCopy, state: state, now: clock.now)
        try await repo.apply(plan)
        return plan
    }

    private func copiesOf(_ db: AppDatabase) async throws -> [OwnedCopyEntity] {
        try await db.read { try CopyDao($0).all() }.map { var c = $0; c.id = 0; return c }.sorted { $0.uuid < $1.uuid }
    }

    func testJson_roundTripsIntoAnEmptyDatabase_includingTheCatalogItNeeds() async throws {
        try await seedSource()
        let json = try await export(source, .json)

        let result = try await importText(target, json).result

        XCTAssertEqual(result, ImportResult(copiesAdded: 2, collectionsAdded: 1))
        let sourceCopies = try await copiesOf(source)
        let targetCopies = try await copiesOf(target)
        XCTAssertEqual(targetCopies, sourceCopies) // uuids, timestamps, every field
        let binders = try await first(store(target).observeCustomCollections())
        XCTAssertEqual(binders.map(\.name), ["Trade binder"])
        XCTAssertEqual(binders.map(\.cards), [2])
        XCTAssertEqual(binders.first?.description, "Doubles, \"for trade\"")
        let sets = try await target.read { try CatalogDao($0).backupSets() }
        XCTAssertEqual(sets.first { $0.id == "SV2a" }?.name, "ポケモンカード151")
        // The snapshot of the restored device is the snapshot of the source.
        let before = try await store(source).backupSnapshot()
        let after = try await store(target).backupSnapshot()
        XCTAssertEqual(after.cards, before.cards)
        XCTAssertEqual(after.sets, before.sets)
        XCTAssertEqual(after.collections.map(\.uuid), before.collections.map(\.uuid))
        XCTAssertEqual(after.memberships, before.memberships)
    }

    // Review d5a: state, plan and apply in one write transaction (Android `importInTransaction`).
    func testImportBackup_mergesInOneTransaction_andIsIdempotent() async throws {
        try await seedSource()
        let parsed = try BackupFile.parse(try await export(source, .json), now: clock.now)
        let repo = store(target)

        let first = try await repo.importBackup(parsed.data, collectionNamesByCopy: parsed.collectionNamesByCopy, now: clock.now)
        let again = try await repo.importBackup(parsed.data, collectionNamesByCopy: parsed.collectionNamesByCopy, now: clock.now)

        XCTAssertEqual(first.result, ImportResult(copiesAdded: 2, collectionsAdded: 1))
        XCTAssertEqual(again.result, ImportResult(copiesUnchanged: 2))
        let sourceCopies = try await copiesOf(source)
        let targetCopies = try await copiesOf(target)
        XCTAssertEqual(targetCopies, sourceCopies)
    }

    func testJson_importIsIdempotent() async throws {
        try await seedSource()
        let json = try await export(source, .json)
        try await importText(target, json)

        let again = try await importText(target, json).result

        XCTAssertEqual(again, ImportResult(copiesUnchanged: 2))
        let copies = try await copiesOf(target)
        XCTAssertEqual(copies.count, 2)
        let binders = try await first(store(target).observeCustomCollections())
        XCTAssertEqual(binders.map(\.cards), [2])
    }

    func testJson_newerSideWins() async throws {
        try await seedSource()
        let json = try await export(source, .json)
        try await importText(target, json)

        // The phone's copy changes after the backup: an older backup must not undo that.
        var local = try await target.read { try CopyDao($0).all() }.first { $0.cardId == "sv03.5-006" }!
        clock.advance(seconds: 60)
        local.quantity = 5
        try await store(target).saveCopy(local, collectionIds: [])
        let older = try await importText(target, json).result
        XCTAssertEqual(older, ImportResult(copiesUnchanged: 2))
        let uuid = local.uuid
        let kept = try await target.read { try CopyDao($0).byUuid(uuid) }
        XCTAssertEqual(kept?.quantity, 5)

        // A newer backup replaces it.
        var sourceCopy = try await source.read { try CopyDao($0).byUuid(uuid) }!
        clock.advance(seconds: 60)
        sourceCopy.quantity = 7
        try await store(source).saveCopy(sourceCopy, collectionIds: [])
        let newer = try await importText(target, try await export(source, .json)).result
        XCTAssertEqual(newer.copiesUpdated, 1)
        let replaced = try await target.read { try CopyDao($0).byUuid(uuid) }
        XCTAssertEqual(replaced?.quantity, 7)
    }

    /// The picked binder cover (#172) travels with the binder, and a newer backup's pick replaces the phone's.
    func testJson_carriesTheBinderCover() async throws {
        try await seedSource()
        let binder = try await source.read { try CollectionDao($0).allCustom() }[0]
        let inBinder = try await source.read { try CopyDao($0).all() }.first { $0.cardId == "sv03.5-006" }!
        clock.advance(seconds: 60)
        try await store(source).updateCollection(id: binder.id, name: binder.name, description: binder.description, coverCopyUuid: inBinder.uuid)

        let json = try await export(source, .json)
        XCTAssertTrue(json.contains("\"coverCopyUuid\": \"\(inBinder.uuid)\""))
        try await importText(target, json)
        let restored = try await first(store(target).observeCustomCollections())
        XCTAssertEqual(restored.first?.coverCopyUuid, inBinder.uuid)

        clock.advance(seconds: 60)
        try await store(source).updateCollection(id: binder.id, name: binder.name, description: binder.description, coverCopyUuid: nil)
        let newer = try await importText(target, try await export(source, .json)).result
        XCTAssertEqual(newer.collectionsUpdated, 1)
        let cleared = try await first(store(target).observeCustomCollections())
        XCTAssertNil(cleared.first?.coverCopyUuid)
    }

    func testCsv_roundTrips_andMatchesCollectionsByName() async throws {
        try await seedSource()
        let csv = try await export(source, .csv)
        XCTAssertTrue(csv.hasPrefix("\u{FEFF}uuid,card_id,language,"))

        try await target.seedCatalog()
        let existing = try await store(target).createCollection(name: "trade binder", description: nil) // same name, other case

        let result = try await importText(target, csv).result

        XCTAssertEqual(result.copiesAdded, 2)
        XCTAssertEqual(result.collectionsAdded, 0)
        let sourceCopies = try await copiesOf(source)
        let targetCopies = try await copiesOf(target)
        XCTAssertEqual(targetCopies, sourceCopies)
        let copyId = try await target.read { try CopyDao($0).all() }.first { $0.cardId == "sv03.5-006" }!.id
        let ids = try await first(store(target).observeCollectionIdsOf(copyId: copyId))
        XCTAssertEqual(ids, [existing])

        let again = try await importText(target, csv).result
        XCTAssertEqual(again, ImportResult(copiesUnchanged: 2))
    }

    func testImport_skipsCopiesOfCardsNobodyKnows() async throws {
        let json = """
            {"format":"cardindex-backup","version":1,"sets":[],"cards":[],"collections":[],
             "copies":[{"uuid":"6f1c3c2e-6a43-4c39-9bb6-0f5f8a1e2b3c","cardId":"x-1","cardLanguage":"en","quantity":1,
               "finish":"NORMAL","edition":"UNLIMITED","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z"}]}
            """
        let result = try await importText(target, json).result
        XCTAssertEqual(result, ImportResult(copiesSkipped: 1))
    }

    func testJson_roundTripsAlerts_withTheirUuidsStateAndCards() async throws {
        try await seedSource()
        try await seedAlerts()
        let json = try await export(source, .json)
        XCTAssertTrue(json.contains("\"version\": \(BackupJSON.version)"))

        let plan = try await importText(target, json)

        XCTAssertEqual(plan.result.alertsAdded, 2)
        XCTAssertTrue(plan.schedulesAlertCheck)
        let sourceAlerts = try await source.read { try PriceAlertDao($0).all() }
        let targetAlerts = try await target.read { try PriceAlertDao($0).all() }
        XCTAssertEqual(targetAlerts, sourceAlerts) // uuids, armed, triggeredAt, every field
        let alerted = try await target.read { try CatalogDao($0).hasCard("sv03.5-025", language: "de") }
        XCTAssertTrue(alerted) // not owned, but alerted
    }

    func testJson_reimport_doesNotDuplicateAlerts_andKeepsTheirLocalState() async throws {
        try await seedSource()
        try await seedAlerts()
        let json = try await export(source, .json)
        try await importText(target, json)
        // The phone's check fires the armed alert after the restore; the older backup must not re-arm it.
        let alerts = GRDBPriceAlertStore(database: target)
        var fired = try await alerts.all().first { $0.uuid == "8a6b3a52-0d55-4bb4-9a4e-2f0c3d1e5a01" }!
        fired.armed = false
        fired.triggeredAt = Instant.parse("2026-11-18T06:00:00Z")
        try await alerts.update([fired])

        let again = try await importText(target, json)

        XCTAssertEqual(again.result, ImportResult(copiesUnchanged: 2, alertsUnchanged: 2))
        XCTAssertFalse(again.schedulesAlertCheck)
        let count = try await alerts.count()
        XCTAssertEqual(count, 2)
        let stored = try await alerts.all().first { $0.uuid == fired.uuid }
        XCTAssertEqual(stored, fired)
    }

    func testImport_skipsAlertsOnCardsNobodyKnows() async throws {
        let json = """
            {"format":"cardindex-backup","version":2,"sets":[],"cards":[],"copies":[],"collections":[],
             "alerts":[{"uuid":"8a6b3a52-0d55-4bb4-9a4e-2f0c3d1e5a03","cardId":"x-1","cardLanguage":"en",
               "source":"CARDMARKET","variant":"NORMAL","direction":"BELOW","thresholdMinor":100,"currency":"EUR",
               "createdAt":"2026-11-01T08:00:00Z","armed":true}]}
            """
        let result = try await importText(target, json).result
        XCTAssertEqual(result, ImportResult(alertsSkipped: 1))
        let count = try await GRDBPriceAlertStore(database: target).count()
        XCTAssertEqual(count, 0)
    }

    /// #134: the wishlist travels in the JSON with its cards, adds no copies, and a second import changes nothing.
    func testJson_roundTripsTheWishlist_withItsCards_andNoCopies() async throws {
        try await seedSource()
        let repo = store(source)
        try await repo.addToWishlist(CardKey(id: "sv03.5-025", language: "de")) // not owned
        try await repo.addToWishlist(CardKey(id: "sv03.5-006", language: "de")) // owned: shows as found

        let json = try await export(source, .json)
        let firstImport = try await importText(target, json).result

        XCTAssertEqual(firstImport.wantedAdded, 2)
        func wanted(_ db: AppDatabase) async throws -> [WantedCardEntity] {
            try await db.read { try WishlistDao($0).all() }.map { var w = $0; w.id = 0; return w }
        }
        let sourceWanted = try await wanted(source)
        let targetWanted = try await wanted(target)
        XCTAssertEqual(targetWanted, sourceWanted)
        let sourceCopies = try await copiesOf(source)
        let targetCopies = try await copiesOf(target)
        XCTAssertEqual(targetCopies, sourceCopies) // the wanted card made no copy
        let list = try await first(store(target).observeWishlist())
        XCTAssertEqual(list.map(\.card.id), ["sv03.5-025", "sv03.5-006"])
        XCTAssertEqual(list.map(\.found), [false, true])
        let count = try await first(store(target).observeWishlistCount())
        XCTAssertEqual(count, 1)

        let again = try await importText(target, json).result
        XCTAssertEqual(again.wantedAdded, 0)
        let all = try await wanted(target)
        XCTAssertEqual(all.count, 2)
    }

    func testImport_skipsWantedCardsNobodyKnows_andKeepsAPrintThatIsWantedAlready() async throws {
        try await target.seedCatalog()
        try await store(target).addToWishlist(CardKey(id: "sv03.5-025", language: "de"))
        let json = """
            {"format":"cardindex-backup","version":3,"sets":[],"cards":[],"copies":[],"collections":[],
             "wanted":[{"uuid":"c41d0f1e-2a3b-4c5d-8e9f-0a1b2c3d4e5f","cardId":"x-1","cardLanguage":"en",
                        "createdAt":"2026-11-18T08:00:00Z"},
                       {"uuid":"d52e1f2a-3b4c-4d5e-9f0a-1b2c3d4e5f60","cardId":"sv03.5-025","cardLanguage":"de",
                        "createdAt":"2026-11-18T08:00:00Z"}]}
            """
        let result = try await importText(target, json).result
        XCTAssertEqual(result, ImportResult(wantedSkipped: 1))
        let all = try await target.read { try WishlistDao($0).all() }
        XCTAssertEqual(all.count, 1)
    }

    /// #127: a row the database rejects rolls the whole import back and reads as a damaged backup.
    func testApply_rejectedRowRollsEverythingBack() async throws {
        try await target.seedCatalog()
        var plan = BackupImportPlan()
        plan.copyInserts = [
            OwnedCopyEntity(cardId: "sv03.5-006", cardLanguage: "de", createdAt: .epoch),
            // No such card: the foreign key refuses it.
            OwnedCopyEntity(cardId: "nope-1", cardLanguage: "en", createdAt: .epoch),
        ]
        do {
            try await store(target).apply(plan)
            XCTFail("The import went through")
        } catch let error as BackupFormatError {
            XCTAssertTrue(error.message.hasPrefix("Backup doesn't fit this app's data: "), error.message)
        }
        let empty = try await store(target).isCollectionEmpty()
        XCTAssertTrue(empty)
    }

    func testImportState_seesOnlyWhatTheFileReferences() async throws {
        try await seedSource()
        let snapshot = try await store(source).backupSnapshot()
        let state = try await store(source).importState(for: snapshot)
        XCTAssertEqual(Set(state.copies.keys), Set(snapshot.copies.map(\.uuid)))
        XCTAssertEqual(state.knownCards, Set(snapshot.copies.map(\.cardKey)))
        XCTAssertEqual(state.customCollections.map(\.name), ["Trade binder"])
        XCTAssertEqual(Set(state.collectionsByUuid.keys), Set(snapshot.collections.map(\.uuid)))
        XCTAssertTrue(state.alertUuids.isEmpty)
        XCTAssertTrue(state.wantedPrints.isEmpty)
    }
}
