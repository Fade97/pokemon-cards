// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import XCTest

@testable import Foilark

/// A recognition index card as the Android repository tests build it (`ref(localId, lang, set, printings)`).
func refCard(_ localId: String, lang: String = "de", set: String = "sv03.5", printings: [String]? = nil) -> RefCard {
    RefCard(
        key: "\(lang)/\(set)-\(localId)", cardId: "\(set)-\(localId)", lang: lang, setId: set, setName: "151",
        localId: localId, official: 165, name: "Card \(localId)", imageUrl: "https://assets.tcgdex.net/x", unseen: false,
        printingVariants: printings.flatMap { Printings.ofKeys($0) }
    )
}

/// A fresh, empty directory per test (Kotlin `TemporaryFolder`).
func makeRepositoryTestDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("repo-tests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A clock the test sets in milliseconds (the Kotlin tests' `var clock = 1_000L`).
final class MillisClock: @unchecked Sendable {
    private let lock = NSLock()
    private var millis: Int64

    init(_ millis: Int64) { self.millis = millis }

    var now: Instant {
        lock.lock()
        defer { lock.unlock() }
        return Instant(epochMilliseconds: millis)
    }

    func advance(_ by: Int64) {
        lock.lock()
        millis += by
        lock.unlock()
    }

    var function: @Sendable () -> Instant { { [self] in self.now } }
}

/// `UserDefaults` of their own per test, so settings never leak between tests.
func freshTestDefaults(_ name: String = #function) -> UserDefaults {
    let suite = "RepositoryTests.\(name).\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
}

extension AppDatabase {
    func allCopies() async throws -> [CopyWithCard] { try await read { try CopyDao($0).allCopies() } }

    func copy(_ id: Int64) async throws -> OwnedCopyEntity? { try await read { try CopyDao($0).byId(id) } }

    func reviewItem(_ id: Int64) async throws -> ReviewItemEntity? { try await read { try ReviewDao($0).item(id) } }

    func reviewCandidates() async throws -> [ReviewCandidateWithCard] { try await read { try ReviewDao($0).candidatesWithCards() } }

    func deleteCopy(_ id: Int64) async throws { try await write { try CopyDao($0).deleteById(id) } }

    func memberships() async throws -> [CopyMembership] { try await read { try CollectionDao($0).memberships() } }

    func copiesInCollection(_ id: Int64) async throws -> [Int64] {
        try await read { try CollectionDao($0).copiesInCollection(id).map(\.copy.id) }
    }

    func customCollection(_ name: String, kind: CollectionKind = .custom) async throws -> CollectionEntity {
        let entity = CollectionEntity(name: name, kind: kind, updatedAt: Instant(epochMilliseconds: 1_000))
        return try await write { db in
            let dao = CollectionDao(db)
            return try dao.byId(dao.insert(entity))!
        }
    }

    func ensureCatalog(_ cards: [RefCard]) async throws { try await write { try ScanCatalog.ensure(cards, in: $0) } }
}
