// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

/*
 * The tables FoilarkCore has no model for: the review queue (android `data/db/ReviewQueue.kt`), the scan session ledger
 * (`ScanSession.kt`), contributions (`Contributions.kt`) and the price history fetch log (`PriceHistory.kt`). Same
 * names and fields as the Kotlin entities; the features that use them (review, scan, contributions, price history)
 * build on these.
 */

// MARK: review_items

/// A scan the app was unsure about, waiting for the user (#9). It lives here until it is confirmed (it becomes an owned
/// copy) or discarded; skipping only moves it to the back of the queue. Like copies, it carries a uuid.
struct ReviewItemEntity: Sendable, Hashable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "review_items"

    var id: Int64 = 0
    var uuid: String = newUUID()
    /// The rectified card crop as a JPEG, relative to the app's files directory, so a restored backup still finds it.
    var cropPath: String
    /// The collector number as read, e.g. `6/165`; nil when OCR found none.
    var numberRead: String?
    var reason: ReviewReason
    /// The variant can't be guessed: Confirm stays blocked until the user picks finish and edition.
    var checkVariant: Bool
    var createdAt: Instant
    /// Queue order, oldest first. Skip sets it to now, which moves the item to the back.
    var queuedAt: Instant
    /// The user's draft (#141); each one is nil until the user picks it.
    var draftRank: Int?
    var draftFinish: Finish?
    var draftEdition: Edition?
    var draftCondition: Condition?
    var draftQuantity: Int?

    init(
        id: Int64 = 0, uuid: String = newUUID(), cropPath: String, numberRead: String?, reason: ReviewReason,
        checkVariant: Bool, createdAt: Instant, queuedAt: Instant? = nil, draftRank: Int? = nil, draftFinish: Finish? = nil,
        draftEdition: Edition? = nil, draftCondition: Condition? = nil, draftQuantity: Int? = nil
    ) {
        self.id = id
        self.uuid = uuid
        self.cropPath = cropPath
        self.numberRead = numberRead
        self.reason = reason
        self.checkVariant = checkVariant
        self.createdAt = createdAt
        self.queuedAt = queuedAt ?? createdAt
        self.draftRank = draftRank
        self.draftFinish = draftFinish
        self.draftEdition = draftEdition
        self.draftCondition = draftCondition
        self.draftQuantity = draftQuantity
    }

    init(row: Row) throws {
        self.init(
            id: try row.value("id"),
            uuid: try row.value("uuid"),
            cropPath: try row.value("cropPath"),
            numberRead: try row.optional("numberRead"),
            reason: try row.enumValue("reason"),
            checkVariant: try row.value("checkVariant"),
            createdAt: try row.instant("createdAt"),
            queuedAt: try row.instant("queuedAt"),
            draftRank: try row.optional("draftRank"),
            draftFinish: try row.optionalEnum("draftFinish"),
            draftEdition: try row.optionalEnum("draftEdition"),
            draftCondition: try row.optionalEnum("draftCondition"),
            draftQuantity: try row.optional("draftQuantity")
        )
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["id"] = id == 0 ? nil : id
        container["uuid"] = uuid
        container["cropPath"] = cropPath
        container["numberRead"] = numberRead
        container["reason"] = reason.rawValue
        container["checkVariant"] = checkVariant
        container["createdAt"] = Stored.millis(createdAt)
        container["queuedAt"] = Stored.millis(queuedAt)
        container["draftRank"] = draftRank
        container["draftFinish"] = draftFinish?.rawValue
        container["draftEdition"] = draftEdition?.rawValue
        container["draftCondition"] = draftCondition?.rawValue
        container["draftQuantity"] = draftQuantity
    }

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

// MARK: review_candidates

/// One of the (up to three) cards the user picks from, best first.
struct ReviewCandidateEntity: Sendable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "review_candidates"

    /// No similarity: the user found this card in search because none of the matches was right (#129).
    static let pickedByHand: Float = -1

    var itemId: Int64
    /// 0 = the pipeline's best match after the number rerank.
    var rank: Int
    var cardId: String
    var cardLanguage: String
    /// Cosine similarity of the crop to this card's reference image; `pickedByHand` for a card found in search.
    var similarity: Float

    init(itemId: Int64, rank: Int, cardId: String, cardLanguage: String, similarity: Float) {
        self.itemId = itemId
        self.rank = rank
        self.cardId = cardId
        self.cardLanguage = cardLanguage
        self.similarity = similarity
    }

    init(row: Row) throws {
        self.init(
            itemId: try row.value("itemId"),
            rank: try row.value("rank"),
            cardId: try row.value("cardId"),
            cardLanguage: try row.value("cardLanguage"),
            similarity: try row.value("similarity")
        )
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["itemId"] = itemId
        container["rank"] = rank
        container["cardId"] = cardId
        container["cardLanguage"] = cardLanguage
        container["similarity"] = similarity
    }
}

/// A candidate with its card and set, for the picker.
struct ReviewCandidateWithCard: Sendable, Hashable {
    var itemId: Int64
    var rank: Int
    var similarity: Float
    var card: CardEntity
    var set: CardSetEntity

    static func decode(_ row: Row) throws -> ReviewCandidateWithCard {
        ReviewCandidateWithCard(
            itemId: try row.value("itemId"),
            rank: try row.value("rank"),
            similarity: try row.value("similarity"),
            card: try CardEntity.decode(row, prefix: "card_"),
            set: try CardSetEntity.decode(row, prefix: "set_")
        )
    }
}

// MARK: scan_session_copies

/// The session ledger (#163): which copies a scanning session added. A row lives exactly as long as its copy (CASCADE).
struct ScanSessionCopyEntity: Sendable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "scan_session_copies"

    var copyId: Int64
    /// A random id per scanning session (one visit of the Scan screen).
    var sessionId: String
    var addedAt: Instant

    init(copyId: Int64, sessionId: String, addedAt: Instant) {
        self.copyId = copyId
        self.sessionId = sessionId
        self.addedAt = addedAt
    }

    init(row: Row) throws {
        self.init(copyId: try row.value("copyId"), sessionId: try row.value("sessionId"), addedAt: try row.instant("addedAt"))
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["copyId"] = copyId
        container["sessionId"] = sessionId
        container["addedAt"] = Stored.millis(addedAt)
    }
}

// MARK: contributions

/// A scan the user contributed to the open dataset (#14). Queued with `cropPath` until it is uploaded (`uploadedAt`
/// set). `remoteId` (a UUID v4) and `withdrawToken` are chosen when the scan is queued, so a retried upload is
/// recognised by the server, and kept so the user can withdraw it. Not a foreign key to `cards`.
struct ContributionEntity: Sendable, Hashable, FetchableRecord, MutablePersistableRecord, CustomStringConvertible {
    static let databaseTableName = "contributions"

    var id: Int64 = 0
    /// The TCGdex id the user confirmed; '' for a not-a-card scan.
    var cardId: String
    /// The language of the scanned print; '' for a not-a-card scan.
    var language: String
    /// The metadata-free crop while it waits for upload; nil once uploaded.
    var cropPath: String?
    /// The consent text version the user accepted when the scan was queued.
    var consentVersion: String
    var createdAt: Instant
    var remoteId: String?
    var withdrawToken: String?
    var uploadedAt: Instant?
    /// The user withdrew it; the DELETE is still to be sent.
    var withdrawRequested: Bool
    /// `ContributionKind` raw value (#244).
    var kind: String
    /// The scanner's top match when it was wrong (#244).
    var predictedCardId: String?
    var predictedLanguage: String?

    init(
        id: Int64 = 0, cardId: String, language: String, cropPath: String?, consentVersion: String, createdAt: Instant,
        remoteId: String? = nil, withdrawToken: String? = nil, uploadedAt: Instant? = nil, withdrawRequested: Bool = false,
        kind: String = ContributionKind.card.rawValue, predictedCardId: String? = nil, predictedLanguage: String? = nil
    ) {
        self.id = id
        self.cardId = cardId
        self.language = language
        self.cropPath = cropPath
        self.consentVersion = consentVersion
        self.createdAt = createdAt
        self.remoteId = remoteId
        self.withdrawToken = withdrawToken
        self.uploadedAt = uploadedAt
        self.withdrawRequested = withdrawRequested
        self.kind = kind
        self.predictedCardId = predictedCardId
        self.predictedLanguage = predictedLanguage
    }

    init(row: Row) throws {
        self.init(
            id: try row.value("id"),
            cardId: try row.value("cardId"),
            language: try row.value("language"),
            cropPath: try row.optional("cropPath"),
            consentVersion: try row.value("consentVersion"),
            createdAt: try row.instant("createdAt"),
            remoteId: try row.optional("remoteId"),
            withdrawToken: try row.optional("withdrawToken"),
            uploadedAt: try row.optionalInstant("uploadedAt"),
            withdrawRequested: try row.value("withdrawRequested"),
            kind: try row.value("kind"),
            predictedCardId: try row.optional("predictedCardId"),
            predictedLanguage: try row.optional("predictedLanguage")
        )
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["id"] = id == 0 ? nil : id
        container["cardId"] = cardId
        container["language"] = language
        container["cropPath"] = cropPath
        container["consentVersion"] = consentVersion
        container["createdAt"] = Stored.millis(createdAt)
        container["remoteId"] = remoteId
        container["withdrawToken"] = withdrawToken
        container["uploadedAt"] = Stored.millis(uploadedAt)
        container["withdrawRequested"] = withdrawRequested
        container["kind"] = kind
        container["predictedCardId"] = predictedCardId
        container["predictedLanguage"] = predictedLanguage
    }

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }

    /// The token is a credential: keep it out of logs and crash reports (Kotlin `toString`).
    var description: String {
        "ContributionEntity(id=\(id), kind=\(kind), cardId=\(cardId), language=\(language), remoteId=\(remoteId ?? "null"), "
            + "uploadedAt=\(uploadedAt.map(String.init(describing:)) ?? "null"), withdrawRequested=\(withdrawRequested))"
    }
}

/// A contribution with its card's name and number, when the catalog has the card.
struct ContributionItem: Sendable, Hashable {
    var contribution: ContributionEntity
    var cardName: String?
    var localId: String?

    static func decode(_ row: Row) throws -> ContributionItem {
        ContributionItem(
            contribution: try ContributionEntity(row: row),
            cardName: try row.optional("cardName"),
            localId: try row.optional("localId")
        )
    }
}

// MARK: price_history_fetches

/// When a card's month was last fetched, also when the backend had no prices for it, so a past month is asked for
/// once and the current one at most every few hours.
struct PriceHistoryFetchEntity: Sendable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "price_history_fetches"

    var cardId: String
    var month: String
    var fetchedAt: Instant

    init(cardId: String, month: String, fetchedAt: Instant) {
        self.cardId = cardId
        self.month = month
        self.fetchedAt = fetchedAt
    }

    init(row: Row) throws {
        self.init(cardId: try row.value("cardId"), month: try row.value("month"), fetchedAt: try row.instant("fetchedAt"))
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["cardId"] = cardId
        container["month"] = month
        container["fetchedAt"] = Stored.millis(fetchedAt)
    }
}
