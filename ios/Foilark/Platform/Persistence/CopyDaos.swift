// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

/// android `CopyDao`: the user's copies.
struct CopyDao {
    let db: Database

    init(_ db: Database) { self.db = db }

    /// Inserts a copy (id 0 gets the next row id); returns the row id. A uuid that exists already throws.
    @discardableResult
    func insert(_ copy: OwnedCopyEntity) throws -> Int64 {
        var row = copy
        try row.insert(db)
        return row.id
    }

    func upsert(_ copy: OwnedCopyEntity) throws {
        var row = copy
        try row.upsert(db)
    }

    /// Room `@Update`: a copy that no longer exists is skipped.
    func update(_ copy: OwnedCopyEntity) throws {
        try copy.roomUpdate(db)
    }

    func delete(_ copy: OwnedCopyEntity) throws {
        try copy.delete(db)
    }

    /// Undo of a scan that was just added; returns the rows deleted.
    @discardableResult
    func deleteById(_ id: Int64) throws -> Int {
        try db.execute(sql: "DELETE FROM owned_copies WHERE id = ?", arguments: [id])
        return db.changesCount
    }

    func byId(_ id: Int64) throws -> OwnedCopyEntity? {
        try OwnedCopyEntity.fetchOne(db, sql: "SELECT * FROM owned_copies WHERE id = ?", arguments: [id])
    }

    /// Every copy, oldest first, for the backup export.
    func all() throws -> [OwnedCopyEntity] {
        try OwnedCopyEntity.fetchAll(db, sql: "SELECT * FROM owned_copies ORDER BY createdAt, id")
    }

    /// Export/import and sync address copies by uuid, not by the device-local row id.
    func byUuid(_ uuid: String) throws -> OwnedCopyEntity? {
        try OwnedCopyEntity.fetchOne(db, sql: "SELECT * FROM owned_copies WHERE uuid = ?", arguments: [uuid])
    }

    /// Kotlin `observeCardCount`: cards owned, quantities included (the first-run goal, #174).
    func cardCount() throws -> Int {
        try Int.fetchOne(db, sql: "SELECT COALESCE(SUM(quantity), 0) FROM owned_copies") ?? 0
    }

    /// Kotlin `observeAllCopies`: the All Cards collection, newest first.
    func allCopies() throws -> [CopyWithCard] {
        try copies("SELECT \(copyWithCardColumns) \(copyWithCardJoin) ORDER BY o.createdAt DESC, o.id DESC")
    }

    /// Kotlin `observeSetCompletion`: every set with an owned copy in `languages`, with the distinct collector numbers
    /// owned (EN/DE/FR prints of one number count once). International sets come before JP sets.
    func setCompletion(_ languages: [String]) throws -> [SetCompletion] {
        var args = SQLArguments()
        let sql = """
            SELECT s.id AS setId, s.name AS name, s.region AS region, s.printedTotal AS printedTotal,
                COUNT(DISTINCT c.localId) AS ownedNumbers, SUM(o.quantity) AS copies
            FROM card_sets s
            JOIN cards c ON c.setId = s.id
            JOIN owned_copies o ON o.cardId = c.id AND o.cardLanguage = c.language
            WHERE c.language IN \(args.list("languages", languages))
            GROUP BY s.id
            ORDER BY s.region, s.name
            """
        return try Row.fetchAll(db, sql: sql, arguments: args.statementArguments).map { row in
            SetCompletion(
                setId: try row.value("setId"),
                name: try row.value("name"),
                region: try row.enumValue("region"),
                printedTotal: try row.value("printedTotal"),
                ownedNumbers: try row.value("ownedNumbers"),
                copies: try row.value("copies")
            )
        }
    }

    /// Kotlin `observeOwnedLanguages`.
    func ownedLanguages() throws -> [String] {
        try String.fetchAll(db, sql: "SELECT DISTINCT cardLanguage FROM owned_copies ORDER BY cardLanguage")
    }

    /// Kotlin `observeCopiesOfCard`: copies of one card in every language, newest first.
    func copiesOfCard(_ cardId: String) throws -> [CopyWithCard] {
        try copies(
            "SELECT \(copyWithCardColumns) \(copyWithCardJoin) WHERE o.cardId = ? ORDER BY o.createdAt DESC, o.id DESC",
            [cardId])
    }

    /// Kotlin `observeCopiesInSet`.
    func copiesInSet(_ setId: String) throws -> [CopyWithCard] {
        try copies(
            "SELECT \(copyWithCardColumns) \(copyWithCardJoin) WHERE c.setId = ? ORDER BY o.createdAt DESC, o.id DESC",
            [setId])
    }

    private func copies(_ sql: String, _ arguments: StatementArguments = StatementArguments()) throws -> [CopyWithCard] {
        try Row.fetchAll(db, sql: sql, arguments: arguments).map(CopyWithCard.decode)
    }
}

/// android `CollectionDao`: custom (and automatic) collections and memberships.
struct CollectionDao {
    let db: Database

    init(_ db: Database) { self.db = db }

    @discardableResult
    func insert(_ collection: CollectionEntity) throws -> Int64 {
        var row = collection
        try row.insert(db)
        return row.id
    }

    /// IGNORE: a copy is in a collection at most once.
    func addCopy(_ ref: CollectionCopyCrossRef) throws {
        try ref.insert(db, onConflict: .ignore)
    }

    func update(_ collection: CollectionEntity) throws {
        try collection.roomUpdate(db)
    }

    func delete(_ collection: CollectionEntity) throws {
        try collection.delete(db)
    }

    func removeCopy(_ ref: CollectionCopyCrossRef) throws {
        try ref.delete(db)
    }

    func byId(_ id: Int64) throws -> CollectionEntity? {
        try CollectionEntity.fetchOne(db, sql: "SELECT * FROM collections WHERE id = ?", arguments: [id])
    }

    func byUuid(_ uuid: String) throws -> CollectionEntity? {
        try CollectionEntity.fetchOne(db, sql: "SELECT * FROM collections WHERE uuid = ?", arguments: [uuid])
    }

    func allCustom() throws -> [CollectionEntity] {
        try CollectionEntity.fetchAll(db, sql: "SELECT * FROM collections WHERE kind = 'CUSTOM' ORDER BY name")
    }

    /// Custom-collection memberships by uuid, as the backup stores them.
    func membershipUuids() throws -> [MembershipUuids] {
        try Row.fetchAll(db, sql: """
            SELECT col.uuid AS collectionUuid, o.uuid AS copyUuid
            FROM collection_copies cc
            JOIN collections col ON col.id = cc.collectionId
            JOIN owned_copies o ON o.id = cc.copyId
            WHERE col.kind = 'CUSTOM'
            ORDER BY col.uuid, o.uuid
            """).map { MembershipUuids(collectionUuid: try $0.value("collectionUuid"), copyUuid: try $0.value("copyUuid")) }
    }

    /// Kotlin `observe(id)`; same query as `byId`.
    func collection(_ id: Int64) throws -> CollectionEntity? { try byId(id) }

    /// Kotlin `observeByUuid`; same query as `byUuid`.
    func collection(uuid: String) throws -> CollectionEntity? { try byUuid(uuid) }

    /// Kotlin `observeCollectionIdsOf`: the custom collections a copy is in, for the copy sheet's chips.
    func collectionIdsOf(_ copyId: Int64) throws -> [Int64] {
        try Int64.fetchAll(db, sql: "SELECT collectionId FROM collection_copies WHERE copyId = ?", arguments: [copyId])
    }

    func removeCopyFromAll(_ copyId: Int64) throws {
        try db.execute(sql: "DELETE FROM collection_copies WHERE copyId = ?", arguments: [copyId])
    }

    /// Kotlin `observeMemberships`: names of the custom collections each copy is in ("Trade binder, bought …").
    func memberships() throws -> [CopyMembership] {
        try Row.fetchAll(db, sql: """
            SELECT cc.copyId AS copyId, col.name AS name
            FROM collection_copies cc JOIN collections col ON col.id = cc.collectionId
            ORDER BY col.name
            """).map { CopyMembership(copyId: try $0.value("copyId"), name: try $0.value("name")) }
    }

    /// Kotlin `observeCustomCollections`: custom collections with the number of cards in each.
    func customCollections() throws -> [CollectionSummary] {
        try Row.fetchAll(db, sql: """
            SELECT col.id, col.name, col.description, col.kind, COALESCE(SUM(o.quantity), 0) AS cards, col.coverCopyUuid
            FROM collections col
            LEFT JOIN collection_copies cc ON cc.collectionId = col.id
            LEFT JOIN owned_copies o ON o.id = cc.copyId
            WHERE col.kind = 'CUSTOM'
            GROUP BY col.id
            ORDER BY col.name
            """).map { row in
            CollectionSummary(
                id: try row.value("id"),
                name: try row.value("name"),
                description: try row.optional("description"),
                kind: try row.enumValue("kind"),
                cards: try row.value("cards"),
                coverCopyUuid: try row.optional("coverCopyUuid")
            )
        }
    }

    /// Kotlin `observeAllMemberships`: every membership, for the binder covers (#172).
    func allMemberships() throws -> [CollectionCopyCrossRef] {
        try CollectionCopyCrossRef.fetchAll(db, sql: "SELECT * FROM collection_copies")
    }

    /// Kotlin `observeCopiesInCollection`: copies in one custom collection, newest first.
    func copiesInCollection(_ collectionId: Int64) throws -> [CopyWithCard] {
        try Row.fetchAll(db, sql: """
            SELECT \(copyWithCardColumns) \(copyWithCardJoin)
            JOIN collection_copies cc ON cc.copyId = o.id
            WHERE cc.collectionId = ?
            ORDER BY o.createdAt DESC, o.id DESC
            """, arguments: [collectionId]).map(CopyWithCard.decode)
    }
}

/// android `ScanSessionDao`: the scan session ledger (#163), copies a session added, as they are now.
struct ScanSessionDao {
    let db: Database

    init(_ db: Database) { self.db = db }

    func insert(_ row: ScanSessionCopyEntity) throws {
        try row.insert(db)
    }

    /// Kotlin `observeSession`: the session's copies that still exist, newest first.
    func session(_ sessionId: String) throws -> [CopyWithCard] {
        try Row.fetchAll(db, sql: """
            SELECT \(copyWithCardColumns) \(copyWithCardJoin)
            JOIN scan_session_copies ss ON ss.copyId = o.id
            WHERE ss.sessionId = ?
            ORDER BY o.createdAt DESC, o.id DESC
            """, arguments: [sessionId]).map(CopyWithCard.decode)
    }

    /// Set numbers in `setIds` owned through copies this session did not add: the slots filled before (#163).
    func otherNumbersInSets(_ sessionId: String, setIds: [String]) throws -> [SetNumber] {
        var args = SQLArguments()
        args["sessionId"] = sessionId
        let sql = """
            SELECT DISTINCT c.setId AS setId, c.localId AS localId \(copyWithCardJoin)
            WHERE c.setId IN \(args.list("setIds", setIds))
                AND o.id NOT IN (SELECT copyId FROM scan_session_copies WHERE sessionId = :sessionId)
            """
        return try Row.fetchAll(db, sql: sql, arguments: args.statementArguments).map {
            SetNumber(setId: try $0.value("setId"), localId: try $0.value("localId"))
        }
    }
}
