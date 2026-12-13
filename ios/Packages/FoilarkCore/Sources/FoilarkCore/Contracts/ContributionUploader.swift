// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// What the backend returns for an upload; `withdrawToken` is shown only this once (the server keeps its hash).
/// Its description never contains the token.
public struct UploadedContribution: Sendable, Hashable, CustomStringConvertible {
    public let id: String
    public let withdrawToken: String

    public init(id: String, withdrawToken: String) {
        self.id = id
        self.withdrawToken = withdrawToken
    }

    public var description: String { "UploadedContribution(id=\(id), withdrawToken=…)" }
}

/// What a contribution shows (#244); the backend's `kind`.
public enum ContributionKind: String, Sendable, Hashable, CaseIterable {
    /// A card, labeled with the card the user confirmed.
    case card
    /// A scan the user marked as not a card: a negative for training, without a label. Debug builds only.
    case notCard = "not_card"
}

/// Refusals of the contribution routes (Kotlin `ContributionRateLimitedException`, `ContributionRejectedException`).
public enum ContributionError: Error, Sendable, Hashable {
    /// HTTP 429: wait (the backend sends 60).
    case rateLimited(retryAfterSeconds: Int64)
    /// Refused for good (400, 401, 409, 413, 415, 422): sending it again won't help.
    case rejected(code: Int)
}

/// The backend's contribution routes (#14, backend/README.md "Scan contributions"), from android `ContributionApi`.
/// Sends only what the contract names: the confirmed card id, the print's language, the consent version and the image.
/// No device, account or location data; the token never goes into a log or an error message.
public protocol ContributionUploader: Sendable {
    /// Uploads under the client's own `id` (UUID v4) and `withdrawToken`, both stored before the first attempt. The
    /// same id and token again answer with the stored contribution instead of a second copy, so a retry after a lost
    /// answer is safe (`201` new, `200` known, `409` the id belongs to another token). `kind` `.notCard` sends no
    /// `cardId` and `lang`. `predicted` is the scanner's top match when it was wrong (#244).
    func upload(
        cardId: String, lang: String, consent: String, id: String, withdrawToken: String, jpeg: Data,
        kind: ContributionKind, predicted: CardKey?
    ) async throws -> UploadedContribution

    /// Withdraws an upload. A `404` (unknown id, or a token that doesn't fit) counts as done.
    func withdraw(id: String, withdrawToken: String) async throws
}
