// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import XCTest

@testable import Foilark

/// Export → import through `CollectionStoreBackupService`, the real `BackupImportPlanner` and an in-memory store: the
/// files Settings writes are the files it reads back, and importing one twice adds nothing twice (Android `BackupTest`).
final class BackupRoundTripTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_797_000_000)

    private func service(_ store: MemoryCollectionStore) -> CollectionStoreBackupService {
        CollectionStoreBackupService(store: store, now: { SettingsFixtures.later })
    }

    private func text(_ export: BackupExport) -> String { String(decoding: export.contents, as: UTF8.self) }

    // MARK: JSON

    func testJSONExportThenImportRestoresEverythingOnAFreshPhone() async throws {
        let source = SettingsFixtures.populatedStore()
        let export = try await service(source).export(.json, on: date)
        XCTAssertEqual(export.copies, 3)

        // A phone that has no packs yet: the backup brings the catalog rows its copies point to.
        let target = SettingsFixtures.emptyStore(withCatalog: false)
        let result = try await service(target).importBackup(export.contents)

        XCTAssertEqual(result.copiesAdded, 3)
        XCTAssertEqual(result.copiesSkipped, 0)
        XCTAssertEqual(result.collectionsAdded, 1)
        XCTAssertEqual(result.alertsAdded, 1)
        XCTAssertEqual(result.wantedAdded, 1)
        XCTAssertEqual(Set(target.allCopies.map(\.uuid)), Set(SettingsFixtures.copies.map(\.uuid)))
        for original in SettingsFixtures.copies {
            var copy = try XCTUnwrap(target.allCopies.first { $0.uuid == original.uuid })
            // Only the local row id differs.
            copy.id = original.id
            XCTAssertEqual(copy, original)
        }
        XCTAssertEqual(target.allCollections.map(\.name), ["Trade, \"pile\""])
        XCTAssertEqual(target.allMemberships[SettingsFixtures.binder.uuid], [SettingsFixtures.copies[0].uuid, SettingsFixtures.copies[2].uuid])
        XCTAssertEqual(target.allAlerts.map(\.uuid), [SettingsFixtures.alert.uuid])
        XCTAssertEqual(target.allWanted.map(\.uuid), [SettingsFixtures.wanted.uuid])
        XCTAssertEqual(Set(target.allCards.map(\.key)), Set(SettingsFixtures.cards.map(\.key)))
    }

    func testImportingTheSameFileTwiceAddsNothingTwice() async throws {
        let export = try await service(SettingsFixtures.populatedStore()).export(.json, on: date)
        let target = SettingsFixtures.emptyStore()
        _ = try await service(target).importBackup(export.contents)

        let second = try await service(target).importBackup(export.contents)

        XCTAssertEqual(second.copiesAdded, 0)
        XCTAssertEqual(second.copiesUpdated, 0)
        XCTAssertEqual(second.copiesUnchanged, 3)
        XCTAssertEqual(second.alertsAdded, 0)
        XCTAssertEqual(second.alertsUnchanged, 1)
        XCTAssertEqual(second.wantedAdded, 0)
        XCTAssertEqual(target.allCopies.count, 3)
        XCTAssertEqual(target.allCollections.count, 1)
        XCTAssertEqual(target.allAlerts.count, 1)
        XCTAssertEqual(target.allWanted.count, 1)
    }

    func testAnImportIntoTheSourcePhoneChangesNothing() async throws {
        let source = SettingsFixtures.populatedStore()
        let export = try await service(source).export(.json, on: date)
        let result = try await service(source).importBackup(export.contents)
        XCTAssertEqual(result.copiesAdded, 0)
        XCTAssertEqual(result.copiesUpdated, 0)
        XCTAssertEqual(result.copiesUnchanged, 3)
        XCTAssertEqual(source.allCopies.count, 3)
    }

    func testAnImportKeepsCopiesTheBackupDoesNotKnow() async throws {
        let export = try await service(SettingsFixtures.populatedStore()).export(.json, on: date)
        let local = OwnedCopyEntity(cardId: "sv03.5-025", cardLanguage: "en", createdAt: SettingsFixtures.created)
        let target = MemoryCollectionStore(sets: SettingsFixtures.sets, cards: SettingsFixtures.cards, copies: [local])
        _ = try await service(target).importBackup(export.contents)
        XCTAssertEqual(target.allCopies.count, 4)
        XCTAssertTrue(target.allCopies.contains { $0.uuid == local.uuid })
    }

    func testTheJSONFileCarriesTheFormatAndVersion() async throws {
        let export = try await service(SettingsFixtures.populatedStore()).export(.json, on: date)
        let json = text(export)
        XCTAssertTrue(json.contains("\"format\""), json)
        XCTAssertTrue(json.contains(BackupJSON.format))
        XCTAssertTrue(json.contains("2026-11-18T08:30:00Z"), "exportedAt comes from the injected clock")
    }

    // MARK: CSV

    func testCSVExportHasTheColumnsAndOneRowPerCopy() async throws {
        let export = try await service(SettingsFixtures.populatedStore()).export(.csv, on: date)
        // A byte order mark first, so Excel reads UTF-8; rows end in CRLF, as Android writes them.
        let rows = text(export).components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertEqual(rows.first, "\u{FEFF}" + BackupCSV.columns.joined(separator: ","))
        XCTAssertEqual(rows.count, 1 + 3)
        XCTAssertTrue(rows.dropFirst().allSatisfy { $0.hasPrefix("00000000-0000-4000-8000-00000000000") })
    }

    func testCSVExportThenImportRestoresCopiesAndBindersButNotAlerts() async throws {
        let export = try await service(SettingsFixtures.populatedStore()).export(.csv, on: date)
        let target = SettingsFixtures.emptyStore()

        let result = try await service(target).importBackup(export.contents)

        XCTAssertEqual(result.copiesAdded, 3)
        XCTAssertFalse(result.hasAlerts, "the CSV is one row per copy; alerts and the wishlist are JSON only")
        XCTAssertTrue(target.allAlerts.isEmpty)
        XCTAssertEqual(Set(target.allCopies.map(\.uuid)), Set(SettingsFixtures.copies.map(\.uuid)))
        // The binder is named in the CSV and created on import, with the two copies in it.
        XCTAssertEqual(target.allCollections.map(\.name), ["Trade, \"pile\""])
        let binder = try XCTUnwrap(target.allCollections.first)
        XCTAssertEqual(target.allMemberships[binder.uuid]?.count, 2)
        XCTAssertEqual(result.collectionsAdded, 1)
    }

    func testCSVImportIsIdempotentToo() async throws {
        let export = try await service(SettingsFixtures.populatedStore()).export(.csv, on: date)
        let target = SettingsFixtures.emptyStore()
        _ = try await service(target).importBackup(export.contents)
        let again = try await service(target).importBackup(export.contents)
        XCTAssertEqual(again.copiesAdded, 0)
        XCTAssertEqual(again.copiesUnchanged, 3)
        XCTAssertEqual(target.allCollections.count, 1)
    }

    /// The CSV names each copy's set and card, so a phone without the pack still gets the catalog rows it needs.
    func testCSVImportBringsTheCatalogRowsToAPhoneWithoutThePack() async throws {
        let export = try await service(SettingsFixtures.populatedStore()).export(.csv, on: date)
        let target = SettingsFixtures.emptyStore(withCatalog: false)
        let result = try await service(target).importBackup(export.contents)
        XCTAssertEqual(result.copiesAdded, 3)
        XCTAssertEqual(result.copiesSkipped, 0)
        XCTAssertEqual(Set(target.allCards.map(\.key)), Set(SettingsFixtures.cards.map(\.key)))
    }

    /// Android: "Copies of cards neither the backup nor this phone's catalog has" are skipped, not a failure.
    func testCopiesOfCardsNeitherTheFileNorThePhoneKnowAreSkipped() async throws {
        let orphan = OwnedCopyEntity(cardId: "xy1-1", cardLanguage: "en", createdAt: SettingsFixtures.created)
        let file = BackupJSON.write(
            BackupData(sets: [], cards: [], copies: [orphan, SettingsFixtures.copies[0]], collections: [], memberships: [:]),
            exportedAt: SettingsFixtures.later
        )
        let target = SettingsFixtures.emptyStore()

        let result = try await service(target).importBackup(Data(file.utf8))

        XCTAssertEqual(result.copiesSkipped, 1)
        XCTAssertEqual(result.copiesAdded, 1)
        XCTAssertEqual(target.allCopies.map(\.uuid), [SettingsFixtures.copies[0].uuid])
    }

    // MARK: Errors

    func testAFileThatIsNoBackupIsRefusedAndChangesNothing() async throws {
        let target = SettingsFixtures.populatedStore()
        do {
            _ = try await service(target).importBackup(Data("{\"format\":\"not-ours\",\"version\":1}".utf8))
            XCTFail("expected an error")
        } catch is BackupFormatError {
            XCTAssertEqual(target.allCopies.count, 3)
        }
    }

    func testAnAlertImportSchedulesTheDailyCheck() async throws {
        let export = try await service(SettingsFixtures.populatedStore()).export(.json, on: date)
        let scheduled = FxFlag()
        var importer = service(SettingsFixtures.emptyStore())
        importer.onAlertsImported = { scheduled.set() }
        _ = try await importer.importBackup(export.contents)
        XCTAssertTrue(scheduled.value)
    }

    func testTheRestoreReadsAndWritesInOneTransaction() async throws {
        let export = try await service(SettingsFixtures.populatedStore()).export(.json, on: date)
        let target = SettingsFixtures.emptyStore()
        _ = try await service(target).importBackup(export.contents)
        XCTAssertEqual(target.transactionalImports, 1)
        XCTAssertEqual(target.piecewiseApplies, 0, "state read and plan applied in separate steps")
    }

    // MARK: File names

    func testFileNamesAreTheBackupPrefixAndTheLocalDate() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        // 2026-12-13 23:30 UTC is already the 14th in Berlin.
        let late = Date(timeIntervalSince1970: 1_797_204_600)
        XCTAssertEqual(BackupFileNames.stamp(late, calendar: calendar), "2026-12-14")
        XCTAssertEqual(BackupFileNames.fileName(.json, on: late, calendar: calendar), "cardindex-backup-2026-12-14.json")
        XCTAssertEqual(BackupFileNames.fileName(.csv, on: late, calendar: calendar), "cardindex-backup-2026-12-14.csv")
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        XCTAssertEqual(BackupFileNames.stamp(late, calendar: calendar), "2026-12-13")
    }
}

/// A flag set from a `@Sendable` closure.
private final class FxFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool { lock.withLock { flag } }
    func set() { lock.withLock { flag = true } }
}
