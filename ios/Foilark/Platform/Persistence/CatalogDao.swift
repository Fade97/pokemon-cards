// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

/*
 * DAOs: android `data/db/Daos.kt` and the DAOs next to their entities, one Swift struct per Room `@Dao`, one method per
 * DAO method with the same SQL. A DAO wraps the `Database` of one transaction (`AppDatabase.read/write`); Room's
 * `Flow` queries are plain fetches here and become streams with `AppDatabase.observe` (see the `observe…` extensions).
 *
 * Room annotations map to GRDB as:
 * - `@Upsert` → `upsert` (INSERT … ON CONFLICT DO UPDATE: never deletes the old row, so foreign keys hold),
 * - `@Insert(onConflict = IGNORE)` → `insert(onConflict: .ignore)`, `REPLACE` → `.replace`, plain `@Insert` → `insert`,
 * - `@Update` / `@Delete` → `update` / `delete` by primary key.
 */

/// Copy columns plus the card and set columns with the prefixes `CopyWithCard` expects (Daos.kt). Room leaves
/// `s.code` out; it is selected here too so a copy's set carries its code (Room reads it as null).
let copyWithCardColumns = """
    o.*,
    c.id AS card_id, c.setId AS card_setId, c.localId AS card_localId, c.name AS card_name,
    c.language AS card_language, c.rarity AS card_rarity, c.energyType AS card_energyType,
    c.imageUrl AS card_imageUrl, c.retired AS card_retired, c.numberKey AS card_numberKey,
    c.printings AS card_printings,
    s.id AS set_id, s.name AS set_name, s.series AS set_series, s.language AS set_language,
    s.printedTotal AS set_printedTotal, s.region AS set_region, s.retired AS set_retired, s.code AS set_code
    """

let copyWithCardJoin = """
    FROM owned_copies o
    JOIN cards c ON c.id = o.cardId AND c.language = o.cardLanguage
    JOIN card_sets s ON s.id = c.setId
    """

/*
 * Card search (#99, #124), Daos.kt SEARCH_* verbatim. The inner query filters and sorts only row ids and sort keys,
 * and the outer one joins the page back to its card, set and owned count. The SQL runs here, not FoilarkCore's
 * `CardSearch.ranked` over all rows: same filter and order (`CatalogSearchTests` checks both agree), but the indexes
 * do the work and only one page leaves SQLite.
 */
private let searchHead = """
    SELECT c.*, s.name AS setName, s.printedTotal AS printedTotal,
        (SELECT COALESCE(SUM(o.quantity), 0) FROM owned_copies o
            WHERE o.cardId = c.id AND o.cardLanguage = c.language) AS owned
    FROM (
        SELECT c.rowid AS rid,
    """

private let searchKeys = #"""
            (c.name LIKE :prefix ESCAPE '\') AS byPrefix,
            EXISTS (SELECT 1 FROM owned_copies o WHERE o.cardId = c.id AND o.cardLanguage = c.language) AS byOwned,
            c.name IN (SELECT oc.name FROM owned_copies o JOIN cards oc ON oc.id = o.cardId AND oc.language = o.cardLanguage)
                AS byOwnedName,
            c.name AS sortName, s.name AS sortSet,
            c.language AS sortLanguage, LENGTH(c.localId) AS sortLength, c.localId AS sortNumber
    """#

private func searchFrom(_ languages: String) -> String {
    """
            FROM cards c LEFT JOIN card_sets s ON s.id = c.setId
            WHERE c.retired = 0 AND c.language IN \(languages)
                AND (:total IS NULL OR c.setId IN (SELECT id FROM card_sets WHERE printedTotal = :total))
    """
}

private let searchName = #"""
    (c.name LIKE :text ESCAPE '\' OR c.setId IN
        (SELECT id FROM card_sets WHERE name LIKE :text ESCAPE '\' OR code = :code COLLATE NOCASE))
    """#

private let searchOrder =
    "byNumber DESC, byPrefix DESC, byOwnedName DESC, sortName, byOwned DESC, sortSet, sortLanguage, sortLength, sortNumber"

private let searchTail = """
            ORDER BY \(searchOrder)
            LIMIT :limit
        ) p
        JOIN cards c ON c.rowid = p.rid
        LEFT JOIN card_sets s ON s.id = c.setId
        ORDER BY p.byNumber DESC, p.byPrefix DESC, p.byOwnedName DESC, p.sortName, p.byOwned DESC, p.sortSet, p.sortLanguage,
            p.sortLength, p.sortNumber
    """

/// The cards backup rows must carry: every card the user owns, has a price alert on or wants (#134).
private let backupCardCondition = """
    EXISTS (SELECT 1 FROM owned_copies o WHERE o.cardId = c.id AND o.cardLanguage = c.language)
       OR EXISTS (SELECT 1 FROM price_alerts a WHERE a.cardId = c.id AND a.cardLanguage = c.language)
       OR EXISTS (SELECT 1 FROM wanted_cards w WHERE w.cardId = c.id AND w.cardLanguage = c.language)
    """

/// Catalog data from language packs and the price API. Upserts only (Entities.kt): catalog rows are never deleted.
struct CatalogDao {
    let db: Database

    init(_ db: Database) { self.db = db }

    /// SQLite's bound-parameter limit on old Android versions; the same chunking keeps both platforms' SQL alike.
    static let maxParams = 900

    func upsertSets(_ sets: [CardSetEntity]) throws {
        for set in sets { try set.upsert(db) }
    }

    func upsertCards(_ cards: [CardEntity]) throws {
        for card in cards { try card.upsert(db) }
    }

    func upsertPrices(_ prices: [CachedPriceEntity]) throws {
        for price in prices { try price.upsert(db) }
    }

    /// Catalog rows that only fill gaps (recognition index before a pack, backup import); IGNORE keeps pack data.
    func insertSetsIfMissing(_ sets: [CardSetEntity]) throws {
        for set in sets { try set.insert(db, onConflict: .ignore) }
    }

    func insertCardsIfMissing(_ cards: [CardEntity]) throws {
        for card in cards { try card.insert(db, onConflict: .ignore) }
    }

    func setsByIds(_ ids: [String]) throws -> [CardSetEntity] {
        var args = SQLArguments()
        let sql = "SELECT * FROM card_sets WHERE id IN \(args.list("ids", ids))"
        return try CardSetEntity.fetchAll(db, sql: sql, arguments: args.statementArguments)
    }

    /// Every print (one row per language) of these cards.
    func cardsByIds(_ ids: [String]) throws -> [CardEntity] {
        var args = SQLArguments()
        let sql = "SELECT * FROM cards WHERE id IN \(args.list("ids", ids))"
        return try CardEntity.fetchAll(db, sql: sql, arguments: args.statementArguments)
    }

    func cardsInLanguage(_ language: String) throws -> [CardEntity] {
        try CardEntity.fetchAll(db, sql: "SELECT * FROM cards WHERE language = ?", arguments: [language])
    }

    /// Before a language pack is written: whatever it doesn't list anymore stays retired.
    func retireCardsInLanguage(_ language: String) throws {
        try db.execute(sql: "UPDATE cards SET retired = 1 WHERE language = ?", arguments: [language])
    }

    /// A set is retired when none of its cards is current, in any language.
    func refreshSetRetirement() throws {
        try db.execute(sql: """
            UPDATE card_sets SET retired =
               NOT EXISTS (SELECT 1 FROM cards c WHERE c.setId = card_sets.id AND c.retired = 0)
            """)
    }

    /// Kotlin `observePrices` / `prices`.
    func prices(_ cardId: String) throws -> [CachedPriceEntity] {
        try CachedPriceEntity.fetchAll(db, sql: "SELECT * FROM cached_prices WHERE cardId = ?", arguments: [cardId])
    }

    /// Kotlin `observeAllPrices`: every cached price, needed whole to value the collection.
    func allPrices() throws -> [CachedPriceEntity] {
        try CachedPriceEntity.fetchAll(db, sql: "SELECT * FROM cached_prices")
    }

    /// When each card's prices were fetched (its oldest row), to refresh only stale cards.
    func priceAges(_ cardIds: [String]) throws -> [PriceAge] {
        var args = SQLArguments()
        let sql = "SELECT cardId, MIN(fetchedAt) AS fetchedAt FROM cached_prices WHERE cardId IN \(args.list("ids", cardIds)) GROUP BY cardId"
        return try Row.fetchAll(db, sql: sql, arguments: args.statementArguments).map {
            PriceAge(cardId: try $0.value("cardId"), fetchedAt: try $0.instant("fetchedAt"))
        }
    }

    func deletePrices(_ cardIds: [String]) throws {
        var args = SQLArguments()
        let sql = "DELETE FROM cached_prices WHERE cardId IN \(args.list("ids", cardIds))"
        try db.execute(sql: sql, arguments: args.statementArguments)
    }

    func hasCard(_ cardId: String, language: String) throws -> Bool {
        try Bool.fetchOne(
            db, sql: "SELECT EXISTS(SELECT 1 FROM cards WHERE id = ? AND language = ?)", arguments: [cardId, language]
        ) ?? false
    }

    /// The catalog rows a backup must carry.
    func backupCards() throws -> [CardEntity] {
        try CardEntity.fetchAll(db, sql: """
            SELECT c.* FROM cards c
            WHERE \(backupCardCondition)
            ORDER BY c.setId, c.localId, c.language
            """)
    }

    /// The sets of `backupCards`.
    func backupSets() throws -> [CardSetEntity] {
        try CardSetEntity.fetchAll(db, sql: """
            SELECT s.* FROM card_sets s
            WHERE s.id IN (
                SELECT c.setId FROM cards c
                WHERE \(backupCardCondition)
            )
            ORDER BY s.id
            """)
    }

    /// Replaces all cached prices of `cardIds` with `prices`, so printings a market dropped don't linger. Run inside
    /// one `write` (Room `@Transaction`).
    func replacePrices(_ cardIds: [String], _ prices: [CachedPriceEntity]) throws {
        for chunk in cardIds.chunked(500) { try deletePrices(chunk) }
        try upsertPrices(prices)
    }

    /// Kotlin `observeSet`.
    func set(_ setId: String) throws -> CardSetEntity? {
        try CardSetEntity.fetchOne(db, sql: "SELECT * FROM card_sets WHERE id = ?", arguments: [setId])
    }

    /// Kotlin `observeCardsInSet`: every print of every card in a set, all languages.
    func cardsInSet(_ setId: String) throws -> [CardEntity] {
        try CardEntity.fetchAll(db, sql: "SELECT * FROM cards WHERE setId = ?", arguments: [setId])
    }

    /// Kotlin `observeCardPrints`: the prints of one card, one row per language.
    func cardPrints(_ cardId: String) throws -> [CardEntity] {
        try CardEntity.fetchAll(db, sql: "SELECT * FROM cards WHERE id = ? ORDER BY language", arguments: [cardId])
    }

    /// A set in `languages` named exactly `name`, ignoring case: "POP Series 5" is a set, not card 5 (#220).
    func hasSetNamed(_ name: String, languages: [String]) throws -> Bool {
        var args = SQLArguments()
        args["name"] = name
        let sql = "SELECT EXISTS(SELECT 1 FROM card_sets WHERE name = :name COLLATE NOCASE AND language IN \(args.list("languages", languages)))"
        return try Bool.fetchOne(db, sql: sql, arguments: args.statementArguments) ?? false
    }

    /// Kotlin `searchByName`: cards whose name or set name matches `text` (a LIKE pattern) or whose set code is `code`.
    func searchByName(
        text: String?, prefix: String?, code: String?, total: Int?, languages: [String], limit: Int
    ) throws -> [CardSearchHit] {
        var args = searchArguments(text: text, prefix: prefix, code: code, total: total, limit: limit)
        let langs = args.list("languages", languages)
        let sql = "\(searchHead) 0 AS byNumber, \(searchKeys) \(searchFrom(langs)) AND \(searchName) \(searchTail)"
        return try search(sql, args)
    }

    /// Kotlin `searchByNameOrNumber`: `searchByName` or collector number `number`; number matches first.
    func searchByNameOrNumber(
        text: String?, prefix: String?, code: String?, number: String, total: Int?, languages: [String], limit: Int
    ) throws -> [CardSearchHit] {
        var args = searchArguments(text: text, prefix: prefix, code: code, total: total, limit: limit)
        args["number"] = number
        let langs = args.list("languages", languages)
        let sql = "\(searchHead) c.numberKey = :number AS byNumber, \(searchKeys) \(searchFrom(langs)) "
            + "AND (c.numberKey = :number OR \(searchName)) \(searchTail)"
        return try search(sql, args)
    }

    /// Kotlin `searchByNameAndNumber`: name and number together ("pikachu 25"); the number index finds the cards.
    func searchByNameAndNumber(
        text: String?, prefix: String?, code: String?, number: String, total: Int?, languages: [String], limit: Int
    ) throws -> [CardSearchHit] {
        var args = searchArguments(text: text, prefix: prefix, code: code, total: total, limit: limit)
        args["number"] = number
        let langs = args.list("languages", languages)
        let sql = "\(searchHead) 1 AS byNumber, \(searchKeys) \(searchFrom(langs)) "
            + "AND c.numberKey = :number AND \(searchName) \(searchTail)"
        return try search(sql, args)
    }

    private func searchArguments(text: String?, prefix: String?, code: String?, total: Int?, limit: Int) -> SQLArguments {
        var args = SQLArguments()
        args["text"] = text
        args["prefix"] = prefix
        args["code"] = code
        args["total"] = total
        args["limit"] = limit
        return args
    }

    private func search(_ sql: String, _ args: SQLArguments) throws -> [CardSearchHit] {
        try Row.fetchAll(db, sql: sql, arguments: args.statementArguments).map(CardSearchHit.decode)
    }
}

/// Android `CardSearch.observe`: one query per shape of `terms` (#124), `limit + 1` rows to know whether there are
/// more. A `query` that is exactly a set's name searches that set instead of splitting off the number (#220).
enum CatalogSearch {
    static let pageSize = CardSearch.page

    /// The terms to run: `terms`, or the whole query as a set name.
    static func resolve(_ terms: SearchTerms, languages: [String], query: String?, in db: Database) throws -> SearchTerms {
        guard terms.both, let query else { return terms }
        let whole = query.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return try CatalogDao(db).hasSetNamed(whole, languages: languages) ? SearchTerms(text: whole, number: nil, both: false) : terms
    }

    static func page(_ terms: SearchTerms, languages: [String], limit: Int, in db: Database) throws -> SearchPage {
        let dao = CatalogDao(db)
        let escaped = terms.text.map(escapeLike)
        let text = escaped.map { "%\($0)%" }
        let prefix = escaped.map { "\($0)%" }
        // The whole name part as a set code: `30C`, `30C 25`, `MEW 6/165` (#241).
        let code = terms.text.map { t -> String in
            let noHash = t.hasPrefix("#") ? String(t.dropFirst()) : t
            return noHash.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        }
        let rows: [CardSearchHit]
        if let number = terms.number, terms.both {
            rows = try dao.searchByNameAndNumber(
                text: text, prefix: prefix, code: code, number: number, total: terms.total, languages: languages, limit: limit + 1)
        } else if let number = terms.number {
            rows = try dao.searchByNameOrNumber(
                text: text, prefix: prefix, code: code, number: number, total: terms.total, languages: languages, limit: limit + 1)
        } else {
            rows = try dao.searchByName(text: text, prefix: prefix, code: code, total: terms.total, languages: languages, limit: limit + 1)
        }
        return SearchPage(hits: Array(rows.prefix(limit)), more: rows.count > limit)
    }

    /// Kotlin `SearchTerms.escapeLike`: `%`, `_` and `\` literal for a LIKE pattern with `ESCAPE '\'`.
    static func escapeLike(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}
