// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

/// android `ReviewDao` (`ReviewQueue.kt`): the review queue (#9).
struct ReviewDao {
    let db: Database

    init(_ db: Database) { self.db = db }

    @discardableResult
    func insertItem(_ item: ReviewItemEntity) throws -> Int64 {
        var row = item
        try row.insert(db)
        return row.id
    }

    func insertCandidates(_ candidates: [ReviewCandidateEntity]) throws {
        for candidate in candidates { try candidate.insert(db) }
    }

    func item(_ id: Int64) throws -> ReviewItemEntity? {
        try ReviewItemEntity.fetchOne(db, sql: "SELECT * FROM review_items WHERE id = ?", arguments: [id])
    }

    func candidate(itemId: Int64, rank: Int) throws -> ReviewCandidateEntity? {
        try ReviewCandidateEntity.fetchOne(
            db, sql: "SELECT * FROM review_candidates WHERE itemId = ? AND rank = ?", arguments: [itemId, rank])
    }

    func candidates(itemId: Int64) throws -> [ReviewCandidateEntity] {
        try ReviewCandidateEntity.fetchAll(
            db, sql: "SELECT * FROM review_candidates WHERE itemId = ? ORDER BY rank", arguments: [itemId])
    }

    @discardableResult
    func delete(_ id: Int64) throws -> Int {
        try db.execute(sql: "DELETE FROM review_items WHERE id = ?", arguments: [id])
        return db.changesCount
    }

    @discardableResult
    func deleteCandidate(itemId: Int64, rank: Int) throws -> Int {
        try db.execute(sql: "DELETE FROM review_candidates WHERE itemId = ? AND rank = ?", arguments: [itemId, rank])
        return db.changesCount
    }

    @discardableResult
    func requeue(_ id: Int64, queuedAt: Instant) throws -> Int {
        try db.execute(sql: "UPDATE review_items SET queuedAt = ? WHERE id = ?", arguments: [Stored.millis(queuedAt), id])
        return db.changesCount
    }

    /// Stores the user's draft on the item (#141); nil fields are not picked.
    @discardableResult
    func saveDraft(
        _ id: Int64, rank: Int?, finish: Finish?, edition: Edition?, condition: Condition?, quantity: Int?
    ) throws -> Int {
        try db.execute(
            sql: """
                UPDATE review_items SET draftRank = ?, draftFinish = ?, draftEdition = ?,
                    draftCondition = ?, draftQuantity = ? WHERE id = ?
                """,
            arguments: [rank, finish?.rawValue, edition?.rawValue, condition?.rawValue, quantity, id])
        return db.changesCount
    }

    @discardableResult
    func saveDraftRank(_ id: Int64, rank: Int) throws -> Int {
        try db.execute(sql: "UPDATE review_items SET draftRank = ? WHERE id = ?", arguments: [rank, id])
        return db.changesCount
    }

    /// Kotlin `observeItems`: the queue, front first; the id breaks ties of items queued in the same millisecond.
    func items() throws -> [ReviewItemEntity] {
        try ReviewItemEntity.fetchAll(db, sql: "SELECT * FROM review_items ORDER BY queuedAt, id")
    }

    /// Kotlin `observeCount`.
    func count() throws -> Int {
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM review_items") ?? 0
    }

    /// Kotlin `observeCandidates`: every candidate with its card and set.
    func candidatesWithCards() throws -> [ReviewCandidateWithCard] {
        try Row.fetchAll(db, sql: """
            SELECT rc.itemId, rc.rank, rc.similarity,
                c.id AS card_id, c.setId AS card_setId, c.localId AS card_localId, c.name AS card_name,
                c.language AS card_language, c.rarity AS card_rarity, c.energyType AS card_energyType,
                c.imageUrl AS card_imageUrl, c.retired AS card_retired, c.numberKey AS card_numberKey,
                c.printings AS card_printings,
                s.id AS set_id, s.name AS set_name, s.series AS set_series, s.language AS set_language,
                s.printedTotal AS set_printedTotal, s.region AS set_region, s.retired AS set_retired, s.code AS set_code
            FROM review_candidates rc
            JOIN cards c ON c.id = rc.cardId AND c.language = rc.cardLanguage
            JOIN card_sets s ON s.id = c.setId
            ORDER BY rc.itemId, rc.rank
            """).map(ReviewCandidateWithCard.decode)
    }
}

/// android `WishlistDao` (`Wishlist.kt`): wanted prints (#134).
struct WishlistDao {
    let db: Database

    init(_ db: Database) { self.db = db }

    /// IGNORE: a print is on the wishlist at most once (unique index). Returns the row id, or -1 when ignored (Room).
    @discardableResult
    func insert(_ wanted: WantedCardEntity) throws -> Int64 {
        var row = wanted
        try row.insert(db, onConflict: .ignore)
        return db.changesCount > 0 ? row.id : -1
    }

    @discardableResult
    func delete(cardId: String, language: String) throws -> Int {
        try db.execute(sql: "DELETE FROM wanted_cards WHERE cardId = ? AND cardLanguage = ?", arguments: [cardId, language])
        return db.changesCount
    }

    func byUuid(_ uuid: String) throws -> WantedCardEntity? {
        try WantedCardEntity.fetchOne(db, sql: "SELECT * FROM wanted_cards WHERE uuid = ?", arguments: [uuid])
    }

    /// Kotlin `isWanted` and `observeIsWanted`.
    func isWanted(cardId: String, language: String) throws -> Bool {
        try Bool.fetchOne(
            db, sql: "SELECT EXISTS(SELECT 1 FROM wanted_cards WHERE cardId = ? AND cardLanguage = ?)",
            arguments: [cardId, language]) ?? false
    }

    /// On the wishlist and not owned yet: a copy of this print now would be "found" (#162).
    func isOpenWish(cardId: String, language: String) throws -> Bool {
        try Bool.fetchOne(db, sql: """
            SELECT EXISTS(SELECT 1 FROM wanted_cards w WHERE w.cardId = ? AND w.cardLanguage = ?
                AND NOT EXISTS (SELECT 1 FROM owned_copies o WHERE o.cardId = w.cardId AND o.cardLanguage = w.cardLanguage))
            """, arguments: [cardId, language]) ?? false
    }

    /// Every entry, oldest first, for the backup export.
    func all() throws -> [WantedCardEntity] {
        try WantedCardEntity.fetchAll(db, sql: "SELECT * FROM wanted_cards ORDER BY createdAt, id")
    }

    /// Kotlin `observeWishlist`: still wanted entries first, then found ones; newest first within each.
    func wishlist() throws -> [WantedWithCard] {
        try Row.fetchAll(db, sql: """
            SELECT w.*,
                c.id AS card_id, c.setId AS card_setId, c.localId AS card_localId, c.name AS card_name,
                c.language AS card_language, c.rarity AS card_rarity, c.energyType AS card_energyType,
                c.imageUrl AS card_imageUrl, c.retired AS card_retired, c.numberKey AS card_numberKey,
                c.printings AS card_printings,
                s.id AS set_id, s.name AS set_name, s.series AS set_series, s.language AS set_language,
                s.printedTotal AS set_printedTotal, s.region AS set_region, s.retired AS set_retired, s.code AS set_code,
                (SELECT COALESCE(SUM(o.quantity), 0) FROM owned_copies o
                    WHERE o.cardId = w.cardId AND o.cardLanguage = w.cardLanguage) AS owned
            FROM wanted_cards w
            JOIN cards c ON c.id = w.cardId AND c.language = w.cardLanguage
            JOIN card_sets s ON s.id = c.setId
            ORDER BY owned > 0, w.createdAt DESC, w.id DESC
            """).map(WantedWithCard.decode)
    }

    /// Kotlin `observeOpenCount`: entries the user owns no copy of yet.
    func openCount() throws -> Int {
        try Int.fetchOne(db, sql: """
            SELECT COUNT(*) FROM wanted_cards w
            WHERE NOT EXISTS (SELECT 1 FROM owned_copies o WHERE o.cardId = w.cardId AND o.cardLanguage = w.cardLanguage)
            """) ?? 0
    }
}

/// android `PriceAlertDao` (`PriceAlerts.kt`): Pro price alerts (#76).
struct PriceAlertDao {
    let db: Database

    init(_ db: Database) { self.db = db }

    /// Kotlin `observeAll` and `all`.
    func all() throws -> [PriceAlertEntity] {
        try PriceAlertEntity.fetchAll(db, sql: "SELECT * FROM price_alerts ORDER BY createdAt")
    }

    func byUuid(_ uuid: String) throws -> PriceAlertEntity? {
        try PriceAlertEntity.fetchOne(db, sql: "SELECT * FROM price_alerts WHERE uuid = ?", arguments: [uuid])
    }

    func count() throws -> Int {
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM price_alerts") ?? 0
    }

    func upsert(_ alert: PriceAlertEntity) throws {
        try alert.upsert(db)
    }

    /// Room `@Update` of a list: rows that no longer exist are skipped, not an error.
    func update(_ alerts: [PriceAlertEntity]) throws {
        for alert in alerts { try alert.roomUpdate(db) }
    }

    func delete(_ uuid: String) throws {
        try db.execute(sql: "DELETE FROM price_alerts WHERE uuid = ?", arguments: [uuid])
    }
}

/// android `PriceHistoryDao` (`PriceHistory.kt`): the Pro price history cache (#17). Months are `YYYY-MM` text.
struct PriceHistoryDao {
    let db: Database

    init(_ db: Database) { self.db = db }

    /// Kotlin `observe(cardId, fromMonth)`.
    func history(cardId: String, fromMonth: String) throws -> [PriceHistoryEntity] {
        try PriceHistoryEntity.fetchAll(
            db, sql: "SELECT * FROM price_history WHERE cardId = ? AND month >= ?", arguments: [cardId, fromMonth])
    }

    /// Kotlin `observeAll`: every cached card (the table only holds cards the user owns or opened).
    func allHistory(fromMonth: String) throws -> [PriceHistoryEntity] {
        try PriceHistoryEntity.fetchAll(db, sql: "SELECT * FROM price_history WHERE month >= ?", arguments: [fromMonth])
    }

    func fetchesSince(_ fromMonth: String) throws -> [PriceHistoryFetchEntity] {
        try PriceHistoryFetchEntity.fetchAll(db, sql: "SELECT * FROM price_history_fetches WHERE month >= ?", arguments: [fromMonth])
    }

    func insertHistory(_ rows: [PriceHistoryEntity]) throws {
        for row in rows { try row.insert(db, onConflict: .replace) }
    }

    func insertFetches(_ rows: [PriceHistoryFetchEntity]) throws {
        for row in rows { try row.insert(db, onConflict: .replace) }
    }

    func deleteMonth(_ month: String, cardIds: [String]) throws {
        var args = SQLArguments()
        args["month"] = month
        let sql = "DELETE FROM price_history WHERE month = :month AND cardId IN \(args.list("ids", cardIds))"
        try db.execute(sql: sql, arguments: args.statementArguments)
    }

    /// Replaces the cards' rows of `month`: a printing the market stopped pricing must not keep its old series. Run
    /// inside one `write` (Room `@Transaction`).
    func replaceMonth(_ month: String, cardIds: [String], rows: [PriceHistoryEntity], fetchedAt: Instant) throws {
        for chunk in cardIds.chunked(500) { try deleteMonth(month, cardIds: chunk) }
        try insertHistory(rows)
        try insertFetches(cardIds.map { PriceHistoryFetchEntity(cardId: $0, month: month, fetchedAt: fetchedAt) })
    }

    func deleteHistoryBefore(_ month: String) throws {
        try db.execute(sql: "DELETE FROM price_history WHERE month < ?", arguments: [month])
    }

    func deleteFetchesBefore(_ month: String) throws {
        try db.execute(sql: "DELETE FROM price_history_fetches WHERE month < ?", arguments: [month])
    }

    /// Drops months no chart range reaches any more.
    func pruneBefore(_ month: String) throws {
        try deleteHistoryBefore(month)
        try deleteFetchesBefore(month)
    }
}

/// android `ContributionDao` (`Contributions.kt`): scans queued for and sent to the open dataset (#14).
struct ContributionDao {
    let db: Database

    init(_ db: Database) { self.db = db }

    @discardableResult
    func insert(_ contribution: ContributionEntity) throws -> Int64 {
        var row = contribution
        try row.insert(db)
        return row.id
    }

    func byId(_ id: Int64) throws -> ContributionEntity? {
        try ContributionEntity.fetchOne(db, sql: "SELECT * FROM contributions WHERE id = ?", arguments: [id])
    }

    /// Kotlin `observeAll`: every contribution with its card's name and number, newest first.
    func all() throws -> [ContributionItem] {
        try Row.fetchAll(db, sql: """
            SELECT co.*, c.name AS cardName, c.localId AS localId FROM contributions co
               LEFT JOIN cards c ON c.id = co.cardId AND c.language = co.language
               ORDER BY co.createdAt DESC, co.id DESC
            """).map(ContributionItem.decode)
    }

    func pendingUploads() throws -> [ContributionEntity] {
        try ContributionEntity.fetchAll(
            db, sql: "SELECT * FROM contributions WHERE uploadedAt IS NULL AND withdrawRequested = 0 ORDER BY id")
    }

    /// Uploaded ones, and queued ones that may have reached the server with the answer lost.
    func pendingWithdrawals() throws -> [ContributionEntity] {
        try ContributionEntity.fetchAll(
            db, sql: "SELECT * FROM contributions WHERE remoteId IS NOT NULL AND withdrawRequested = 1 ORDER BY id")
    }

    func markUploaded(_ id: Int64, remoteId: String, token: String, at: Instant) throws {
        try db.execute(sql: """
            UPDATE contributions SET remoteId = ?, withdrawToken = ?, uploadedAt = ?, cropPath = NULL
               WHERE id = ?
            """, arguments: [remoteId, token, Stored.millis(at), id])
    }

    func requestWithdrawal(_ id: Int64) throws {
        try db.execute(sql: "UPDATE contributions SET withdrawRequested = 1, cropPath = NULL WHERE id = ?", arguments: [id])
    }

    /// Marks every contribution with a server id for withdrawal, queued ones included; returns how many.
    @discardableResult
    func requestWithdrawalOfAll() throws -> Int {
        try db.execute(sql: "UPDATE contributions SET withdrawRequested = 1, cropPath = NULL WHERE remoteId IS NOT NULL")
        return db.changesCount
    }

    @discardableResult
    func delete(_ id: Int64) throws -> Int {
        try db.execute(sql: "DELETE FROM contributions WHERE id = ?", arguments: [id])
        return db.changesCount
    }
}
