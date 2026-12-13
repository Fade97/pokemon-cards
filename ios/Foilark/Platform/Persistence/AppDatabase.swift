// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB
import os

/// The local collection database (ADR 0006), port of android `data/db/CardIndexDatabase.kt`.
///
/// One `DatabasePool` (WAL, concurrent reads) for the whole app, so every observation sees every write, as Room's
/// invalidation tracker needs one shared database. Tests use an in-memory `DatabaseQueue` with the same migrator.
///
/// Reads and writes go through `read`/`write` with the DAO for the tables involved:
/// `try await db.write { try CopyDao($0).insert(copy) }`; a closure is one transaction, so several DAO calls in one
/// closure commit or roll back together (Room's `withTransaction`). Kotlin `Flow` queries are `observe { … }`.
final class AppDatabase: Sendable {
    let writer: any DatabaseWriter

    /// Opens (and migrates) `writer`.
    init(_ writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    /// File name as on Android (`cardindex.db`), in Application Support.
    static let fileName = "cardindex.db"

    /// The app's database file. Application Support is included in device backups, like Android Auto Backup.
    static func open(directory: URL? = nil) throws -> AppDatabase {
        let fm = FileManager.default
        let dir = try directory ?? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let pool = try DatabasePool(path: dir.appendingPathComponent(fileName).path, configuration: configuration())
        return try AppDatabase(pool)
    }

    /// An empty in-memory database with the full schema, for tests and previews.
    static func inMemory() throws -> AppDatabase {
        try AppDatabase(DatabaseQueue(configuration: configuration()))
    }

    private static func configuration() -> Configuration {
        var config = Configuration()
        // Room enables foreign keys too; GRDB's default, stated because the catalog policy relies on it (Entities.kt).
        config.foreignKeysEnabled = true
        config.label = "cardindex"
        return config
    }

    /*
     * Migrations. iOS starts at Room's final schema (v11), so it has a single migration, "v1", that creates it.
     * Future schema changes map 1:1: Room `MIGRATION_11_12` becomes `registerMigration("v2")` with the same SQL, plus
     * `PRAGMA user_version = 12`, so both platforms stay at the same schema. Never edit a registered migration.
     */
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            for sql in Schema.v1 { try db.execute(sql: sql) }
            try db.execute(sql: "PRAGMA user_version = \(Schema.roomVersion)")
        }
        return migrator
    }

    // MARK: Access

    func read<T: Sendable>(_ value: @escaping @Sendable (Database) throws -> T) async throws -> T {
        try await writer.read(value)
    }

    @discardableResult
    func write<T: Sendable>(_ updates: @escaping @Sendable (Database) throws -> T) async throws -> T {
        try await writer.write(updates)
    }

    /// A Room `Flow` query: the current value first, then a new one after every commit that touches the tables `fetch`
    /// read. Finishes when the consumer stops iterating; a failing fetch is logged and ends the stream.
    func observe<T: Sendable>(_ fetch: @escaping @Sendable (Database) throws -> T) -> AsyncStream<T> {
        let observation = ValueObservation.tracking(fetch)
        let reader: any DatabaseReader = writer
        return AsyncStream { continuation in
            let task = Task {
                do {
                    for try await value in observation.values(in: reader) { continuation.yield(value) }
                } catch is CancellationError {
                } catch {
                    Self.log.error("Observation failed: \(String(describing: error), privacy: .public)")
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// `observe` that hands a failing fetch to the consumer instead of ending quietly.
    func observeThrowing<T: Sendable>(_ fetch: @escaping @Sendable (Database) throws -> T) -> AsyncThrowingStream<T, Error> {
        let observation = ValueObservation.tracking(fetch)
        let reader: any DatabaseReader = writer
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await value in observation.values(in: reader) { continuation.yield(value) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "AppDatabase")
}
