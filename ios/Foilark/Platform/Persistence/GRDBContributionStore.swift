// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

/// The contribution queue's `ContributionStore` on the `contributions` table: android `ContributionDao` as the
/// `ContributionRepository` uses it. The queue's records (`ContributionRecord`) and the table rows
/// (`ContributionEntity`) carry the same fields; this type only converts between them.
final class GRDBContributionStore: ContributionStore {
    private let database: AppDatabase

    init(database: AppDatabase) { self.database = database }

    func insert(_ record: ContributionRecord) async throws -> Int64 {
        var entity = ContributionEntity(record)
        entity.id = 0
        let row = entity
        return try await database.write { try ContributionDao($0).insert(row) }
    }

    func byId(_ id: Int64) async throws -> ContributionRecord? {
        try await database.read { try ContributionDao($0).byId(id).map { ContributionRecord($0) } }
    }

    func observeAll() -> AsyncStream<[ContributionQueueItem]> {
        database.observe { db in
            try ContributionDao(db).all().map {
                ContributionQueueItem(contribution: ContributionRecord($0.contribution), cardName: $0.cardName, localId: $0.localId)
            }
        }
    }

    func pendingUploads() async throws -> [ContributionRecord] {
        try await database.read { try ContributionDao($0).pendingUploads().map { ContributionRecord($0) } }
    }

    func pendingWithdrawals() async throws -> [ContributionRecord] {
        try await database.read { try ContributionDao($0).pendingWithdrawals().map { ContributionRecord($0) } }
    }

    func markUploaded(id: Int64, remoteId: String, withdrawToken: String, at: Instant) async throws {
        try await database.write { try ContributionDao($0).markUploaded(id, remoteId: remoteId, token: withdrawToken, at: at) }
    }

    func requestWithdrawal(id: Int64) async throws {
        try await database.write { try ContributionDao($0).requestWithdrawal(id) }
    }

    func requestWithdrawalOfAll() async throws -> Int {
        try await database.write { try ContributionDao($0).requestWithdrawalOfAll() }
    }

    func delete(id: Int64) async throws {
        try await database.write { try ContributionDao($0).delete(id) }
    }
}

extension ContributionRecord {
    init(_ entity: ContributionEntity) {
        self.init(
            id: entity.id, cardId: entity.cardId, language: entity.language, cropPath: entity.cropPath,
            consentVersion: entity.consentVersion, createdAt: entity.createdAt, remoteId: entity.remoteId,
            withdrawToken: entity.withdrawToken, uploadedAt: entity.uploadedAt, withdrawRequested: entity.withdrawRequested,
            kind: entity.kind, predictedCardId: entity.predictedCardId, predictedLanguage: entity.predictedLanguage
        )
    }
}

extension ContributionEntity {
    init(_ record: ContributionRecord) {
        self.init(
            id: record.id, cardId: record.cardId, language: record.language, cropPath: record.cropPath,
            consentVersion: record.consentVersion, createdAt: record.createdAt, remoteId: record.remoteId,
            withdrawToken: record.withdrawToken, uploadedAt: record.uploadedAt, withdrawRequested: record.withdrawRequested,
            kind: record.kind, predictedCardId: record.predictedCardId, predictedLanguage: record.predictedLanguage
        )
    }
}
