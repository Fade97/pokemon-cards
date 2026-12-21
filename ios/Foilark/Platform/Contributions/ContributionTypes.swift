// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The consent text the user accepted; the backend accepts only versions it knows (`CONSENT_VERSIONS`). Android
/// `ContributionConsent` (ADR 0016: training and testing only, never published).
enum ContributionConsent {
    static let version = "train-1"

    /// Sent with not-a-card scans (#244), which only debug builds collect: such a crop may show anything in a home,
    /// which `version` doesn't cover. A release needs its own consent text first.
    static let notCardVersion = "debug-1"
}

/// How a run of the upload queue ended, for the scheduler.
enum QueueOutcome: Equatable, Sendable {
    case done
    /// Offline, a server error or still rate limited: run again later. Nothing was lost.
    case retry
}

/// Refusals that are not part of the FoilarkCore `ContributionError` (HTTP 429 and the permanent codes).
enum ContributionClientError: Error, Equatable {
    /// An upload without a consent version is never sent: contributing is off.
    case consentMissing
    /// Any other answer the backend gives: 5xx (the daily quota's 503 included), 3xx, unexpected 4xx. Kotlin: a plain
    /// `IOException("Contribution service: HTTP …")`.
    case http(Int)
    /// A 2xx whose body is not `{ id, withdrawToken }`.
    case badResponse
}

/// A scan the user contributed (Android `ContributionEntity`, table `contributions`): queued with `cropPath` until it
/// is uploaded (`uploadedAt` set). `remoteId` (a lower-case UUID v4) and `withdrawToken` are chosen by the app when
/// the scan is queued, so a retried upload is recognised by the server, and kept so the user can withdraw it. Not a
/// foreign key to `cards`: the contribution outlives whatever happens to the catalog row.
struct ContributionRecord: Sendable, Equatable, CustomStringConvertible {
    var id: Int64
    /// The TCGdex id the user confirmed; "" for a not-a-card scan.
    var cardId: String
    /// The language of the scanned print; "" for a not-a-card scan.
    var language: String
    /// The metadata-free crop below the contributions directory while it waits for upload, relative to it; nil once
    /// uploaded. Relative, because the app's container path changes between installs and updates.
    var cropPath: String?
    var consentVersion: String
    var createdAt: Instant
    var remoteId: String?
    var withdrawToken: String?
    var uploadedAt: Instant?
    /// The user withdrew it; the DELETE is still to be sent.
    var withdrawRequested: Bool
    /// `ContributionKind` raw value (#244).
    var kind: String
    /// The scanner's top match when it was wrong (#244): the card a not-a-card scan was taken for, or the top match the
    /// user corrected.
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

    /// The token is a credential: keep it out of logs and crash reports.
    var description: String {
        "ContributionRecord(id=\(id), kind=\(kind), cardId=\(cardId), language=\(language), remoteId=\(remoteId ?? "nil"), "
            + "uploadedAt=\(uploadedAt.map(\.description) ?? "nil"), withdrawRequested=\(withdrawRequested))"
    }
}

/// A contribution with its card's name and number, when the catalog has the card (Android `ContributionItem`; named
/// `ContributionQueueItem` here because the persistence layer's `ContributionItem` holds the GRDB entity).
struct ContributionQueueItem: Sendable, Equatable {
    var contribution: ContributionRecord
    var cardName: String?
    var localId: String?
}

/// Where the queue keeps its records. Android: Room's `ContributionDao` (`data/db/Contributions.kt`); the GRDB layer
/// implements this with the same table, and `observeAll` joins `cards` on `(cardId, language)` for the name and number.
/// The queue never needs more than these calls, so the persistence agent does not have to know the queue's rules.
protocol ContributionStore: Sendable {
    /// Inserts the record (its `id` is ignored) and returns the new row id.
    func insert(_ record: ContributionRecord) async throws -> Int64
    func byId(_ id: Int64) async throws -> ContributionRecord?
    /// Newest first: `ORDER BY createdAt DESC, id DESC`. Emits again after every change.
    func observeAll() -> AsyncStream<[ContributionQueueItem]>
    /// Not uploaded, not withdrawn, oldest first (`ORDER BY id`).
    func pendingUploads() async throws -> [ContributionRecord]
    /// Withdrawal requested and a server id known (`remoteId IS NOT NULL AND withdrawRequested = 1`), oldest first.
    func pendingWithdrawals() async throws -> [ContributionRecord]
    /// `remoteId`, `withdrawToken` and `uploadedAt` set, `cropPath` cleared.
    func markUploaded(id: Int64, remoteId: String, withdrawToken: String, at: Instant) async throws
    /// `withdrawRequested = 1`, `cropPath` cleared.
    func requestWithdrawal(id: Int64) async throws
    /// The same for every record with a server id, queued ones included; returns how many.
    func requestWithdrawalOfAll() async throws -> Int
    func delete(id: Int64) async throws
}
