// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The live schema equals Room's v11 (android `app/schemas/…/11.json`), column for column. Counterpart of Room's
/// `SchemaMigrationTest.everyExportedVersion_migratesToCurrentEntities`, which checks the same against Room's entities.
final class SchemaTests: XCTestCase {
    private var db: AppDatabase!

    override func setUp() async throws {
        db = try inMemoryDatabase()
    }

    func testEveryTableAndIndexOfRoomIsPresent_andNothingElse() async throws {
        let tables = try await db.tableNames()
        XCTAssertEqual(tables, Set(Schema.tables))
        XCTAssertEqual(tables.count, 14)
        let indexes = try await db.indexNames()
        XCTAssertEqual(indexes, Set(Schema.indexes))
    }

    func testSQLiteStoresRoomsStatementsVerbatim() async throws {
        for sql in Schema.v1 {
            // `CREATE TABLE IF NOT EXISTS `x` (` → name x. SQLite may drop IF NOT EXISTS from the stored text.
            let name = String(sql.split(separator: "`")[1])
            let stored = try await db.storedSQL(name)
            func normalized(_ s: String?) -> String? { s?.replacingOccurrences(of: " IF NOT EXISTS", with: "") }
            XCTAssertEqual(normalized(stored), normalized(sql), name)
        }
    }

    func testUserVersionIsRooms_andForeignKeysAreOn() async throws {
        let version = try await db.userVersion()
        XCTAssertEqual(version, 11)
        let foreignKeys = try await db.foreignKeysEnabled()
        XCTAssertTrue(foreignKeys)
    }

    /// Room's v11 columns: name, type, NOT NULL, default, primary key position.
    func testColumnsMatchRoom() async throws {
        typealias C = (String, String, Bool, String?, Int)
        let expected: [String: [C]] = [
            "card_sets": [
                ("id", "TEXT", true, nil, 1), ("name", "TEXT", true, nil, 0), ("series", "TEXT", true, nil, 0),
                ("language", "TEXT", true, nil, 0), ("printedTotal", "INTEGER", true, nil, 0), ("region", "TEXT", true, nil, 0),
                ("retired", "INTEGER", true, nil, 0), ("code", "TEXT", false, nil, 0),
            ],
            "cards": [
                ("id", "TEXT", true, nil, 1), ("setId", "TEXT", true, nil, 0), ("localId", "TEXT", true, nil, 0),
                ("name", "TEXT", true, nil, 0), ("language", "TEXT", true, nil, 2), ("rarity", "TEXT", false, nil, 0),
                ("energyType", "TEXT", false, nil, 0), ("imageUrl", "TEXT", false, nil, 0), ("retired", "INTEGER", true, nil, 0),
                ("numberKey", "TEXT", true, "''", 0), ("printings", "TEXT", false, nil, 0),
            ],
            "owned_copies": [
                ("id", "INTEGER", true, nil, 1), ("uuid", "TEXT", true, nil, 0), ("cardId", "TEXT", true, nil, 0),
                ("cardLanguage", "TEXT", true, nil, 0), ("quantity", "INTEGER", true, nil, 0), ("finish", "TEXT", true, nil, 0),
                ("edition", "TEXT", true, nil, 0), ("condition", "TEXT", false, nil, 0), ("grader", "TEXT", false, nil, 0),
                ("grade", "TEXT", false, nil, 0), ("purchasePriceCents", "INTEGER", false, nil, 0),
                ("purchaseCurrency", "TEXT", false, nil, 0), ("purchaseDate", "TEXT", false, nil, 0),
                ("createdAt", "INTEGER", true, nil, 0), ("updatedAt", "INTEGER", true, nil, 0),
            ],
            "collections": [
                ("id", "INTEGER", true, nil, 1), ("uuid", "TEXT", true, nil, 0), ("name", "TEXT", true, nil, 0),
                ("description", "TEXT", false, nil, 0), ("kind", "TEXT", true, nil, 0), ("setId", "TEXT", false, nil, 0),
                ("updatedAt", "INTEGER", true, nil, 0), ("coverCopyUuid", "TEXT", false, nil, 0),
            ],
            "collection_copies": [("collectionId", "INTEGER", true, nil, 1), ("copyId", "INTEGER", true, nil, 2)],
            "cached_prices": [
                ("cardId", "TEXT", true, nil, 1), ("source", "TEXT", true, nil, 2), ("variant", "TEXT", true, nil, 3),
                ("currency", "TEXT", true, nil, 0), ("trendMinor", "INTEGER", false, nil, 0), ("lowMinor", "INTEGER", false, nil, 0),
                ("avgMinor", "INTEGER", false, nil, 0), ("priceDate", "INTEGER", false, nil, 0), ("fetchedAt", "INTEGER", true, nil, 0),
                ("productId", "INTEGER", false, nil, 0), ("weekAgoMinor", "INTEGER", false, nil, 0), ("weekAgoDate", "TEXT", false, nil, 0),
            ],
            "review_items": [
                ("id", "INTEGER", true, nil, 1), ("uuid", "TEXT", true, nil, 0), ("cropPath", "TEXT", true, nil, 0),
                ("numberRead", "TEXT", false, nil, 0), ("reason", "TEXT", true, nil, 0), ("checkVariant", "INTEGER", true, nil, 0),
                ("createdAt", "INTEGER", true, nil, 0), ("queuedAt", "INTEGER", true, nil, 0), ("draftRank", "INTEGER", false, nil, 0),
                ("draftFinish", "TEXT", false, nil, 0), ("draftEdition", "TEXT", false, nil, 0), ("draftCondition", "TEXT", false, nil, 0),
                ("draftQuantity", "INTEGER", false, nil, 0),
            ],
            "review_candidates": [
                ("itemId", "INTEGER", true, nil, 1), ("rank", "INTEGER", true, nil, 2), ("cardId", "TEXT", true, nil, 0),
                ("cardLanguage", "TEXT", true, nil, 0), ("similarity", "REAL", true, nil, 0),
            ],
            "contributions": [
                ("id", "INTEGER", true, nil, 1), ("cardId", "TEXT", true, nil, 0), ("language", "TEXT", true, nil, 0),
                ("cropPath", "TEXT", false, nil, 0), ("consentVersion", "TEXT", true, nil, 0), ("createdAt", "INTEGER", true, nil, 0),
                ("remoteId", "TEXT", false, nil, 0), ("withdrawToken", "TEXT", false, nil, 0), ("uploadedAt", "INTEGER", false, nil, 0),
                ("withdrawRequested", "INTEGER", true, nil, 0), ("kind", "TEXT", true, "'card'", 0),
                ("predictedCardId", "TEXT", false, nil, 0), ("predictedLanguage", "TEXT", false, nil, 0),
            ],
            "price_history": [
                ("cardId", "TEXT", true, nil, 1), ("source", "TEXT", true, nil, 2), ("variant", "TEXT", true, nil, 3),
                ("month", "TEXT", true, nil, 4), ("days", "TEXT", true, nil, 0), ("amounts", "TEXT", true, nil, 0),
            ],
            "price_history_fetches": [
                ("cardId", "TEXT", true, nil, 1), ("month", "TEXT", true, nil, 2), ("fetchedAt", "INTEGER", true, nil, 0),
            ],
            "price_alerts": [
                ("uuid", "TEXT", true, nil, 1), ("cardId", "TEXT", true, nil, 0), ("cardLanguage", "TEXT", true, nil, 0),
                ("source", "TEXT", true, nil, 0), ("variant", "TEXT", true, nil, 0), ("direction", "TEXT", true, nil, 0),
                ("thresholdMinor", "INTEGER", true, nil, 0), ("currency", "TEXT", true, nil, 0), ("createdAt", "INTEGER", true, nil, 0),
                ("triggeredAt", "INTEGER", false, nil, 0), ("armed", "INTEGER", true, nil, 0),
            ],
            "wanted_cards": [
                ("id", "INTEGER", true, nil, 1), ("uuid", "TEXT", true, nil, 0), ("cardId", "TEXT", true, nil, 0),
                ("cardLanguage", "TEXT", true, nil, 0), ("createdAt", "INTEGER", true, nil, 0), ("updatedAt", "INTEGER", true, nil, 0),
            ],
            "scan_session_copies": [
                ("copyId", "INTEGER", true, nil, 1), ("sessionId", "TEXT", true, nil, 0), ("addedAt", "INTEGER", true, nil, 0),
            ],
        ]
        XCTAssertEqual(Set(expected.keys), Set(Schema.tables))
        for (table, columns) in expected {
            let live = try await db.columns(table)
            XCTAssertEqual(live.map(\.name), columns.map { $0.0 }, table)
            for (column, want) in zip(live, columns) {
                XCTAssertEqual(column.type, want.1, "\(table).\(column.name) type")
                XCTAssertEqual(column.notNull, want.2, "\(table).\(column.name) NOT NULL")
                XCTAssertEqual(column.defaultValue, want.3, "\(table).\(column.name) default")
                XCTAssertEqual(column.primaryKeyIndex, want.4, "\(table).\(column.name) primary key")
            }
        }
    }

    func testIndexesHaveRoomsColumnsAndUniqueness() async throws {
        let expected: [String: ([String], Bool)] = [
            "index_cards_setId": (["setId"], false),
            "index_cards_setId_language_localId": (["setId", "language", "localId"], false),
            "index_cards_numberKey": (["numberKey"], false),
            "index_owned_copies_cardId_cardLanguage": (["cardId", "cardLanguage"], false),
            "index_owned_copies_uuid": (["uuid"], true),
            "index_collections_setId": (["setId"], false),
            "index_collections_uuid": (["uuid"], true),
            "index_collection_copies_copyId": (["copyId"], false),
            "index_review_items_uuid": (["uuid"], true),
            "index_review_items_queuedAt": (["queuedAt"], false),
            "index_review_candidates_cardId_cardLanguage": (["cardId", "cardLanguage"], false),
            "index_contributions_remoteId": (["remoteId"], true),
            "index_price_alerts_cardId": (["cardId"], false),
            "index_wanted_cards_uuid": (["uuid"], true),
            "index_wanted_cards_cardId_cardLanguage": (["cardId", "cardLanguage"], true),
            "index_scan_session_copies_sessionId": (["sessionId"], false),
        ]
        XCTAssertEqual(Set(expected.keys), Set(Schema.indexes))
        for (index, want) in expected {
            let info = try await db.indexInfo(index)
            XCTAssertEqual(info.columns, want.0, index)
            XCTAssertEqual(info.unique, want.1, index)
        }
    }

    func testForeignKeysMatchRoom() async throws {
        func keys(_ table: String) async throws -> Set<String> {
            Set(try await db.foreignKeys(table).map { "\($0.from)->\($0.table).\($0.to) \($0.onDelete)" })
        }
        let cards = try await keys("cards")
        XCTAssertEqual(cards, ["setId->card_sets.id NO ACTION"])
        let copies = try await keys("owned_copies")
        XCTAssertEqual(copies, ["cardId->cards.id NO ACTION", "cardLanguage->cards.language NO ACTION"])
        let collections = try await keys("collections")
        XCTAssertEqual(collections, ["setId->card_sets.id NO ACTION"])
        let memberships = try await keys("collection_copies")
        XCTAssertEqual(memberships, ["collectionId->collections.id CASCADE", "copyId->owned_copies.id CASCADE"])
        let candidates = try await keys("review_candidates")
        XCTAssertEqual(candidates, [
            "itemId->review_items.id CASCADE", "cardId->cards.id NO ACTION", "cardLanguage->cards.language NO ACTION",
        ])
        let wanted = try await keys("wanted_cards")
        XCTAssertEqual(wanted, ["cardId->cards.id NO ACTION", "cardLanguage->cards.language NO ACTION"])
        let ledger = try await keys("scan_session_copies")
        XCTAssertEqual(ledger, ["copyId->owned_copies.id CASCADE"])
        for table in ["card_sets", "cached_prices", "review_items", "contributions", "price_history", "price_history_fetches", "price_alerts"] {
            let none = try await keys(table)
            XCTAssertEqual(none, [], table)
        }
    }

    /// A database file reopened later is migrated once, not again.
    func testReopeningAFileKeepsItsData() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("foilark-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = try AppDatabase.open(directory: dir)
        try await first.seedCatalog()
        let reopened = try AppDatabase.open(directory: dir)
        let sets = try await reopened.read { try CatalogDao($0).setsByIds(["sv03.5", "SV2a"]) }
        XCTAssertEqual(Set(sets.map(\.id)), ["sv03.5", "SV2a"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("cardindex.db").path))
    }
}
