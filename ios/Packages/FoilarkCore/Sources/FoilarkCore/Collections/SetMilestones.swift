// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// A set milestone just reached (#169): `level` percent of `set`'s base numbers in `language`.
/// Port of android `data/collections/SetMilestones.kt`.
public struct Milestone: Sendable, Hashable {
    public var set: CardSetEntity
    public var language: String
    public var level: Int
    public var progress: SetProgress

    public init(set: CardSetEntity, language: String, level: Int, progress: SetProgress) {
        self.set = set
        self.language = language
        self.level = level
        self.progress = progress
    }

    public var complete: Bool { level == 100 }
}

/// Set milestones (#169): 25, 50, 75 and 100 % of a set's base numbers in one language. Secret rares count apart and
/// never push a set over a milestone. Each milestone is celebrated once per set and language.
public enum Milestones {
    public static let levels = [25, 50, 75, 100]

    /// The milestones `progress` has reached, lowest first.
    public static func reached(_ progress: SetProgress) -> [Int] {
        guard progress.printedTotal > 0 else { return [] }
        return levels.filter { progress.base * 100 >= $0 * progress.printedTotal }
    }

    public static func key(setId: String, language: String, level: Int) -> String { "\(setId)|\(language)|\(level)" }

    /// The progress of `copies` (one set, one language) as the set header counts it.
    public static func progressOf(_ copies: [CopyWithCard]) -> SetProgress? {
        guard let set = copies.first?.set else { return nil }
        return setProgress(copies.map(\.card.localId), printedTotal: set.printedTotal)
    }

    /// Every milestone `copies` have reached, per set and language, as keys: what an update marks as celebrated.
    public static func reachedKeys(_ copies: [CopyWithCard]) -> Set<String> {
        let groups = groupedInOrder(copies) { CardKey(id: $0.card.setId, language: $0.copy.cardLanguage) }
        var out = Set<String>()
        for (pair, group) in groups {
            guard let progress = progressOf(group) else { continue }
            for level in reached(progress) { out.insert(key(setId: pair.id, language: pair.language, level: level)) }
        }
        return out
    }
}

/// Decides and remembers celebrations (#169). The stores are the persisted state (`SettingsStore` in the app, plain
/// variables in tests); `allCopies` and `copiesInSet` read the collection. The first use marks every milestone already
/// reached as celebrated, so people who owned cards before this shipped don't get a burst of old celebrations.
/// An actor where Kotlin uses a Mutex; the stores are synchronous so each decision runs without suspending.
public actor SetMilestones {
    public struct Store<T: Sendable>: Sendable {
        public let get: @Sendable () -> T
        public let set: @Sendable (T) -> Void

        public init(get: @escaping @Sendable () -> T, set: @escaping @Sendable (T) -> Void) {
            self.get = get
            self.set = set
        }
    }

    private let celebrated: Store<Set<String>>
    private let seeded: Store<Bool>
    private let allCopies: @Sendable () async throws -> [CopyWithCard]
    private let copiesInSet: @Sendable (String) async throws -> [CopyWithCard]

    public init(
        celebrated: Store<Set<String>>,
        seeded: Store<Bool>,
        allCopies: @escaping @Sendable () async throws -> [CopyWithCard],
        copiesInSet: @escaping @Sendable (String) async throws -> [CopyWithCard]
    ) {
        self.celebrated = celebrated
        self.seeded = seeded
        self.allCopies = allCopies
        self.copiesInSet = copiesInSet
    }

    /// Marks old milestones as celebrated, once. Call early (screen start), before the first new card.
    public func seed() async throws { try await seedLocked() }

    /// The highest new milestone of `setId` in `language`, now marked as celebrated together with any lower ones it
    /// skipped; nil when nothing new was reached.
    public func celebrate(setId: String, language: String) async throws -> Milestone? {
        try await seedLocked()
        let copies = try await copiesInSet(setId).filter { $0.copy.cardLanguage == language }
        guard let progress = Milestones.progressOf(copies), let first = copies.first else { return nil }
        // No suspension between reading and writing the celebrated set, so two calls can't both celebrate.
        let done = celebrated.get()
        let fresh = Milestones.reached(progress).filter { !done.contains(Milestones.key(setId: setId, language: language, level: $0)) }
        guard let top = fresh.max() else { return nil }
        celebrated.set(done.union(fresh.map { Milestones.key(setId: setId, language: language, level: $0) }))
        return Milestone(set: first.set, language: language, level: top, progress: progress)
    }

    private func seedLocked() async throws {
        if seeded.get() { return }
        let reached = Milestones.reachedKeys(try await allCopies())
        celebrated.set(celebrated.get().union(reached))
        seeded.set(true)
    }
}
