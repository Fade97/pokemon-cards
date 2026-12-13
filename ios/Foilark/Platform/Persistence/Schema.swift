// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The collection database schema: Room's final schema, android `app/schemas/…CardIndexDatabase/11.json`, statement for
/// statement (the `createSql` of every entity and index with `${TABLE_NAME}` filled in). Same table, column and index
/// names, types, defaults, primary and foreign keys, so a database file, a backup tool or a later sync reads both
/// platforms alike. `SchemaTests` compares the live schema with these lists.
///
/// Table → Swift record (Records.swift for FoilarkCore types, PersistenceEntities.swift for the rest):
///
/// | Table | Record | Room entity |
/// |---|---|---|
/// | `card_sets` | `CardSetEntity` (core) | `CardSetEntity` |
/// | `cards` | `CardEntity` (core) | `CardEntity` |
/// | `owned_copies` | `OwnedCopyEntity` (core) | `OwnedCopyEntity` |
/// | `collections` | `CollectionEntity` (core) | `CollectionEntity` |
/// | `collection_copies` | `CollectionCopyCrossRef` (core) | `CollectionCopyCrossRef` |
/// | `cached_prices` | `CachedPriceEntity` (core) | `CachedPriceEntity` |
/// | `review_items` | `ReviewItemEntity` | `ReviewItemEntity` |
/// | `review_candidates` | `ReviewCandidateEntity` | `ReviewCandidateEntity` |
/// | `contributions` | `ContributionEntity` | `ContributionEntity` |
/// | `price_history` | `PriceHistoryEntity` (core) | `PriceHistoryEntity` |
/// | `price_history_fetches` | `PriceHistoryFetchEntity` | `PriceHistoryFetchEntity` |
/// | `price_alerts` | `PriceAlertEntity` (core) | `PriceAlertEntity` |
/// | `wanted_cards` | `WantedCardEntity` (core) | `WantedCardEntity` |
/// | `scan_session_copies` | `ScanSessionCopyEntity` | `ScanSessionCopyEntity` |
enum Schema {
    /// Room's `CardIndexDatabase.VERSION` this schema equals. Stored as `PRAGMA user_version`, as Room does.
    static let roomVersion = 11

    /// Every table in Room's entity order.
    static let tables: [String] = [
        "card_sets", "cards", "owned_copies", "collections", "collection_copies", "cached_prices", "review_items",
        "review_candidates", "contributions", "price_history", "price_history_fetches", "price_alerts", "wanted_cards",
        "scan_session_copies",
    ]

    /// Room's index names, which follow `index_<table>_<columns>`.
    static let indexes: [String] = [
        "index_cards_setId", "index_cards_setId_language_localId", "index_cards_numberKey",
        "index_owned_copies_cardId_cardLanguage", "index_owned_copies_uuid",
        "index_collections_setId", "index_collections_uuid",
        "index_collection_copies_copyId",
        "index_review_items_uuid", "index_review_items_queuedAt",
        "index_review_candidates_cardId_cardLanguage",
        "index_contributions_remoteId",
        "index_price_alerts_cardId",
        "index_wanted_cards_uuid", "index_wanted_cards_cardId_cardLanguage",
        "index_scan_session_copies_sessionId",
    ]

    /// Room v11, verbatim.
    static let v1: [String] = [
        "CREATE TABLE IF NOT EXISTS `card_sets` (`id` TEXT NOT NULL, `name` TEXT NOT NULL, `series` TEXT NOT NULL, `language` TEXT NOT NULL, `printedTotal` INTEGER NOT NULL, `region` TEXT NOT NULL, `retired` INTEGER NOT NULL, `code` TEXT, PRIMARY KEY(`id`))",

        "CREATE TABLE IF NOT EXISTS `cards` (`id` TEXT NOT NULL, `setId` TEXT NOT NULL, `localId` TEXT NOT NULL, `name` TEXT NOT NULL, `language` TEXT NOT NULL, `rarity` TEXT, `energyType` TEXT, `imageUrl` TEXT, `retired` INTEGER NOT NULL, `numberKey` TEXT NOT NULL DEFAULT '', `printings` TEXT, PRIMARY KEY(`id`, `language`), FOREIGN KEY(`setId`) REFERENCES `card_sets`(`id`) ON UPDATE NO ACTION ON DELETE NO ACTION )",
        "CREATE INDEX IF NOT EXISTS `index_cards_setId` ON `cards` (`setId`)",
        "CREATE INDEX IF NOT EXISTS `index_cards_setId_language_localId` ON `cards` (`setId`, `language`, `localId`)",
        "CREATE INDEX IF NOT EXISTS `index_cards_numberKey` ON `cards` (`numberKey`)",

        "CREATE TABLE IF NOT EXISTS `owned_copies` (`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, `uuid` TEXT NOT NULL, `cardId` TEXT NOT NULL, `cardLanguage` TEXT NOT NULL, `quantity` INTEGER NOT NULL, `finish` TEXT NOT NULL, `edition` TEXT NOT NULL, `condition` TEXT, `grader` TEXT, `grade` TEXT, `purchasePriceCents` INTEGER, `purchaseCurrency` TEXT, `purchaseDate` TEXT, `createdAt` INTEGER NOT NULL, `updatedAt` INTEGER NOT NULL, FOREIGN KEY(`cardId`, `cardLanguage`) REFERENCES `cards`(`id`, `language`) ON UPDATE NO ACTION ON DELETE NO ACTION )",
        "CREATE INDEX IF NOT EXISTS `index_owned_copies_cardId_cardLanguage` ON `owned_copies` (`cardId`, `cardLanguage`)",
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_owned_copies_uuid` ON `owned_copies` (`uuid`)",

        "CREATE TABLE IF NOT EXISTS `collections` (`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, `uuid` TEXT NOT NULL, `name` TEXT NOT NULL, `description` TEXT, `kind` TEXT NOT NULL, `setId` TEXT, `updatedAt` INTEGER NOT NULL, `coverCopyUuid` TEXT, FOREIGN KEY(`setId`) REFERENCES `card_sets`(`id`) ON UPDATE NO ACTION ON DELETE NO ACTION )",
        "CREATE INDEX IF NOT EXISTS `index_collections_setId` ON `collections` (`setId`)",
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_collections_uuid` ON `collections` (`uuid`)",

        "CREATE TABLE IF NOT EXISTS `collection_copies` (`collectionId` INTEGER NOT NULL, `copyId` INTEGER NOT NULL, PRIMARY KEY(`collectionId`, `copyId`), FOREIGN KEY(`collectionId`) REFERENCES `collections`(`id`) ON UPDATE NO ACTION ON DELETE CASCADE , FOREIGN KEY(`copyId`) REFERENCES `owned_copies`(`id`) ON UPDATE NO ACTION ON DELETE CASCADE )",
        "CREATE INDEX IF NOT EXISTS `index_collection_copies_copyId` ON `collection_copies` (`copyId`)",

        "CREATE TABLE IF NOT EXISTS `cached_prices` (`cardId` TEXT NOT NULL, `source` TEXT NOT NULL, `variant` TEXT NOT NULL, `currency` TEXT NOT NULL, `trendMinor` INTEGER, `lowMinor` INTEGER, `avgMinor` INTEGER, `priceDate` INTEGER, `fetchedAt` INTEGER NOT NULL, `productId` INTEGER, `weekAgoMinor` INTEGER, `weekAgoDate` TEXT, PRIMARY KEY(`cardId`, `source`, `variant`))",

        "CREATE TABLE IF NOT EXISTS `review_items` (`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, `uuid` TEXT NOT NULL, `cropPath` TEXT NOT NULL, `numberRead` TEXT, `reason` TEXT NOT NULL, `checkVariant` INTEGER NOT NULL, `createdAt` INTEGER NOT NULL, `queuedAt` INTEGER NOT NULL, `draftRank` INTEGER, `draftFinish` TEXT, `draftEdition` TEXT, `draftCondition` TEXT, `draftQuantity` INTEGER)",
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_review_items_uuid` ON `review_items` (`uuid`)",
        "CREATE INDEX IF NOT EXISTS `index_review_items_queuedAt` ON `review_items` (`queuedAt`)",

        "CREATE TABLE IF NOT EXISTS `review_candidates` (`itemId` INTEGER NOT NULL, `rank` INTEGER NOT NULL, `cardId` TEXT NOT NULL, `cardLanguage` TEXT NOT NULL, `similarity` REAL NOT NULL, PRIMARY KEY(`itemId`, `rank`), FOREIGN KEY(`itemId`) REFERENCES `review_items`(`id`) ON UPDATE NO ACTION ON DELETE CASCADE , FOREIGN KEY(`cardId`, `cardLanguage`) REFERENCES `cards`(`id`, `language`) ON UPDATE NO ACTION ON DELETE NO ACTION )",
        "CREATE INDEX IF NOT EXISTS `index_review_candidates_cardId_cardLanguage` ON `review_candidates` (`cardId`, `cardLanguage`)",

        "CREATE TABLE IF NOT EXISTS `contributions` (`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, `cardId` TEXT NOT NULL, `language` TEXT NOT NULL, `cropPath` TEXT, `consentVersion` TEXT NOT NULL, `createdAt` INTEGER NOT NULL, `remoteId` TEXT, `withdrawToken` TEXT, `uploadedAt` INTEGER, `withdrawRequested` INTEGER NOT NULL, `kind` TEXT NOT NULL DEFAULT 'card', `predictedCardId` TEXT, `predictedLanguage` TEXT)",
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_contributions_remoteId` ON `contributions` (`remoteId`)",

        "CREATE TABLE IF NOT EXISTS `price_history` (`cardId` TEXT NOT NULL, `source` TEXT NOT NULL, `variant` TEXT NOT NULL, `month` TEXT NOT NULL, `days` TEXT NOT NULL, `amounts` TEXT NOT NULL, PRIMARY KEY(`cardId`, `source`, `variant`, `month`))",

        "CREATE TABLE IF NOT EXISTS `price_history_fetches` (`cardId` TEXT NOT NULL, `month` TEXT NOT NULL, `fetchedAt` INTEGER NOT NULL, PRIMARY KEY(`cardId`, `month`))",

        "CREATE TABLE IF NOT EXISTS `price_alerts` (`uuid` TEXT NOT NULL, `cardId` TEXT NOT NULL, `cardLanguage` TEXT NOT NULL, `source` TEXT NOT NULL, `variant` TEXT NOT NULL, `direction` TEXT NOT NULL, `thresholdMinor` INTEGER NOT NULL, `currency` TEXT NOT NULL, `createdAt` INTEGER NOT NULL, `triggeredAt` INTEGER, `armed` INTEGER NOT NULL, PRIMARY KEY(`uuid`))",
        "CREATE INDEX IF NOT EXISTS `index_price_alerts_cardId` ON `price_alerts` (`cardId`)",

        "CREATE TABLE IF NOT EXISTS `wanted_cards` (`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, `uuid` TEXT NOT NULL, `cardId` TEXT NOT NULL, `cardLanguage` TEXT NOT NULL, `createdAt` INTEGER NOT NULL, `updatedAt` INTEGER NOT NULL, FOREIGN KEY(`cardId`, `cardLanguage`) REFERENCES `cards`(`id`, `language`) ON UPDATE NO ACTION ON DELETE NO ACTION )",
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_wanted_cards_uuid` ON `wanted_cards` (`uuid`)",
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_wanted_cards_cardId_cardLanguage` ON `wanted_cards` (`cardId`, `cardLanguage`)",

        "CREATE TABLE IF NOT EXISTS `scan_session_copies` (`copyId` INTEGER NOT NULL, `sessionId` TEXT NOT NULL, `addedAt` INTEGER NOT NULL, PRIMARY KEY(`copyId`), FOREIGN KEY(`copyId`) REFERENCES `owned_copies`(`id`) ON UPDATE NO ACTION ON DELETE CASCADE )",
        "CREATE INDEX IF NOT EXISTS `index_scan_session_copies_sessionId` ON `scan_session_copies` (`sessionId`)",
    ]
}
