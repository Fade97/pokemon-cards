// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import XCTest
@testable import FoilarkCore

/// Port of android `data/backup/BackupTest.kt`, with `FxMemoryDatabase` in place of two Room databases.
final class BackupTests: XCTestCase {
    private var source: FxMemoryDatabase!
    private var target: FxMemoryDatabase!

    override func setUp() {
        source = FxMemoryDatabase()
        target = FxMemoryDatabase()
    }

    /// Two copies (one graded, with purchase data) and a binder holding one of them.
    private func seedSource() {
        source.seedCatalog()
        let binder = source.createCollection("Trade binder", "Doubles, \"for trade\"")
        source.saveCopy(OwnedCopyEntity(
            cardId: "sv03.5-006", cardLanguage: "de", quantity: 2, finish: .holo, edition: .firstEdition, condition: .lightlyPlayed,
            purchasePriceCents: 2450, purchaseCurrency: "EUR", purchaseDate: fxDay("2025-08-02"), createdAt: .epoch
        ), collectionIds: [binder])
        source.advance(60)
        source.saveCopy(OwnedCopyEntity(cardId: "SV2a-006", cardLanguage: "ja", grader: .psa, grade: "9", createdAt: .epoch), collectionIds: [])
    }

    /// Two alerts: one armed on a card the user owns, one that already fired, on a card they don't own.
    private func seedAlerts() {
        source.alerts += [
            PriceAlertEntity(uuid: "8a6b3a52-0d55-4bb4-9a4e-2f0c3d1e5a01", cardId: "sv03.5-006", cardLanguage: "de", source: .cardmarket,
                             variant: .holo, direction: .above, thresholdMinor: 5000, currency: "EUR",
                             createdAt: fxInstant("2026-11-01T08:00:00Z"), triggeredAt: nil, armed: true),
            PriceAlertEntity(uuid: "8a6b3a52-0d55-4bb4-9a4e-2f0c3d1e5a02", cardId: "sv03.5-025", cardLanguage: "de", source: .tcgplayer,
                             variant: .reverseHolo, direction: .below, thresholdMinor: 199, currency: "USD",
                             createdAt: fxInstant("2026-11-02T08:00:00Z"), triggeredAt: fxInstant("2026-11-10T06:00:00Z"), armed: false),
        ]
    }

    func testJsonRoundTripsIntoAnEmptyDatabaseIncludingTheCatalogItNeeds() throws {
        seedSource()
        let json = source.export(.json)

        let result = try target.importText(json)

        XCTAssertEqual(result, ImportResult(copiesAdded: 2, collectionsAdded: 1))
        XCTAssertEqual(target.copiesForComparison, source.copiesForComparison) // uuids, timestamps, every field
        let binder = try XCTUnwrap(target.customCollections.first)
        XCTAssertEqual(target.customCollections.count, 1)
        XCTAssertEqual(binder.name, "Trade binder")
        XCTAssertEqual(target.cardCount(binder), 2)
        XCTAssertEqual(binder.description, "Doubles, \"for trade\"")
        XCTAssertEqual(target.snapshot().sets.first { $0.id == "SV2a" }?.name, "ポケモンカード151")
    }

    func testJsonImportIsIdempotent() throws {
        seedSource()
        let json = source.export(.json)
        try target.importText(json)

        let again = try target.importText(json)

        XCTAssertEqual(again, ImportResult(copiesUnchanged: 2))
        XCTAssertEqual(target.copies.count, 2)
        XCTAssertEqual(target.customCollections.count, 1)
        XCTAssertEqual(target.cardCount(target.customCollections[0]), 2)
    }

    func testJsonNewerSideWins() throws {
        seedSource()
        let json = source.export(.json)
        try target.importText(json)

        // The phone's copy changes after the backup: an older backup must not undo that.
        var local = try XCTUnwrap(target.copies.first { $0.cardId == "sv03.5-006" })
        target.advance(60)
        local.quantity = 5
        target.saveCopy(local, collectionIds: [])
        XCTAssertEqual(try target.importText(json), ImportResult(copiesUnchanged: 2))
        XCTAssertEqual(target.copy(uuid: local.uuid)?.quantity, 5)

        // A newer backup replaces it.
        var sourceCopy = try XCTUnwrap(source.copy(uuid: local.uuid))
        source.advance(120)
        sourceCopy.quantity = 7
        source.saveCopy(sourceCopy, collectionIds: [])
        let newer = try target.importText(source.export(.json))
        XCTAssertEqual(newer.copiesUpdated, 1)
        XCTAssertEqual(target.copy(uuid: local.uuid)?.quantity, 7)
    }

    /// The picked binder cover (#172) travels with the binder, and a newer backup's pick replaces the phone's.
    func testJsonCarriesTheBinderCover() throws {
        seedSource()
        let binder = source.customCollections[0]
        let inBinder = try XCTUnwrap(source.copies.first { $0.cardId == "sv03.5-006" })
        source.advance(60)
        source.updateCollection(id: binder.id, name: binder.name, description: binder.description, cover: inBinder.uuid)

        let json = source.export(.json)
        XCTAssertTrue(json.contains("\"coverCopyUuid\": \"\(inBinder.uuid)\""))
        try target.importText(json)
        XCTAssertEqual(target.customCollections[0].coverCopyUuid, inBinder.uuid)

        // Back to the automatic cover on the source, later: the newer backup clears the pick.
        source.advance(60)
        source.updateCollection(id: binder.id, name: binder.name, description: binder.description, cover: nil)
        let newer = try target.importText(source.export(.json))
        XCTAssertEqual(newer.collectionsUpdated, 1)
        XCTAssertNil(target.customCollections[0].coverCopyUuid)
    }

    func testJsonRejectsForeignAndNewerFiles() {
        XCTAssertThrowsError(try BackupJSON.read(#"{"hello":1}"#)) { XCTAssertEqual(($0 as? BackupFormatError)?.message, "Not a Foilark backup") }
        XCTAssertThrowsError(try BackupJSON.read(#"{"format":"cardindex-backup","version":4}"#)) {
            XCTAssertEqual(($0 as? BackupFormatError)?.message, "Backup is from a newer app version (4)")
        }
        XCTAssertThrowsError(try BackupJSON.read("not json")) { XCTAssertEqual(($0 as? BackupFormatError)?.message, "Not a JSON file") }
        XCTAssertThrowsError(try BackupJSON.read(#"{"format":"cardindex-backup"}"#)) { XCTAssertEqual(($0 as? BackupFormatError)?.message, "Backup has no version") }
    }

    func testCsvRoundTripsAndMatchesCollectionsByName() throws {
        seedSource()
        let csv = source.export(.csv)
        XCTAssertTrue(csv.hasPrefix("\u{FEFF}uuid,card_id,language,"))

        target.seedCatalog()
        let existing = target.createCollection("trade binder", nil) // same name, other case

        let result = try target.importText(csv)

        XCTAssertEqual(result.copiesAdded, 2)
        XCTAssertEqual(result.collectionsAdded, 0)
        XCTAssertEqual(target.copiesForComparison, source.copiesForComparison)
        let copy = try XCTUnwrap(target.copies.first { $0.cardId == "sv03.5-006" })
        XCTAssertEqual(target.collectionIds(ofCopy: copy.id), [existing])

        XCTAssertEqual(try target.importText(csv), ImportResult(copiesUnchanged: 2))
    }

    func testCsvEditedInASpreadsheetUpdatesTheCopy() throws {
        seedSource()
        try target.importText(source.export(.json))
        let csv = target.export(.csv)

        // Same updated_at as on the phone: the edit still applies, and counts as the newest change.
        let edited = csv.replacingOccurrences(of: ",2,HOLO,FIRST_EDITION,", with: ",3,HOLO,FIRST_EDITION,")
        XCTAssertNotEqual(edited, csv)
        target.advance(600)
        let result = try target.importText(edited)

        XCTAssertEqual(result.copiesUpdated, 1)
        let copy = try XCTUnwrap(target.copies.first { $0.cardId == "sv03.5-006" })
        XCTAssertEqual(copy.quantity, 3)
        XCTAssertEqual(copy.updatedAt, target.clock)
    }

    func testCsvQuotedFieldsAndNewRowsWithoutUuid() throws {
        target.seedCatalog()
        let csv = "card_id,language,set_id,number,name,quantity,purchase_price,collections\r\n" +
            "sv03.5-001,en,sv03.5,001,\"Bulbasaur, the \"\"seed\"\"\",2,\"1,50\",Wishlist | Binder\r\n"

        let result = try target.importText(csv)

        XCTAssertEqual(result.copiesAdded, 1)
        XCTAssertEqual(result.collectionsAdded, 2)
        XCTAssertEqual(target.copies.count, 1)
        XCTAssertEqual(target.copies[0].quantity, 2)
        XCTAssertEqual(target.copies[0].purchasePriceCents, 150)
        XCTAssertNotNil(target.copies[0].purchaseCurrency)
        XCTAssertEqual(Set(target.customCollections.map(\.name)), ["Wishlist", "Binder"])
        XCTAssertThrowsError(try BackupCSV.read("card_id,language\r\nx,en\r\n", now: target.clock)) {
            XCTAssertEqual(($0 as? BackupFormatError)?.message, "Column set_id is missing")
        }
        XCTAssertEqual(Csv.parse("a,\"b,c\",\"d\"\"e\",\"multi\nline\"\r\n"), [["a", "b,c", "d\"e", "multi\nline"]])
    }

    func testCsvFormulaLikeTextIsMarkedAsTextAndComesBackUnchanged() throws {
        seedSource()
        let formula = source.createCollection("=HYPERLINK(\"http://x\")", nil)
        source.saveCopy(try XCTUnwrap(source.copies.first { $0.cardId == "sv03.5-006" }), collectionIds: [formula])
        let csv = source.export(.csv)
        // #131: no cell starts with a formula character.
        XCTAssertFalse(Csv.parse(csv).joined().contains { $0.first.map { "=+-@".contains($0) } ?? false })
        XCTAssertTrue(csv.contains("'=HYPERLINK"))

        target.seedCatalog()
        try target.importText(csv)
        XCTAssertTrue(target.customCollections.contains { $0.name == "=HYPERLINK(\"http://x\")" })
        XCTAssertEqual(Csv.unguard("'plain"), "'plain") // a real leading quote stays
        for text in ["'=1+1", "'plain", "''", "=x", "-5", "plain"] {
            XCTAssertEqual(Csv.unguard(Csv.guardField(text)!), text)
        }
    }

    func testImportRejectsQuantitiesBelowOneAndLeavesTheDataAsItWas() {
        target.seedCatalog()
        for q in [0, -3] {
            let row = "card_id,language,set_id,number,name,quantity\r\nsv03.5-001,en,sv03.5,001,Bulbasaur,\(q)\r\n"
            XCTAssertThrowsError(try BackupCSV.read(row, now: target.clock)) {
                XCTAssertEqual(($0 as? BackupFormatError)?.message, "Row 2: quantity \(q)")
            }
        }
        let json = """
            {"format":"cardindex-backup","version":1,"sets":[],"cards":[],"collections":[],
             "copies":[{"uuid":"6f1c3c2e-6a43-4c39-9bb6-0f5f8a1e2b3c","cardId":"sv03.5-001","cardLanguage":"en","quantity":-1,
               "finish":"NORMAL","edition":"UNLIMITED","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z"}]}
            """
        XCTAssertThrowsError(try target.importText(json)) {
            XCTAssertEqual(($0 as? BackupFormatError)?.message, "Backup is damaged: quantity -1")
        }
        XCTAssertEqual(target.copies, [])
    }

    func testImportRefusesAFileOverTheCap() throws {
        XCTAssertThrowsError(try BackupFile.text(Data(repeating: 97, count: 2048), max: 1024)) {
            XCTAssertTrue(($0 as? BackupFormatError)?.message.contains("larger than") == true)
        }
        XCTAssertEqual(try BackupFile.text(Data("abc".utf8), max: 1024), "abc")
    }

    func testImportSkipsCopiesOfCardsNobodyKnows() throws {
        let json = """
            {"format":"cardindex-backup","version":1,"sets":[],"cards":[],"collections":[],
             "copies":[{"uuid":"6f1c3c2e-6a43-4c39-9bb6-0f5f8a1e2b3c","cardId":"x-1","cardLanguage":"en","quantity":1,
               "finish":"NORMAL","edition":"UNLIMITED","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z"}]}
            """
        XCTAssertEqual(try target.importText(json), ImportResult(copiesSkipped: 1))
    }

    func testJsonRoundTripsAlertsWithTheirUuidsStateAndCards() throws {
        seedSource()
        seedAlerts()
        let json = source.export(.json)
        XCTAssertTrue(json.contains("\"version\": \(BackupJSON.version)"))

        let result = try target.importText(json)

        XCTAssertEqual(result.alertsAdded, 2)
        XCTAssertEqual(target.alerts, source.alerts) // uuids, armed, triggeredAt, every field
        XCTAssertTrue(target.hasCard(CardKey(id: "sv03.5-025", language: "de"))) // not owned, but alerted
        XCTAssertEqual(target.alertSchedules, 1)
    }

    func testJsonReimportDoesNotDuplicateAlertsAndKeepsTheirLocalState() throws {
        seedSource()
        seedAlerts()
        let json = source.export(.json)
        try target.importText(json)
        // The phone's check fires the armed alert after the restore; the older backup must not re-arm it.
        let index = try XCTUnwrap(target.alerts.firstIndex { $0.uuid == "8a6b3a52-0d55-4bb4-9a4e-2f0c3d1e5a01" })
        target.alerts[index].armed = false
        target.alerts[index].triggeredAt = fxInstant("2026-11-18T06:00:00Z")
        let fired = target.alerts[index]

        let again = try target.importText(json)

        XCTAssertEqual(again, ImportResult(copiesUnchanged: 2, alertsUnchanged: 2))
        XCTAssertEqual(target.alerts.count, 2)
        XCTAssertEqual(target.alerts.first { $0.uuid == fired.uuid }, fired)
        XCTAssertEqual(target.alertSchedules, 1) // only the first import added alerts
    }

    func testJsonVersion1WithoutAlertsStillImports() throws {
        target.seedCatalog()
        let json = """
            {"format":"cardindex-backup","version":1,"exportedAt":"2026-11-17T10:00:00Z","sets":[],"cards":[],
             "copies":[{"uuid":"6f1c3c2e-6a43-4c39-9bb6-0f5f8a1e2b3c","cardId":"sv03.5-006","cardLanguage":"de",
               "quantity":1,"finish":"HOLO","edition":"UNLIMITED","createdAt":"2026-01-01T00:00:00Z",
               "updatedAt":"2026-01-01T00:00:00Z"}],
             "collections":[]}
            """
        let result = try target.importText(json)
        XCTAssertEqual(result, ImportResult(copiesAdded: 1))
        XCTAssertFalse(result.hasAlerts)
        XCTAssertEqual(target.alerts.count, 0)
        XCTAssertEqual(target.alertSchedules, 0)
    }

    func testImportSkipsAlertsOnCardsNobodyKnows() throws {
        let json = """
            {"format":"cardindex-backup","version":2,"sets":[],"cards":[],"copies":[],"collections":[],
             "alerts":[{"uuid":"8a6b3a52-0d55-4bb4-9a4e-2f0c3d1e5a03","cardId":"x-1","cardLanguage":"en",
               "source":"CARDMARKET","variant":"NORMAL","direction":"BELOW","thresholdMinor":100,"currency":"EUR",
               "createdAt":"2026-11-01T08:00:00Z","armed":true}]}
            """
        XCTAssertEqual(try target.importText(json), ImportResult(alertsSkipped: 1))
        XCTAssertEqual(target.alerts.count, 0)
        XCTAssertEqual(target.alertSchedules, 0)
    }

    func testCsvStaysOneRowPerCopyWithoutAlerts() {
        seedSource()
        seedAlerts()
        let lines = source.export(.csv).trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\r\n")
        XCTAssertEqual(lines.count, 1 + 2) // header + the two copies, nothing for the alerts
        XCTAssertFalse(lines.contains { $0.contains("sv03.5-025") })
    }

    /// #134: the wishlist travels in the JSON with its cards, adds no copies, and a second import changes nothing.
    func testJsonRoundTripsTheWishlistWithItsCardsAndNoCopies() throws {
        seedSource()
        source.addToWishlist(CardKey(id: "sv03.5-025", language: "de")) // not owned
        source.addToWishlist(CardKey(id: "sv03.5-006", language: "de")) // owned: shows as found

        let json = source.export(.json)
        let first = try target.importText(json)

        XCTAssertEqual(first.wantedAdded, 2)
        func zeroIds(_ list: [WantedCardEntity]) -> [WantedCardEntity] { list.map { var w = $0; w.id = 0; return w } }
        XCTAssertEqual(zeroIds(target.wanted), zeroIds(source.wanted))
        XCTAssertEqual(target.copiesForComparison, source.copiesForComparison) // the wanted card made no copy
        XCTAssertEqual(target.wishlist.map(\.card.id), ["sv03.5-025", "sv03.5-006"])
        XCTAssertEqual(target.wishlist.map(\.found), [false, true])
        XCTAssertEqual(target.wishlistCount, 1)

        XCTAssertEqual(try target.importText(json).wantedAdded, 0)
        XCTAssertEqual(target.wanted.count, 2)
    }

    func testImportSkipsWantedCardsNobodyKnowsAndKeepsAPrintThatIsWantedAlready() throws {
        target.seedCatalog()
        target.addToWishlist(CardKey(id: "sv03.5-025", language: "de"))
        let json = """
            {"format":"cardindex-backup","version":3,"sets":[],"cards":[],"copies":[],"collections":[],
             "wanted":[{"uuid":"c41d0f1e-2a3b-4c5d-8e9f-0a1b2c3d4e5f","cardId":"x-1","cardLanguage":"en",
                        "createdAt":"2026-11-18T08:00:00Z"},
                       {"uuid":"d52e1f2a-3b4c-4d5e-9f0a-1b2c3d4e5f60","cardId":"sv03.5-025","cardLanguage":"de",
                        "createdAt":"2026-11-18T08:00:00Z"}]}
            """
        XCTAssertEqual(try target.importText(json), ImportResult(wantedSkipped: 1))
        XCTAssertEqual(target.wanted.count, 1)
    }
}

/// Android → iOS → Android: a backup exactly as the phone writes it (org.json `toString(2)`, field order, `\/`
/// escapes, ISO dates, minor units) reads into the same data, and writing that data again gives the same bytes.
/// Built from the sample data of `BackupTest` (`seedSource`, `seedAlerts`, the wishlist test).
final class BackupFixtureTests: XCTestCase {
    static let androidJSON = """
        {
          "format": "cardindex-backup",
          "version": 3,
          "exportedAt": "2026-11-17T10:02:00Z",
          "sets": [
            {
              "id": "SV2a",
              "name": "ポケモンカード151",
              "series": "SV",
              "language": "ja",
              "printedTotal": 165,
              "region": "JP"
            },
            {
              "id": "sv03.5",
              "name": "151",
              "series": "Scarlet & Violet",
              "language": "en",
              "printedTotal": 165,
              "region": "INTERNATIONAL"
            }
          ],
          "cards": [
            {
              "id": "SV2a-006",
              "language": "ja",
              "setId": "SV2a",
              "localId": "006",
              "name": "Card 006",
              "energyType": "FIRE"
            },
            {
              "id": "sv03.5-006",
              "language": "de",
              "setId": "sv03.5",
              "localId": "006",
              "name": "Glumanda \\"Feuer\\"",
              "rarity": "Common",
              "energyType": "FIRE",
              "imageUrl": "https:\\/\\/assets.tcgdex.net\\/de\\/sv\\/sv03.5\\/006"
            },
            {
              "id": "sv03.5-025",
              "language": "de",
              "setId": "sv03.5",
              "localId": "025",
              "name": "Card 025",
              "energyType": "LIGHTNING"
            }
          ],
          "copies": [
            {
              "uuid": "0b6f2a9e-3c1d-4e5f-8a7b-9c0d1e2f3a4b",
              "cardId": "sv03.5-006",
              "cardLanguage": "de",
              "quantity": 2,
              "finish": "HOLO",
              "edition": "FIRST_EDITION",
              "condition": "LIGHTLY_PLAYED",
              "purchasePriceMinor": 2450,
              "purchaseCurrency": "EUR",
              "purchaseDate": "2025-08-02",
              "createdAt": "2026-11-17T10:00:00Z",
              "updatedAt": "2026-11-17T10:00:00Z"
            },
            {
              "uuid": "1c7a3b0f-4d2e-4f60-9b8c-0d1e2f3a4b5c",
              "cardId": "SV2a-006",
              "cardLanguage": "ja",
              "quantity": 1,
              "finish": "NORMAL",
              "edition": "UNLIMITED",
              "grader": "PSA",
              "grade": "9",
              "createdAt": "2026-11-17T10:01:00.250Z",
              "updatedAt": "2026-11-17T10:01:00.250Z"
            }
          ],
          "collections": [
            {
              "uuid": "2d8b4c1a-5e3f-4a71-8c9d-1e2f3a4b5c6d",
              "name": "Trade binder",
              "description": "Doubles, \\"for trade\\"",
              "coverCopyUuid": "0b6f2a9e-3c1d-4e5f-8a7b-9c0d1e2f3a4b",
              "updatedAt": "2026-11-17T10:00:00Z",
              "copies": [
                "0b6f2a9e-3c1d-4e5f-8a7b-9c0d1e2f3a4b"
              ]
            }
          ],
          "alerts": [
            {
              "uuid": "8a6b3a52-0d55-4bb4-9a4e-2f0c3d1e5a01",
              "cardId": "sv03.5-006",
              "cardLanguage": "de",
              "source": "CARDMARKET",
              "variant": "HOLO",
              "direction": "ABOVE",
              "thresholdMinor": 5000,
              "currency": "EUR",
              "createdAt": "2026-11-01T08:00:00Z",
              "armed": true
            },
            {
              "uuid": "8a6b3a52-0d55-4bb4-9a4e-2f0c3d1e5a02",
              "cardId": "sv03.5-025",
              "cardLanguage": "de",
              "source": "TCGPLAYER",
              "variant": "REVERSE_HOLO",
              "direction": "BELOW",
              "thresholdMinor": 199,
              "currency": "USD",
              "createdAt": "2026-11-02T08:00:00Z",
              "triggeredAt": "2026-11-10T06:00:00Z",
              "armed": false
            }
          ],
          "wanted": [
            {
              "uuid": "c41d0f1e-2a3b-4c5d-8e9f-0a1b2c3d4e5f",
              "cardId": "sv03.5-025",
              "cardLanguage": "de",
              "createdAt": "2026-11-18T08:00:00Z",
              "updatedAt": "2026-11-18T08:00:00Z"
            }
          ]
        }
        """

    func testAnAndroidBackupReadsAndWritesBackByteForByte() throws {
        let data = try BackupJSON.read(Self.androidJSON)

        XCTAssertEqual(data.sets.map(\.id), ["SV2a", "sv03.5"])
        let glumanda = try XCTUnwrap(data.cards.first { $0.id == "sv03.5-006" })
        XCTAssertEqual(glumanda.name, "Glumanda \"Feuer\"")
        XCTAssertEqual(glumanda.imageUrl, "https://assets.tcgdex.net/de/sv/sv03.5/006")
        XCTAssertEqual(glumanda.rarity, "Common")
        let copy = data.copies[0]
        XCTAssertEqual(copy.purchasePriceCents, 2450)
        XCTAssertEqual(copy.purchaseDate, fxDay("2025-08-02"))
        XCTAssertEqual(copy.edition, .firstEdition)
        XCTAssertEqual(data.copies[1].condition, nil)
        XCTAssertEqual(data.copies[1].createdAt.epochMilliseconds % 1000, 250)
        XCTAssertEqual(data.collections[0].kind, .custom)
        XCTAssertEqual(data.memberships, ["2d8b4c1a-5e3f-4a71-8c9d-1e2f3a4b5c6d": ["0b6f2a9e-3c1d-4e5f-8a7b-9c0d1e2f3a4b"]])
        XCTAssertEqual(data.alerts[1].triggeredAt, fxInstant("2026-11-10T06:00:00Z"))
        XCTAssertFalse(data.alerts[1].armed)
        XCTAssertEqual(data.wanted[0].cardKey, CardKey(id: "sv03.5-025", language: "de"))

        XCTAssertEqual(BackupJSON.write(data, exportedAt: fxInstant("2026-11-17T10:02:00Z")), Self.androidJSON)
    }

    func testTheCsvOfTheFixtureReadsBackToTheSameCopies() throws {
        let data = try BackupJSON.read(Self.androidJSON)
        let csv = BackupCSV.write(data)
        let lines = csv.components(separatedBy: "\r\n")
        XCTAssertEqual(lines[0], "\u{FEFF}" + BackupCSV.columns.joined(separator: ","))
        XCTAssertEqual(lines[1], "0b6f2a9e-3c1d-4e5f-8a7b-9c0d1e2f3a4b,sv03.5-006,de,sv03.5,151,165,INTERNATIONAL,006,\"Glumanda \"\"Feuer\"\"\","
            + "2,HOLO,FIRST_EDITION,LIGHTLY_PLAYED,,,24.50,EUR,2025-08-02,Trade binder,2026-11-17T10:00:00Z,2026-11-17T10:00:00Z")
        XCTAssertEqual(lines.last, "")

        let back = try BackupCSV.read(csv, now: .epoch)
        XCTAssertEqual(back.data.copies, data.copies)
        XCTAssertEqual(back.collectionNames, ["0b6f2a9e-3c1d-4e5f-8a7b-9c0d1e2f3a4b": ["Trade binder"]])
        XCTAssertEqual(back.data.sets.map(\.id), ["sv03.5", "SV2a"])
        XCTAssertEqual(back.data.cards.first { $0.id == "SV2a-006" }?.name, "Card 006")
    }

    func testOrgJsonLeniencyIsKept() throws {
        // Numbers as strings and missing optional fields read as on Android.
        let json = """
            {"format":"cardindex-backup","version":"2","sets":[{"id":"s","name":"S","language":"en"}],
             "cards":[{"id":"s-1","setId":"s","localId":"1","name":"One","language":"en","rarity":""}],
             "copies":[{"uuid":"6F1C3C2E-6A43-4C39-9BB6-0F5F8A1E2B3C","cardId":"s-1","cardLanguage":"en","purchasePriceMinor":"150",
               "createdAt":"2026-01-01T00:00:00Z"}]}
            """
        let data = try BackupJSON.read(json)
        XCTAssertEqual(data.sets[0].series, "")
        XCTAssertEqual(data.sets[0].printedTotal, 0)
        XCTAssertEqual(data.sets[0].region, .international)
        XCTAssertNil(data.cards[0].rarity) // empty is none
        XCTAssertEqual(data.copies[0].uuid, "6f1c3c2e-6a43-4c39-9bb6-0f5f8a1e2b3c")
        XCTAssertEqual(data.copies[0].quantity, 1)
        XCTAssertEqual(data.copies[0].condition, nil)
        XCTAssertEqual(data.copies[0].purchasePriceCents, 150)
        XCTAssertEqual(data.copies[0].updatedAt, data.copies[0].createdAt)
        XCTAssertThrowsError(try BackupJSON.read(json.replacingOccurrences(of: "\"en\"}]", with: "\"en\",\"region\":\"MARS\"}]"))) {
            XCTAssertTrue(($0 as? BackupFormatError)?.message.hasPrefix("Backup is damaged: ") == true)
        }
    }

    func testFileTypeIsToldApartByContent() throws {
        XCTAssertEqual(try BackupFile.parse("\u{FEFF}\n " + BackupFixtureTests.androidJSON, now: .epoch).type, .json)
        XCTAssertEqual(try BackupFile.parse("card_id,language,set_id,number,name\r\ns-1,en,s,1,One\r\n", now: .epoch).type, .csv)
        XCTAssertThrowsError(try BackupFile.parse("", now: .epoch)) { XCTAssertEqual(($0 as? BackupFormatError)?.message, "Empty file") }
    }
}
