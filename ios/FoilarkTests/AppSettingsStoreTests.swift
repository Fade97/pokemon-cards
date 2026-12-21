// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@testable import Foilark

extension XCTestCase {
    /// An empty `UserDefaults` suite of its own, removed when the test ends.
    func freshDefaults() -> UserDefaults {
        let suite = "FoilarkTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return defaults
    }
}

@MainActor
final class AppSettingsStoreTests: XCTestCase {
    func testDefaultsMatchAndroid() {
        let settings = AppSettingsStore(defaults: freshDefaults())
        XCTAssertFalse(settings.preferOwnPhotos)
        XCTAssertEqual(settings.priceSource, .auto)
        XCTAssertNil(settings.contributionConsent)
        XCTAssertFalse(settings.packsOnMobileData)
        XCTAssertNil(settings.scanTargetCollection)
        XCTAssertNil(settings.featuredSet)
        XCTAssertFalse(settings.scanIntroSeen)
        XCTAssertFalse(settings.firstGoalDone)
        XCTAssertEqual(settings.setLegendVisits, 0)
        XCTAssertNil(settings.collectionsView)
        XCTAssertEqual(settings.celebratedMilestones, [])
        XCTAssertFalse(settings.milestonesSeeded)
        XCTAssertEqual(settings.openedRecaps, [])
        XCTAssertFalse(settings.debugPro)
        XCTAssertFalse(settings.languagePackInstalledStub)
        XCTAssertNil(settings.setVisitedAt("sv1"))
    }

    func testValuesPersistUnderTheAndroidKeys() {
        let defaults = freshDefaults()
        let settings = AppSettingsStore(defaults: defaults)
        settings.preferOwnPhotos = true
        settings.priceSource = .tcgplayer
        settings.acceptContributionConsent("2")
        settings.packsOnMobileData = true
        settings.scanTargetCollection = "uuid-1"
        settings.featuredSet = "sv1"
        settings.scanIntroSeen = true
        settings.firstGoalDone = true
        settings.setLegendVisits = 3
        settings.collectionsView = "BINDERS"
        settings.celebratedMilestones = ["sv1|en|50", "sv1|de|25"]
        settings.milestonesSeeded = true
        settings.openedRecaps = ["2026-11", "2026"]
        settings.debugPro = true
        settings.markSetVisited("sv1", atMillis: 1_765_000_000_000)

        XCTAssertTrue(defaults.bool(forKey: "prefer_own_photos"))
        XCTAssertEqual(defaults.string(forKey: "price_source"), "TCGPLAYER")
        XCTAssertEqual(defaults.string(forKey: "contribution_consent"), "2")
        XCTAssertTrue(defaults.bool(forKey: "packs_on_mobile_data"))
        XCTAssertEqual(defaults.string(forKey: "scan_target_collection"), "uuid-1")
        XCTAssertEqual(defaults.string(forKey: "featured_set"), "sv1")
        XCTAssertTrue(defaults.bool(forKey: "scan_intro_seen"))
        XCTAssertTrue(defaults.bool(forKey: "first_goal_done"))
        XCTAssertEqual(defaults.integer(forKey: "set_legend_visits"), 3)
        XCTAssertEqual(defaults.string(forKey: "collections_view"), "BINDERS")
        XCTAssertEqual(Set(defaults.stringArray(forKey: "celebrated_milestones") ?? []), ["sv1|en|50", "sv1|de|25"])
        XCTAssertTrue(defaults.bool(forKey: "milestones_seeded"))
        XCTAssertEqual(Set(defaults.stringArray(forKey: "opened_recaps") ?? []), ["2026-11", "2026"])
        XCTAssertTrue(defaults.bool(forKey: "debug_pro"))
        XCTAssertEqual((defaults.object(forKey: "set_visit_sv1") as? NSNumber)?.int64Value, 1_765_000_000_000)

        let reread = AppSettingsStore(defaults: defaults)
        XCTAssertTrue(reread.preferOwnPhotos)
        XCTAssertEqual(reread.priceSource, .tcgplayer)
        XCTAssertEqual(reread.contributionConsent, "2")
        XCTAssertTrue(reread.packsOnMobileData)
        XCTAssertEqual(reread.scanTargetCollection, "uuid-1")
        XCTAssertEqual(reread.featuredSet, "sv1")
        XCTAssertTrue(reread.scanIntroSeen)
        XCTAssertTrue(reread.firstGoalDone)
        XCTAssertEqual(reread.setLegendVisits, 3)
        XCTAssertEqual(reread.collectionsView, "BINDERS")
        XCTAssertEqual(reread.celebratedMilestones, ["sv1|en|50", "sv1|de|25"])
        XCTAssertTrue(reread.milestonesSeeded)
        XCTAssertEqual(reread.openedRecaps, ["2026-11", "2026"])
        XCTAssertTrue(reread.debugPro)
        XCTAssertEqual(reread.setVisitedAt("sv1"), 1_765_000_000_000)
    }

    /// An unknown stored market reads as Auto, like `entries.firstOrNull { it.name == name } ?: AUTO`.
    func testUnknownPriceSourceReadsAsAuto() {
        let defaults = freshDefaults()
        defaults.set("EBAY", forKey: "price_source")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).priceSource, .auto)
        defaults.set("CARDMARKET", forKey: "price_source")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).priceSource, .cardmarket)
    }

    /// Contributing is off by default; stopping removes the accepted version.
    func testStopContributingRemovesTheConsent() {
        let defaults = freshDefaults()
        let settings = AppSettingsStore(defaults: defaults)
        settings.acceptContributionConsent("1")
        settings.stopContributing()
        XCTAssertNil(settings.contributionConsent)
        XCTAssertNil(defaults.object(forKey: "contribution_consent"))
    }

    /// Optional values set to nil are removed, not stored empty.
    func testNilRemovesTheKey() {
        let defaults = freshDefaults()
        let settings = AppSettingsStore(defaults: defaults)
        settings.featuredSet = "sv1"
        settings.featuredSet = nil
        settings.collectionsView = "SETS"
        settings.collectionsView = nil
        XCTAssertNil(defaults.object(forKey: "featured_set"))
        XCTAssertNil(defaults.object(forKey: "collections_view"))
    }

    /// A deleted collection clears the scan target only if it still is the target; a newer choice stays.
    func testClearScanTargetOnlyClearsTheSameCollection() {
        let settings = AppSettingsStore(defaults: freshDefaults())
        settings.scanTargetCollection = "new"
        settings.clearScanTarget("old")
        XCTAssertEqual(settings.scanTargetCollection, "new")
        settings.clearScanTarget("new")
        XCTAssertNil(settings.scanTargetCollection)
    }

    /// Android reads a missing or negative visit time as "never".
    func testNegativeSetVisitReadsAsNever() {
        let defaults = freshDefaults()
        let settings = AppSettingsStore(defaults: defaults)
        settings.markSetVisited("sv1", atMillis: -1)
        XCTAssertNil(settings.setVisitedAt("sv1"))
        settings.markSetVisited("sv1", atMillis: 0)
        XCTAssertEqual(settings.setVisitedAt("sv1"), 0)
    }

    // MARK: PackPreferences

    func testPackPreferencesDefaultsAndPersistence() {
        let defaults = freshDefaults()
        let packs = PackPreferences(defaults: defaults)
        XCTAssertEqual(packs.wanted, [])
        XCTAssertFalse(packs.pickerDone)
        XCTAssertNil(packs.lastPolledAt)

        packs.wanted = ["en", "de"]
        packs.pickerDone = true
        packs.lastPolledAt = Date(timeIntervalSince1970: 1_765_000_000)

        XCTAssertEqual(Set(defaults.stringArray(forKey: "wanted") ?? []), ["en", "de"])
        XCTAssertTrue(defaults.bool(forKey: "picker_done"))
        XCTAssertEqual((defaults.object(forKey: "last_poll") as? NSNumber)?.int64Value, 1_765_000_000_000)

        let reread = PackPreferences(defaults: defaults)
        XCTAssertEqual(reread.wanted, ["en", "de"])
        XCTAssertTrue(reread.pickerDone)
        XCTAssertEqual(reread.lastPolledAt, Date(timeIntervalSince1970: 1_765_000_000))

        reread.lastPolledAt = nil
        XCTAssertNil(PackPreferences(defaults: defaults).lastPolledAt)
    }

    // MARK: UiLocale

    /// English strings only, so the UI locale is English on every phone (#250).
    func testUiLocaleIsEnglish() {
        XCTAssertEqual(UiLocale.current.language.languageCode?.identifier, "en")
        XCTAssertEqual(UiLocale.locale(tag: "").identifier, "en")
        XCTAssertEqual(UiLocale.locale(tag: "de").language.languageCode?.identifier, "de")
    }
}
