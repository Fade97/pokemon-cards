// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import GRDB

/// The live schema, for diagnostics and the schema tests (Room's `SchemaMigrationTest` counterpart). Read straight
/// from SQLite, so it shows what the file holds, not what `Schema` says.
extension AppDatabase {
    struct ColumnInfo: Sendable, Hashable {
        var name: String
        var type: String
        var notNull: Bool
        var defaultValue: String?
        /// Position in the primary key, 0 when not part of it.
        var primaryKeyIndex: Int
    }

    struct ForeignKeyInfo: Sendable, Hashable {
        var table: String
        var from: String
        var to: String
        var onDelete: String
        var onUpdate: String
    }

    /// App tables, without SQLite's and GRDB's own (`sqlite_sequence`, `grdb_migrations`).
    func tableNames() async throws -> Set<String> {
        try await read { db in
            Set(try String.fetchAll(db, sql: """
                SELECT name FROM sqlite_master WHERE type = 'table'
                AND name NOT LIKE 'sqlite_%' AND name <> 'grdb_migrations'
                """))
        }
    }

    /// Explicit indexes (SQLite's automatic primary-key indexes left out).
    func indexNames() async throws -> Set<String> {
        try await read { db in
            Set(try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'index' AND name NOT LIKE 'sqlite_%'"))
        }
    }

    /// The `CREATE` statement SQLite stored for a table or index.
    func storedSQL(_ name: String) async throws -> String? {
        try await read { try String.fetchOne($0, sql: "SELECT sql FROM sqlite_master WHERE name = ?", arguments: [name]) }
    }

    func columns(_ table: String) async throws -> [ColumnInfo] {
        try await read { db in
            try Row.fetchAll(db, sql: "PRAGMA table_info(\(table.quotedDatabaseIdentifier))").map { row in
                ColumnInfo(
                    name: row["name"], type: row["type"], notNull: row["notnull"], defaultValue: row["dflt_value"],
                    primaryKeyIndex: row["pk"]
                )
            }
        }
    }

    func foreignKeys(_ table: String) async throws -> [ForeignKeyInfo] {
        try await read { db in
            try Row.fetchAll(db, sql: "PRAGMA foreign_key_list(\(table.quotedDatabaseIdentifier))").map { row in
                ForeignKeyInfo(table: row["table"], from: row["from"], to: row["to"], onDelete: row["on_delete"], onUpdate: row["on_update"])
            }
        }
    }

    struct IndexInfo: Sendable, Hashable {
        var columns: [String]
        var unique: Bool
    }

    /// Columns of an index, in order, and whether it is unique.
    func indexInfo(_ index: String) async throws -> IndexInfo {
        try await read { db in
            let columns = try String.fetchAll(db, sql: "SELECT name FROM pragma_index_info(?) ORDER BY seqno", arguments: [index])
            let table = try String.fetchOne(db, sql: "SELECT tbl_name FROM sqlite_master WHERE name = ?", arguments: [index]) ?? ""
            let unique = try Bool.fetchOne(
                db, sql: "SELECT \"unique\" FROM pragma_index_list(?) WHERE name = ?", arguments: [table, index]) ?? false
            return IndexInfo(columns: columns, unique: unique)
        }
    }

    func userVersion() async throws -> Int {
        try await read { try Int.fetchOne($0, sql: "PRAGMA user_version") ?? 0 }
    }

    func foreignKeysEnabled() async throws -> Bool {
        try await read { try Bool.fetchOne($0, sql: "PRAGMA foreign_keys") ?? false }
    }

    /// Rows of a query with every column as SQLite's text form (`CAST(… AS TEXT)` semantics), NULL as nil. For
    /// checking stored forms against Room's.
    func textRows(sql: String) async throws -> [[String?]] {
        try await read { db in
            try Row.fetchAll(db, sql: sql).map { row in
                row.databaseValues.map { value -> String? in
                    switch value.storage {
                    case .null: return nil
                    case .int64(let v): return String(v)
                    case .double(let v): return String(v)
                    case .string(let v): return v
                    case .blob(let v): return v.base64EncodedString()
                    }
                }
            }
        }
    }

    /// Raw SQL, for maintenance and tests (Room's `openHelper.writableDatabase.execSQL`).
    func execute(sql: String) async throws {
        try await write { try $0.execute(sql: sql) }
    }

    /// A UNIQUE, NOT NULL, FOREIGN KEY or CHECK violation (Room's `SQLiteConstraintException`).
    static func isConstraintViolation(_ error: any Error) -> Bool {
        (error as? DatabaseError)?.resultCode == .SQLITE_CONSTRAINT
    }
}
