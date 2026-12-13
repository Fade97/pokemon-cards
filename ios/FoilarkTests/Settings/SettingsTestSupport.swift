// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import XCTest

@testable import Foilark

/// Polls until `condition` holds (the view models run their work in tasks).
@MainActor
func waitUntil(
    _ message: @autoclosure () -> String = "condition", timeout: Duration = .seconds(10),
    file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool
) async {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        if ContinuousClock.now > deadline {
            XCTFail("timed out waiting for \(message())", file: file, line: line)
            return
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
}

/// A price refresh the test controls.
final class FakePriceRefresher: PriceRefresher, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    var result: RefreshResult
    /// When set, the refresh waits for `release()`.
    private var gate: CheckedContinuation<Void, Never>?
    private var held = false

    init(_ result: RefreshResult = .updated(cards: 3), held: Bool = false) {
        self.result = result
        self.held = held
    }

    var callCount: Int { lock.withLock { calls } }

    func release() {
        let waiting = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            held = false
            defer { gate = nil }
            return gate
        }
        waiting?.resume()
    }

    func refreshAllOwned() async -> RefreshResult {
        lock.withLock { calls += 1 }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let proceed = lock.withLock { () -> Bool in
                if held {
                    gate = continuation
                    return false
                }
                return true
            }
            if proceed { continuation.resume() }
        }
        return lock.withLock { result }
    }
}

/// Alerts in memory.
final class FakeAlertsSource: SettingsAlertsSource, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [AlertListItem]
    private var observers: [UUID: AsyncStream<[AlertListItem]>.Continuation] = [:]
    private(set) var deleted: [String] = []

    init(_ items: [AlertListItem]) { self.items = items }

    func observeAlerts() -> AsyncStream<[AlertListItem]> {
        let (stream, continuation) = AsyncStream<[AlertListItem]>.makeStream()
        let id = UUID()
        let current = lock.withLock { () -> [AlertListItem] in
            observers[id] = continuation
            return items
        }
        continuation.yield(current)
        continuation.onTermination = { [weak self] _ in
            self?.lock.withLock { _ = self?.observers.removeValue(forKey: id) }
        }
        return stream
    }

    func deleteAlert(uuid: String) async throws {
        let (list, targets) = lock.withLock { () -> ([AlertListItem], [AsyncStream<[AlertListItem]>.Continuation]) in
            deleted.append(uuid)
            items.removeAll { $0.alert.uuid == uuid }
            return (items, Array(observers.values))
        }
        for target in targets { target.yield(list) }
    }
}

/// A backup service that fails the way a bad file does.
struct FailingBackupService: BackupService {
    let error: any Error

    func export(_ type: BackupFileType, on date: Date) async throws -> BackupExport { throw error }
    func importBackup(_ contents: Data) async throws -> ImportResult { throw error }
}

enum SettingsFixtures {
    static let sets = [
        CardSetEntity(id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international),
        CardSetEntity(id: "de-sv03.5", name: "151", series: "Karmesin & Purpur", language: "de", printedTotal: 165, region: .international),
    ]

    static let cards = [
        CardEntity(id: "sv03.5-025", setId: "sv03.5", localId: "025", name: "Pikachu", language: "en", energyType: .lightning),
        CardEntity(id: "sv03.5-006", setId: "de-sv03.5", localId: "006", name: "Glurak-ex", language: "de", energyType: .fire),
        CardEntity(id: "sv03.5-006", setId: "sv03.5", localId: "006", name: "Charizard ex", language: "en", energyType: .fire),
    ]

    static let created = Instant.parse("2026-11-17T10:00:00Z")!
    static let later = Instant.parse("2026-11-18T08:30:00Z")!

    static let copies = [
        OwnedCopyEntity(
            uuid: "00000000-0000-4000-8000-000000000001", cardId: "sv03.5-025", cardLanguage: "en", quantity: 2,
            finish: .holo, condition: .nearMint, purchasePriceCents: 450, purchaseCurrency: "EUR",
            purchaseDate: LocalDate.parse("2026-10-02"), createdAt: created
        ),
        OwnedCopyEntity(
            uuid: "00000000-0000-4000-8000-000000000002", cardId: "sv03.5-006", cardLanguage: "de", quantity: 1,
            finish: .reverseHolo, condition: .lightlyPlayed, createdAt: created, updatedAt: later
        ),
        // A name that has to be quoted in the CSV.
        OwnedCopyEntity(
            uuid: "00000000-0000-4000-8000-000000000003", cardId: "sv03.5-006", cardLanguage: "en", quantity: 1,
            edition: .firstEdition, condition: .moderatelyPlayed, createdAt: created
        ),
    ]

    static let binder = CollectionEntity(
        uuid: "00000000-0000-4000-8000-0000000000b1", name: "Trade, \"pile\"", description: "Doubles", kind: .custom,
        updatedAt: later
    )

    static let alert = PriceAlertEntity(
        uuid: "00000000-0000-4000-8000-0000000000a1", cardId: "sv03.5-025", cardLanguage: "en", source: .cardmarket,
        variant: .normal, direction: .above, thresholdMinor: 1500, currency: "EUR", createdAt: created, triggeredAt: nil,
        armed: true
    )

    static let wanted = WantedCardEntity(
        uuid: "00000000-0000-4000-8000-0000000000c1", cardId: "sv03.5-006", cardLanguage: "en", createdAt: created
    )

    /// A store with a little of everything the backup holds.
    static func populatedStore() -> MemoryCollectionStore {
        MemoryCollectionStore(
            sets: sets, cards: cards, copies: copies, collections: [binder],
            memberships: [binder.uuid: [copies[0].uuid, copies[2].uuid]], alerts: [alert], wanted: [wanted]
        )
    }

    /// The same catalog without any user data, as a fresh phone with its packs installed.
    static func emptyStore(withCatalog: Bool = true) -> MemoryCollectionStore {
        MemoryCollectionStore(sets: withCatalog ? sets : [], cards: withCatalog ? cards : [])
    }
}
