// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The consent text the user accepts on the consent screen; its version goes with every upload and the backend accepts
/// only versions it knows (Android `ContributionConsent.VERSION`, ADR 0016: training and testing only, never published).
enum ContributionConsentText {
    static let version = "train-1"
}

/// Where an upload stands (Android: `withdrawRequested`, `uploadedAt == null`, else shared).
enum ContributionState: Sendable, Equatable {
    case queued, shared, withdrawing
}

/// One row of "My contributions" (Android `ContributionItem`: the contribution with its card's name and number, when
/// the catalog has the card).
struct ContributionEntry: Sendable, Equatable, Identifiable {
    let id: Int64
    let kind: ContributionKind
    let cardId: String
    let language: String
    let cardName: String?
    let localId: String?
    let createdAt: Date
    let uploaded: Bool
    let withdrawRequested: Bool

    var state: ContributionState {
        if withdrawRequested { return .withdrawing }
        return uploaded ? .shared : .queued
    }
}

/// What the contribution screens read and do: the list of uploads, withdrawing one or all, and dropping what is still
/// queued when contributing is turned off. Android's `ContributionRepository`; the app's repository is adapted to it.
protocol ContributionRecords: Sendable {
    /// Newest first; emits the current list and again after every change.
    func observe() -> AsyncStream<[ContributionEntry]>
    func withdraw(id: Int64) async throws
    func withdrawAll() async throws
    /// Deletes the scans not sent yet (turning contributing off).
    func dropQueued() async throws
}

/// Records in memory for previews, screenshots and tests. Works like the real thing: a withdrawn upload shows "being
/// withdrawn", and every change is emitted.
final class PreviewContributionRecords: ContributionRecords, @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [ContributionEntry]
    private var observers: [UUID: AsyncStream<[ContributionEntry]>.Continuation] = [:]

    init(_ entries: [ContributionEntry] = PreviewContributionRecords.sample) {
        self.entries = entries
    }

    func observe() -> AsyncStream<[ContributionEntry]> {
        let (stream, continuation) = AsyncStream<[ContributionEntry]>.makeStream()
        let id = UUID()
        let current = lock.withLock { () -> [ContributionEntry] in
            observers[id] = continuation
            return entries
        }
        continuation.yield(current)
        continuation.onTermination = { [weak self] _ in
            self?.lock.withLock { _ = self?.observers.removeValue(forKey: id) }
        }
        return stream
    }

    func withdraw(id: Int64) async throws {
        change { entries in
            entries = entries.map { $0.id == id ? $0.withdrawing() : $0 }
        }
    }

    func withdrawAll() async throws {
        change { entries in entries = entries.map { $0.withdrawing() } }
    }

    func dropQueued() async throws {
        change { entries in entries.removeAll { !$0.uploaded && !$0.withdrawRequested } }
    }

    /// The current rows, for tests.
    var current: [ContributionEntry] { lock.withLock { entries } }

    private func change(_ edit: (inout [ContributionEntry]) -> Void) {
        let (list, targets) = lock.withLock { () -> ([ContributionEntry], [AsyncStream<[ContributionEntry]>.Continuation]) in
            edit(&entries)
            return (entries, Array(observers.values))
        }
        for target in targets { target.yield(list) }
    }

    /// Three uploads in the three states and a scan marked as not a card.
    static let sample: [ContributionEntry] = {
        let day: TimeInterval = 86_400
        // A fixed moment (2026-12-12 10:30 UTC), so screenshots do not change from day to day.
        let base = Date(timeIntervalSince1970: 1_797_071_400)
        return [
            ContributionEntry(
                id: 4, kind: .card, cardId: "sv03.5-006", language: "de", cardName: "Glurak-ex", localId: "006",
                createdAt: base, uploaded: false, withdrawRequested: false
            ),
            ContributionEntry(
                id: 3, kind: .card, cardId: "sv03.5-025", language: "en", cardName: "Pikachu", localId: "025",
                createdAt: base - day, uploaded: true, withdrawRequested: false
            ),
            ContributionEntry(
                id: 2, kind: .notCard, cardId: "", language: "", cardName: nil, localId: nil,
                createdAt: base - 2 * day, uploaded: true, withdrawRequested: false
            ),
            ContributionEntry(
                id: 1, kind: .card, cardId: "base1-4", language: "en", cardName: nil, localId: nil,
                createdAt: base - 5 * day, uploaded: true, withdrawRequested: true
            ),
        ]
    }()
}

private extension ContributionEntry {
    func withdrawing() -> ContributionEntry {
        ContributionEntry(
            id: id, kind: kind, cardId: cardId, language: language, cardName: cardName, localId: localId,
            createdAt: createdAt, uploaded: uploaded, withdrawRequested: true
        )
    }
}
