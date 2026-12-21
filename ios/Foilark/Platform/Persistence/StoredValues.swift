// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

/*
 * Column storage of the FoilarkCore types, identical to Room's (android `data/db/Converters.kt`):
 *
 * - enums by name (`Finish.reverseHolo` → `REVERSE_HOLO`, the raw values),
 * - `Instant` as epoch milliseconds (INTEGER),
 * - `LocalDate` as ISO-8601 text (`2026-03-12`),
 * - `Printings` as its keys joined with commas (`holo,firstEdition`), null for unknown,
 * - Booleans as 0/1.
 *
 * The core types stay free of GRDB: no retroactive `DatabaseValueConvertible` conformances (Codable types would pick
 * GRDB's JSON default otherwise, and two modules declaring the same conformance would clash). Records read and write
 * columns through these helpers instead.
 */

/// A stored value the core type cannot represent: an unknown enum name, a malformed date. Room would throw too.
struct StoredValueError: Error, CustomStringConvertible {
    let column: String
    let value: String

    var description: String { "Unreadable value '\(value)' in column \(column)" }
}

extension Row {
    /// A column that must hold a value of `T`.
    func value<T: DatabaseValueConvertible>(_ column: String, _ prefix: String = "") throws -> T {
        try decode(T.self, forColumn: prefix + column)
    }

    /// A column that may be NULL.
    func optional<T: DatabaseValueConvertible>(_ column: String, _ prefix: String = "") throws -> T? {
        try decode(T?.self, forColumn: prefix + column)
    }

    func enumValue<E: RawRepresentable>(_ column: String, _ prefix: String = "") throws -> E where E.RawValue == String {
        let name: String = try value(column, prefix)
        guard let value = E(rawValue: name) else { throw StoredValueError(column: prefix + column, value: name) }
        return value
    }

    func optionalEnum<E: RawRepresentable>(_ column: String, _ prefix: String = "") throws -> E? where E.RawValue == String {
        guard let name: String = try optional(column, prefix) else { return nil }
        guard let value = E(rawValue: name) else { throw StoredValueError(column: prefix + column, value: name) }
        return value
    }

    func instant(_ column: String, _ prefix: String = "") throws -> Instant {
        Instant(epochMilliseconds: try value(column, prefix))
    }

    func optionalInstant(_ column: String, _ prefix: String = "") throws -> Instant? {
        let millis: Int64? = try optional(column, prefix)
        return millis.map(Instant.init(epochMilliseconds:))
    }

    func optionalDate(_ column: String, _ prefix: String = "") throws -> LocalDate? {
        guard let text: String = try optional(column, prefix) else { return nil }
        guard let date = LocalDate.parse(text) else { throw StoredValueError(column: prefix + column, value: text) }
        return date
    }

    /// Room's `stringToPrintings`: unknown keys are dropped, nothing known is null.
    func printings(_ column: String, _ prefix: String = "") throws -> Printings? {
        Printings.parse(try optional(column, prefix))
    }
}

/// The stored form of a value, for `PersistenceContainer` and statement arguments.
enum Stored {
    static func millis(_ instant: Instant) -> Int64 { instant.epochMilliseconds }
    static func millis(_ instant: Instant?) -> Int64? { instant?.epochMilliseconds }
    static func date(_ date: LocalDate?) -> String? { date?.description }
    static func printings(_ printings: Printings?) -> String? { printings?.description }
}

/// Named statement arguments with Room-style list expansion: `IN (:languages)` becomes `IN (:languages0,:languages1)`.
/// Room binds a list the same way; an empty list matches nothing, as Room's `IN ()` does.
struct SQLArguments {
    private(set) var values: [String: (any DatabaseValueConvertible)?] = [:]

    subscript(name: String) -> (any DatabaseValueConvertible)? {
        get { values[name] ?? nil }
        set { values[name] = .some(newValue) }
    }

    /// Binds `list` as `name0`, `name1`, … and returns the parenthesised placeholder list for the SQL.
    mutating func list(_ name: String, _ list: some Sequence<some DatabaseValueConvertible>) -> String {
        var names: [String] = []
        for (i, value) in list.enumerated() {
            let key = "\(name)\(i)"
            values[key] = .some(value)
            names.append(":" + key)
        }
        return names.isEmpty ? "(SELECT NULL WHERE 0)" : "(" + names.joined(separator: ",") + ")"
    }

    var statementArguments: StatementArguments { StatementArguments(values) }
}

extension Sequence {
    /// Kotlin `chunked`: Room's DAOs split long id lists to stay below SQLite's bound-parameter limit.
    func chunked(_ size: Int) -> [[Element]] {
        var out: [[Element]] = []
        var current: [Element] = []
        current.reserveCapacity(size)
        for element in self {
            current.append(element)
            if current.count == size {
                out.append(current)
                current = []
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}

extension MutablePersistableRecord {
    /// Room `@Update`: updates the row with this primary key; a row that no longer exists is skipped, not an error
    /// (GRDB's `update` throws `RecordError.recordNotFound` there).
    func roomUpdate(_ db: Database) throws {
        do {
            try update(db)
        } catch RecordError.recordNotFound {
            return
        }
    }
}
