// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The settings the set detail screen reads and writes (Android `AppSettings`: `featuredSet`, `setLegendVisits`,
/// `setVisitedAt` / `markSetVisited`, the price source, the celebrated milestones). `AppSettingsStore` is the real one;
/// tests use `MemorySetDetailSettings`.
@MainActor
protocol SetDetailSettings: AnyObject {
    /// Set id pinned to the Collections foil cover (#156), or nil.
    var featuredSet: String? { get set }
    /// How many times a set screen showed its slot legend on its own (#165).
    var setLegendVisits: Int { get set }
    /// Whether the own photo of a copy stands in for the catalog image wherever both exist (ADR 0009).
    var preferOwnPhotos: Bool { get }
    /// The main market: the user's choice, or the region's (`PriceRegion`).
    var primaryPriceSource: PriceSource { get }
    /// Set milestones already celebrated (#169), as `Milestones.key`.
    var celebratedMilestones: Set<String> { get set }
    var milestonesSeeded: Bool { get set }
    /// When a set was last opened (#169), epoch millis.
    func setVisitedAt(_ setId: String) -> Int64?
    func markSetVisited(_ setId: String, atMillis: Int64)
}

extension AppSettingsStore: SetDetailSettings {
    var primaryPriceSource: PriceSource {
        switch priceSource {
        case .auto: PriceRegion.defaultSource()
        case .cardmarket: .cardmarket
        case .tcgplayer: .tcgplayer
        }
    }
}

/// Settings in memory, for tests and previews.
@MainActor
final class MemorySetDetailSettings: SetDetailSettings {
    var featuredSet: String?
    var setLegendVisits: Int
    var preferOwnPhotos: Bool
    var primaryPriceSource: PriceSource
    var celebratedMilestones: Set<String>
    var milestonesSeeded: Bool
    private var visits: [String: Int64]

    init(
        featuredSet: String? = nil,
        setLegendVisits: Int = SetLegend.firstVisits,
        preferOwnPhotos: Bool = false,
        primaryPriceSource: PriceSource = .tcgplayer,
        celebratedMilestones: Set<String> = [],
        milestonesSeeded: Bool = true,
        visits: [String: Int64] = [:]
    ) {
        self.featuredSet = featuredSet
        self.setLegendVisits = setLegendVisits
        self.preferOwnPhotos = preferOwnPhotos
        self.primaryPriceSource = primaryPriceSource
        self.celebratedMilestones = celebratedMilestones
        self.milestonesSeeded = milestonesSeeded
        self.visits = visits
    }

    func setVisitedAt(_ setId: String) -> Int64? { visits[setId] }
    func markSetVisited(_ setId: String, atMillis: Int64) { visits[setId] = atMillis }
}

/// Decides and remembers set milestone celebrations (#169): the screen-side counterpart of FoilarkCore's
/// `SetMilestones` actor, on the main actor because the persisted state is `AppSettingsStore`'s. The first use marks
/// every milestone already reached as celebrated, so people who owned cards before this shipped don't get a burst of
/// old celebrations.
@MainActor
final class SetDetailCelebrator {
    private let settings: any SetDetailSettings
    private let allCopies: @Sendable () async -> [CopyWithCard]

    init(settings: any SetDetailSettings, allCopies: @escaping @Sendable () async -> [CopyWithCard]) {
        self.settings = settings
        self.allCopies = allCopies
    }

    /// The highest new milestone of `setId` in `language` (`copiesInSet`: the set's copies in every language), now
    /// marked as celebrated together with any lower ones it skipped; nil when nothing new was reached.
    func celebrate(setId: String, language: String, copiesInSet: [CopyWithCard]) async -> Milestone? {
        await seedOnce()
        let copies = copiesInSet.filter { $0.copy.cardLanguage == language }
        guard let progress = Milestones.progressOf(copies), let first = copies.first else { return nil }
        let done = settings.celebratedMilestones
        let fresh = Milestones.reached(progress).filter {
            !done.contains(Milestones.key(setId: setId, language: language, level: $0))
        }
        guard let top = fresh.max() else { return nil }
        settings.celebratedMilestones = done.union(fresh.map { Milestones.key(setId: setId, language: language, level: $0) })
        return Milestone(set: first.set, language: language, level: top, progress: progress)
    }

    private func seedOnce() async {
        if settings.milestonesSeeded { return }
        let reached = Milestones.reachedKeys(await allCopies())
        // Read again after the suspension: another celebration may have written meanwhile.
        settings.celebratedMilestones = settings.celebratedMilestones.union(reached)
        settings.milestonesSeeded = true
    }
}
