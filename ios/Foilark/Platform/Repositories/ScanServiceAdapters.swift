// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/*
 * The Scan screen's store protocols (`Features/Scan/ScanStores.swift`) on the repositories `AppBootstrap` installs:
 * the screen keeps its small contracts, the data layer keeps the Android shapes.
 */

/// Live-scan writes and the session ledger (Android `ScanRepository` + `ScanSessionDao` + `CopyDao.observeCardCount`).
final class RepositoryScanSessionStore: ScanSessionStore, Sendable {
    let scans: ScanRepository
    let database: AppDatabase

    init(scans: ScanRepository, database: AppDatabase) {
        self.scans = scans
        self.database = database
    }

    func addHit(card: RefCard, targetUuid: String?, sessionId: String) async throws -> ScanHit {
        try await scans.addHit(card, targetUuid: targetUuid, sessionId: sessionId)
    }

    func setVariant(copyId: Int64, finish: Finish, edition: Edition, condition: Condition) async throws -> Bool {
        try await scans.setVariant(copyId: copyId, finish: finish, edition: edition, condition: condition)
    }

    func undo(copyId: Int64) async throws -> Bool { try await scans.undo(copyId: copyId) }

    func observeSession(_ sessionId: String) -> AsyncStream<[CopyWithCard]> { database.observeSession(sessionId) }

    func otherNumbersInSets(sessionId: String, setIds: [String]) async throws -> [SetNumber] {
        try await database.read { try ScanSessionDao($0).otherNumbersInSets(sessionId, setIds: setIds) }
    }

    func observeCardCount() -> AsyncStream<Int> { database.observeCardCount() }

    func allCopies() async throws -> [OwnedCopyEntity] {
        try await database.read { try CopyDao($0).allCopies() }.map(\.copy)
    }
}

/// Unsure scans go into the same queue Review works through.
extension ReviewQueueRepository: ScanReviewQueueStore {}

/// Set milestones (#169): the core actor already has the Scan screen's two calls.
extension SetMilestones: ScanMilestoneStore {}

/// Crops of auto-added cards for the open dataset (#14).
extension ContributionService: ScanContributionStore {
    func contribute(cardId: String, language: String, jpeg: Data) async throws -> Int64? {
        try await repository.contribute(cardId: cardId, lang: language, jpeg: jpeg)
    }
}

extension AppContainer {
    /// The services of the app for the Scan screen: b6's repositories behind the screen's protocols. A slot without
    /// a database stays nil and the screen turns that part off.
    var scanServices: ScanServices {
        ScanServices(
            scans: scans.flatMap { scans in database.map { RepositoryScanSessionStore(scans: scans, database: $0) } },
            reviewQueue: reviewQueue,
            collections: collections as? any CollectionStore,
            prices: prices as? any PriceRepository,
            milestones: milestones,
            contributions: contributions as? any ScanContributionStore
        )
    }
}
