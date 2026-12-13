// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

/*
 * GRDB record conformances of the FoilarkCore entities (android `data/db/Entities.kt`, `Wishlist.kt`, `PriceAlerts.kt`,
 * `PriceHistory.kt`). Rows are read and written column by column (StoredValues.swift) so the stored form is Room's,
 * not GRDB's Codable default (which would store `Instant` as ISO text).
 *
 * `decode(_:prefix:)` reads a row whose columns carry a prefix, as Room's `@Embedded(prefix = "card_")` does for
 * `CopyWithCard`, `WantedWithCard` and the review candidates.
 *
 * User rows with an autoincrement id (`owned_copies`, `collections`, `wanted_cards`) are `MutablePersistableRecord`s:
 * id 0 is stored as NULL so SQLite assigns the next id (Room's `autoGenerate`), and `didInsert` takes it.
 */

// MARK: card_sets

extension CardSetEntity: @retroactive FetchableRecord, @retroactive PersistableRecord {
    public static let databaseTableName = "card_sets"

    public init(row: Row) throws { self = try Self.decode(row) }

    static func decode(_ row: Row, prefix p: String = "") throws -> CardSetEntity {
        CardSetEntity(
            id: try row.value("id", p),
            name: try row.value("name", p),
            series: try row.value("series", p),
            language: try row.value("language", p),
            printedTotal: try row.value("printedTotal", p),
            region: try row.enumValue("region", p),
            retired: try row.value("retired", p),
            // Room's CopyWithCard / WantedWithCard projections leave the set code out; it reads as null there.
            code: row.hasColumn(p + "code") ? try row.optional("code", p) : nil
        )
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["id"] = id
        container["name"] = name
        container["series"] = series
        container["language"] = language
        container["printedTotal"] = printedTotal
        container["region"] = region.rawValue
        container["retired"] = retired
        container["code"] = code
    }
}

// MARK: cards

extension CardEntity: @retroactive FetchableRecord, @retroactive PersistableRecord {
    public static let databaseTableName = "cards"

    public init(row: Row) throws { self = try Self.decode(row) }

    static func decode(_ row: Row, prefix p: String = "") throws -> CardEntity {
        CardEntity(
            id: try row.value("id", p),
            setId: try row.value("setId", p),
            localId: try row.value("localId", p),
            name: try row.value("name", p),
            language: try row.value("language", p),
            rarity: try row.optional("rarity", p),
            energyType: try row.optionalEnum("energyType", p),
            imageUrl: try row.optional("imageUrl", p),
            retired: try row.value("retired", p),
            numberKey: try row.value("numberKey", p) as String,
            printings: try row.printings("printings", p)
        )
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["id"] = id
        container["setId"] = setId
        container["localId"] = localId
        container["name"] = name
        container["language"] = language
        container["rarity"] = rarity
        container["energyType"] = energyType?.rawValue
        container["imageUrl"] = imageUrl
        container["retired"] = retired
        container["numberKey"] = numberKey
        container["printings"] = Stored.printings(printings)
    }
}

// MARK: owned_copies

extension OwnedCopyEntity: @retroactive FetchableRecord, @retroactive MutablePersistableRecord {
    public static let databaseTableName = "owned_copies"

    public init(row: Row) throws { self = try Self.decode(row) }

    static func decode(_ row: Row, prefix p: String = "") throws -> OwnedCopyEntity {
        OwnedCopyEntity(
            id: try row.value("id", p),
            uuid: try row.value("uuid", p),
            cardId: try row.value("cardId", p),
            cardLanguage: try row.value("cardLanguage", p),
            quantity: try row.value("quantity", p),
            finish: try row.enumValue("finish", p),
            edition: try row.enumValue("edition", p),
            condition: try row.optionalEnum("condition", p),
            grader: try row.optionalEnum("grader", p),
            grade: try row.optional("grade", p),
            purchasePriceCents: try row.optional("purchasePriceCents", p),
            purchaseCurrency: try row.optional("purchaseCurrency", p),
            purchaseDate: try row.optionalDate("purchaseDate", p),
            createdAt: try row.instant("createdAt", p),
            updatedAt: try row.instant("updatedAt", p)
        )
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["id"] = id == 0 ? nil : id
        container["uuid"] = uuid
        container["cardId"] = cardId
        container["cardLanguage"] = cardLanguage
        container["quantity"] = quantity
        container["finish"] = finish.rawValue
        container["edition"] = edition.rawValue
        container["condition"] = condition?.rawValue
        container["grader"] = grader?.rawValue
        container["grade"] = grade
        container["purchasePriceCents"] = purchasePriceCents
        container["purchaseCurrency"] = purchaseCurrency
        container["purchaseDate"] = Stored.date(purchaseDate)
        container["createdAt"] = Stored.millis(createdAt)
        container["updatedAt"] = Stored.millis(updatedAt)
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

// MARK: collections

extension CollectionEntity: @retroactive FetchableRecord, @retroactive MutablePersistableRecord {
    public static let databaseTableName = "collections"

    public init(row: Row) throws {
        self.init(
            id: try row.value("id"),
            uuid: try row.value("uuid"),
            name: try row.value("name"),
            description: try row.optional("description"),
            kind: try row.enumValue("kind"),
            setId: try row.optional("setId"),
            updatedAt: try row.instant("updatedAt"),
            coverCopyUuid: try row.optional("coverCopyUuid")
        )
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["id"] = id == 0 ? nil : id
        container["uuid"] = uuid
        container["name"] = name
        container["description"] = description
        container["kind"] = kind.rawValue
        container["setId"] = setId
        container["updatedAt"] = Stored.millis(updatedAt)
        container["coverCopyUuid"] = coverCopyUuid
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

// MARK: collection_copies

extension CollectionCopyCrossRef: @retroactive FetchableRecord, @retroactive PersistableRecord {
    public static let databaseTableName = "collection_copies"

    public init(row: Row) throws {
        self.init(collectionId: try row.value("collectionId"), copyId: try row.value("copyId"))
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["collectionId"] = collectionId
        container["copyId"] = copyId
    }
}

// MARK: cached_prices

extension CachedPriceEntity: @retroactive FetchableRecord, @retroactive PersistableRecord {
    public static let databaseTableName = "cached_prices"

    public init(row: Row) throws {
        self.init(
            cardId: try row.value("cardId"),
            source: try row.enumValue("source"),
            variant: try row.enumValue("variant"),
            currency: try row.value("currency"),
            trend: try row.optional("trendMinor"),
            low: try row.optional("lowMinor"),
            avg: try row.optional("avgMinor"),
            priceDate: try row.optionalInstant("priceDate"),
            fetchedAt: try row.instant("fetchedAt"),
            productId: try row.optional("productId"),
            weekAgoMinor: try row.optional("weekAgoMinor"),
            weekAgoDate: try row.optionalDate("weekAgoDate")
        )
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["cardId"] = cardId
        container["source"] = source.rawValue
        container["variant"] = variant.rawValue
        container["currency"] = currency
        container["trendMinor"] = trend
        container["lowMinor"] = low
        container["avgMinor"] = avg
        container["priceDate"] = Stored.millis(priceDate)
        container["fetchedAt"] = Stored.millis(fetchedAt)
        container["productId"] = productId
        container["weekAgoMinor"] = weekAgoMinor
        container["weekAgoDate"] = Stored.date(weekAgoDate)
    }
}

// MARK: wanted_cards

extension WantedCardEntity: @retroactive FetchableRecord, @retroactive MutablePersistableRecord {
    public static let databaseTableName = "wanted_cards"

    public init(row: Row) throws {
        self.init(
            id: try row.value("id"),
            uuid: try row.value("uuid"),
            cardId: try row.value("cardId"),
            cardLanguage: try row.value("cardLanguage"),
            createdAt: try row.instant("createdAt"),
            updatedAt: try row.instant("updatedAt")
        )
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["id"] = id == 0 ? nil : id
        container["uuid"] = uuid
        container["cardId"] = cardId
        container["cardLanguage"] = cardLanguage
        container["createdAt"] = Stored.millis(createdAt)
        container["updatedAt"] = Stored.millis(updatedAt)
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

// MARK: price_history

extension PriceHistoryEntity: @retroactive FetchableRecord, @retroactive PersistableRecord {
    public static let databaseTableName = "price_history"

    public init(row: Row) throws {
        self.init(
            cardId: try row.value("cardId"),
            source: try row.enumValue("source"),
            variant: try row.enumValue("variant"),
            month: try row.value("month"),
            days: try row.value("days"),
            amounts: try row.value("amounts")
        )
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["cardId"] = cardId
        container["source"] = source.rawValue
        container["variant"] = variant.rawValue
        container["month"] = month
        container["days"] = days
        container["amounts"] = amounts
    }
}

// MARK: price_alerts

extension PriceAlertEntity: @retroactive FetchableRecord, @retroactive PersistableRecord {
    public static let databaseTableName = "price_alerts"

    public init(row: Row) throws {
        self.init(
            uuid: try row.value("uuid"),
            cardId: try row.value("cardId"),
            cardLanguage: try row.value("cardLanguage"),
            source: try row.enumValue("source"),
            variant: try row.enumValue("variant"),
            direction: try row.enumValue("direction"),
            thresholdMinor: try row.value("thresholdMinor"),
            currency: try row.value("currency"),
            createdAt: try row.instant("createdAt"),
            triggeredAt: try row.optionalInstant("triggeredAt"),
            armed: try row.value("armed")
        )
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["uuid"] = uuid
        container["cardId"] = cardId
        container["cardLanguage"] = cardLanguage
        container["source"] = source.rawValue
        container["variant"] = variant.rawValue
        container["direction"] = direction.rawValue
        container["thresholdMinor"] = thresholdMinor
        container["currency"] = currency
        container["createdAt"] = Stored.millis(createdAt)
        container["triggeredAt"] = Stored.millis(triggeredAt)
        container["armed"] = armed
    }
}

// MARK: Joined read models (android `QueryResults.kt`)

extension CopyWithCard {
    /// `o.*` plus `card_…` and `set_…` columns (Daos.kt `COPY_WITH_CARD_COLUMNS`).
    static func decode(_ row: Row) throws -> CopyWithCard {
        CopyWithCard(
            copy: try OwnedCopyEntity.decode(row),
            card: try CardEntity.decode(row, prefix: "card_"),
            set: try CardSetEntity.decode(row, prefix: "set_")
        )
    }
}

extension CardSearchHit {
    /// `c.*` plus `setName`, `printedTotal`, `owned` (Daos.kt `SEARCH_HEAD`).
    static func decode(_ row: Row) throws -> CardSearchHit {
        CardSearchHit(
            card: try CardEntity.decode(row),
            setName: try row.optional("setName"),
            printedTotal: try row.optional("printedTotal"),
            owned: try row.value("owned")
        )
    }
}

extension WantedWithCard {
    static func decode(_ row: Row) throws -> WantedWithCard {
        WantedWithCard(
            wanted: try WantedCardEntity(row: row),
            card: try CardEntity.decode(row, prefix: "card_"),
            set: try CardSetEntity.decode(row, prefix: "set_"),
            owned: try row.value("owned")
        )
    }
}
