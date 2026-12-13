// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import XCTest

@testable import Foilark

/*
 * Fixtures of android `testing/TestCatalog.kt`: an in-memory database with the full schema, the 151 / SV2a catalog and
 * a clock the test moves by hand. Tests reach GRDB only through the app's types (`AppDatabase`, the DAOs), so the test
 * bundle needs no GRDB dependency of its own.
 */

func inMemoryDatabase() throws -> AppDatabase { try AppDatabase.inMemory() }

func card(_ id: String, _ setId: String, _ localId: String, _ language: String, type: EnergyType? = .fire) -> CardEntity {
    CardEntity(id: id, setId: setId, localId: localId, name: "Card \(localId)", language: language, energyType: type)
}

extension CardEntity {
    func named(_ name: String) -> CardEntity {
        var out = self
        out.name = name
        return out
    }
}

extension AppDatabase {
    /// 151 (international, 165) with EN and DE prints, and SV2a (JP, 165).
    func seedCatalog() async throws {
        try await write { db in
            let dao = CatalogDao(db)
            try dao.upsertSets([
                CardSetEntity(id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international),
                CardSetEntity(id: "SV2a", name: "ポケモンカード151", series: "SV", language: "ja", printedTotal: 165, region: .jp),
            ])
            try dao.upsertCards([
                card("sv03.5-001", "sv03.5", "001", "en", type: .grass),
                card("sv03.5-006", "sv03.5", "006", "en"),
                card("sv03.5-006", "sv03.5", "006", "de"),
                card("sv03.5-025", "sv03.5", "025", "de", type: .lightning),
                card("sv03.5-180", "sv03.5", "180", "en"),
                card("SV2a-006", "SV2a", "006", "ja"),
            ])
        }
    }
}

/// A clock the test moves by hand, so `updatedAt` values are exact (Kotlin `TestClock`).
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Instant.parse("2026-11-17T10:00:00Z")!

    var now: Instant {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(seconds: Int64) {
        lock.lock()
        current = current.plus(seconds: seconds)
        lock.unlock()
    }

    var function: @Sendable () -> Instant { { [self] in self.now } }
}

/// The first value of a stream (Kotlin `flow.first()`).
func first<T: Sendable>(_ stream: AsyncStream<T>, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    for await value in stream { return value }
    XCTFail("Stream ended without a value", file: file, line: line)
    throw CancellationError()
}

/// Asserts that `body` throws a SQLite constraint violation (Room's `SQLiteConstraintException`).
func assertConstraintViolation(
    _ body: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line
) async {
    do {
        try await body()
        XCTFail("Expected a constraint violation", file: file, line: line)
    } catch {
        XCTAssertTrue(AppDatabase.isConstraintViolation(error), "Unexpected error: \(error)", file: file, line: line)
    }
}

/// Decodes pack JSON the way packs arrive (`PackSet` and `PackCard` have no memberwise initializers).
func packSet(_ id: String, name: String? = nil, abbreviation: String? = nil, series: String = "Scarlet & Violet", official: Int = 10) throws -> PackSet {
    var json: [String: Any] = ["id": id, "name": name ?? "Set \(id)", "serieName": series, "official": official]
    if let abbreviation { json["abbreviation"] = abbreviation }
    return try JSONDecoder().decode(PackSet.self, from: JSONSerialization.data(withJSONObject: json))
}

func packCard(_ id: String, name: String? = nil, printings: [String]? = nil) throws -> PackCard {
    let setId = String(id[..<id.lastIndex(of: "-")!])
    let localId = String(id[id.index(after: id.lastIndex(of: "-")!)...])
    var json: [String: Any] = ["id": id, "setId": setId, "localId": localId, "name": name ?? "Card \(localId)", "image": "https://assets.tcgdex.net/en/x/\(id)"]
    if let printings { json["printings"] = printings }
    return try JSONDecoder().decode(PackCard.self, from: JSONSerialization.data(withJSONObject: json))
}
