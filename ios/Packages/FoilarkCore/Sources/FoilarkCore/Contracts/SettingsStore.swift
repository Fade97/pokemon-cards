// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// One persisted setting: its storage key (the Android `SharedPreferences` key, so a later sync or migration can map
/// them 1:1) and the value when it was never set.
public struct SettingsKey<Value: Sendable & Codable & Equatable>: Sendable, Hashable {
    public let name: String
    public let defaultValue: Value

    public init(_ name: String, default defaultValue: Value) {
        self.name = name
        self.defaultValue = defaultValue
    }

    public static func == (a: SettingsKey, b: SettingsKey) -> Bool { a.name == b.name }
    public func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

/// Small persisted settings (Kotlin `AppSettings` over SharedPreferences; on iOS UserDefaults). Typed keys instead of
/// one property per setting keep the protocol small: features add keys in their own files.
public protocol SettingsStore: Sendable {
    func value<V>(_ key: SettingsKey<V>) -> V
    func set<V>(_ key: SettingsKey<V>, _ value: V)
    /// Removes the stored value, so `value` returns the default again.
    func reset<V>(_ key: SettingsKey<V>)
    /// The current value first, then every change.
    func observe<V>(_ key: SettingsKey<V>) -> AsyncStream<V>
}

/// The keys of android `data/settings/AppSettings.kt`.
public enum SettingsKeys {
    /// Show the user's own photo of a copy instead of the catalog image.
    public static let preferOwnPhotos = SettingsKey("prefer_own_photos", default: false)
    /// The main market; `.auto` follows the region (`PriceRegion.effective`).
    public static let priceSource = SettingsKey("price_source", default: PriceSourcePreference.auto)
    /// Consent version for scan contributions; nil = not contributing.
    public static let contributionConsent = SettingsKey<String?>("contribution_consent", default: nil)
    /// Pro switch in debug builds (Android `DebugEntitlements`).
    public static let debugPro = SettingsKey("debug_pro", default: false)
    /// Download language packs over mobile data.
    public static let packsOnMobileData = SettingsKey("packs_on_mobile_data", default: false)
    /// Uuid of the custom collection scans also go into (#139); see `ScanTarget`.
    public static let scanTargetCollection = SettingsKey<String?>("scan_target_collection", default: nil)
    /// Set id of the featured set on the collections screen.
    public static let featuredSet = SettingsKey<String?>("featured_set", default: nil)
    public static let scanIntroSeen = SettingsKey("scan_intro_seen", default: false)
    public static let firstGoalDone = SettingsKey("first_goal_done", default: false)
    public static let setLegendVisits = SettingsKey("set_legend_visits", default: 0)
    /// The collections screen's view mode, stored by name.
    public static let collectionsView = SettingsKey<String?>("collections_view", default: nil)
    /// `Milestones.key`s already celebrated (#169).
    public static let celebratedMilestones = SettingsKey<Set<String>>("celebrated_milestones", default: [])
    public static let milestonesSeeded = SettingsKey("milestones_seeded", default: false)
    /// `RecapPeriod.key`s the user opened (#175).
    public static let openedRecaps = SettingsKey<Set<String>>("opened_recaps", default: [])

    /// When a set was last opened, epoch millis (Android key prefix `set_visit_`).
    public static func setVisitedAt(_ setId: String) -> SettingsKey<Int64?> { SettingsKey("set_visit_\(setId)", default: nil) }
}

extension SettingsStore {
    /// `AppSettings.clearScanTarget`: back to All Cards only, unless the user picked another collection meanwhile.
    public func clearScanTarget(uuid: String) {
        if value(SettingsKeys.scanTargetCollection) == uuid { set(SettingsKeys.scanTargetCollection, nil) }
    }

    /// `AppSettings.acceptContributionConsent` / `stopContributing`.
    public func acceptContributionConsent(version: String) { set(SettingsKeys.contributionConsent, version) }
    public func stopContributing() { reset(SettingsKeys.contributionConsent) }
}
