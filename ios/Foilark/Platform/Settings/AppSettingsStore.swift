// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Observation

/// Main price market; `auto` follows the region (EU → Cardmarket, US → TCGplayer). Port of `PriceSourcePreference`
/// in `data/prices/Prices.kt`; stored by its Android name.
enum PriceSourcePreference: String, CaseIterable, Codable, Sendable {
    case auto = "AUTO"
    case cardmarket = "CARDMARKET"
    case tcgplayer = "TCGPLAYER"
}

/// User settings in `UserDefaults`. Port of `data/settings/AppSettings.kt` (Android `settings` SharedPreferences):
/// same keys, defaults and rules. Each value is observable; a write goes to `UserDefaults` at once.
@MainActor
@Observable
final class AppSettingsStore {
    /// The Android preference keys, kept verbatim so a backup or a later migration names the same values.
    enum Keys {
        static let preferOwnPhotos = "prefer_own_photos"
        static let priceSource = "price_source"
        static let contributionConsent = "contribution_consent"
        static let debugPro = "debug_pro"
        static let packsOnMobileData = "packs_on_mobile_data"
        static let scanTarget = "scan_target_collection"
        static let featuredSet = "featured_set"
        static let scanIntroSeen = "scan_intro_seen"
        static let firstGoalDone = "first_goal_done"
        static let celebratedMilestones = "celebrated_milestones"
        static let milestonesSeeded = "milestones_seeded"
        static let setVisitPrefix = "set_visit_"
        static let openedRecaps = "opened_recaps"
        static let setLegendVisits = "set_legend_visits"
        static let collectionsView = "collections_view"
        /// iOS only, until the packs service lands: stands in for "a language pack is installed" in the first-run gate.
        static let languagePackInstalledStub = "stub_language_pack_installed"
    }

    private let defaults: UserDefaults

    /// Show the user's own photo of a copy instead of the CDN image wherever both exist.
    var preferOwnPhotos: Bool {
        didSet { defaults.set(preferOwnPhotos, forKey: Keys.preferOwnPhotos) }
    }

    /// Main price market; an unknown stored name reads as `auto`.
    var priceSource: PriceSourcePreference {
        didSet { defaults.set(priceSource.rawValue, forKey: Keys.priceSource) }
    }

    /// The consent text version the user accepted for scan contributions (#14), or nil when contributing is off. Off
    /// by default; only the consent screen turns it on.
    private(set) var contributionConsent: String? {
        didSet { write(contributionConsent, Keys.contributionConsent) }
    }

    /// Language packs may download over mobile data (#137). Off by default: all packs together are about 110 MB.
    var packsOnMobileData: Bool {
        didSet { defaults.set(packsOnMobileData, forKey: Keys.packsOnMobileData) }
    }

    /// Uuid of the custom collection scans are added to besides All Cards (#139), or nil for All Cards only.
    var scanTargetCollection: String? {
        didSet { write(scanTargetCollection, Keys.scanTarget) }
    }

    /// Set id pinned to the Collections foil cover (#156), or nil for the default: the most valuable set.
    var featuredSet: String? {
        didSet { write(featuredSet, Keys.featuredSet) }
    }

    /// The user has scanned a card before (#162): the Scan tray's long explanation is a first-run hint.
    var scanIntroSeen: Bool {
        didSet { defaults.set(scanIntroSeen, forKey: Keys.scanIntroSeen) }
    }

    /// The first-run goal (#174) is behind the user; the Scan screen stops counting.
    var firstGoalDone: Bool {
        didSet { defaults.set(firstGoalDone, forKey: Keys.firstGoalDone) }
    }

    /// How many times the set detail screen showed its slot legend on its own (#165).
    var setLegendVisits: Int {
        didSet { defaults.set(setLegendVisits, forKey: Keys.setLegendVisits) }
    }

    /// Name of the view the Collections home showed last (#164); nil before the first switch.
    var collectionsView: String? {
        didSet { write(collectionsView, Keys.collectionsView) }
    }

    /// Set milestones already celebrated (#169), as "setId|language|level".
    var celebratedMilestones: Set<String> {
        didSet { defaults.set(celebratedMilestones.sorted(), forKey: Keys.celebratedMilestones) }
    }

    /// Milestones reached before #169 shipped were marked celebrated once, so an update celebrates nothing old.
    var milestonesSeeded: Bool {
        didSet { defaults.set(milestonesSeeded, forKey: Keys.milestonesSeeded) }
    }

    /// Recaps (#175) opened at least once, by period key ("2026-11", "2026"); the others show as new.
    var openedRecaps: Set<String> {
        didSet { defaults.set(openedRecaps.sorted(), forKey: Keys.openedRecaps) }
    }

    /// Debug builds only: pretend to have Pro (#17) until sign-in and billing exist (#16).
    var debugPro: Bool {
        didSet { defaults.set(debugPro, forKey: Keys.debugPro) }
    }

    /// iOS stub for the first-run gate until the packs service reports installed packs. Off by default.
    var languagePackInstalledStub: Bool {
        didSet { defaults.set(languagePackInstalledStub, forKey: Keys.languagePackInstalledStub) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        preferOwnPhotos = defaults.bool(forKey: Keys.preferOwnPhotos)
        priceSource = defaults.string(forKey: Keys.priceSource).flatMap(PriceSourcePreference.init(rawValue:)) ?? .auto
        contributionConsent = defaults.string(forKey: Keys.contributionConsent)
        packsOnMobileData = defaults.bool(forKey: Keys.packsOnMobileData)
        scanTargetCollection = defaults.string(forKey: Keys.scanTarget)
        featuredSet = defaults.string(forKey: Keys.featuredSet)
        scanIntroSeen = defaults.bool(forKey: Keys.scanIntroSeen)
        firstGoalDone = defaults.bool(forKey: Keys.firstGoalDone)
        setLegendVisits = defaults.integer(forKey: Keys.setLegendVisits)
        collectionsView = defaults.string(forKey: Keys.collectionsView)
        celebratedMilestones = Set(defaults.stringArray(forKey: Keys.celebratedMilestones) ?? [])
        milestonesSeeded = defaults.bool(forKey: Keys.milestonesSeeded)
        openedRecaps = Set(defaults.stringArray(forKey: Keys.openedRecaps) ?? [])
        debugPro = defaults.bool(forKey: Keys.debugPro)
        languagePackInstalledStub = defaults.bool(forKey: Keys.languagePackInstalledStub)
    }

    /// Contributing on, with the consent text [version] the user accepted.
    func acceptContributionConsent(_ version: String) {
        contributionConsent = version
    }

    /// Contributing off.
    func stopContributing() {
        contributionConsent = nil
    }

    /// Back to All Cards only, if the target still is [uuid] (a deleted collection); a newer choice stays.
    func clearScanTarget(_ uuid: String) {
        if scanTargetCollection == uuid { scanTargetCollection = nil }
    }

    /// When the set detail screen of [setId] was last opened (#169), in epoch milliseconds; nil for never.
    func setVisitedAt(_ setId: String) -> Int64? {
        guard let millis = (defaults.object(forKey: Keys.setVisitPrefix + setId) as? NSNumber)?.int64Value,
              millis >= 0
        else { return nil }
        return millis
    }

    func markSetVisited(_ setId: String, atMillis: Int64) {
        defaults.set(NSNumber(value: atMillis), forKey: Keys.setVisitPrefix + setId)
    }

    private func write(_ value: String?, _ key: String) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}
