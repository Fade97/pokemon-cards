// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// android `data/pro/Entitlements.kt` (ADR 0012): Pro only through the debug switch and the tester token.
@MainActor
final class EntitlementsTests: XCTestCase {
    func testNoEntitlementsIsNeverPro() async {
        let entitlements = NoEntitlements()
        let now = await entitlements.isProNow()
        XCTAssertFalse(now)
        XCTAssertNil(entitlements.token())
        var seen: [Bool] = []
        for await value in entitlements.isPro { seen.append(value) }
        XCTAssertEqual(seen, [false])
    }

    func testDebugEntitlementsFollowTheSwitchAndSendTheToken() async {
        let settings = AppSettingsStore(defaults: freshDefaults())
        let entitlements = DebugEntitlements.make(settings: settings, testToken: "tester-token")

        let off = await entitlements.isProNow()
        XCTAssertFalse(off)
        settings.debugPro = true
        let on = await entitlements.isProNow()
        XCTAssertTrue(on)
        XCTAssertEqual(entitlements.token(), "tester-token")
    }

    func testWithoutATokenTheSwitchStillShowsProButNothingIsSent() async {
        let settings = AppSettingsStore(defaults: freshDefaults())
        settings.debugPro = true
        let entitlements = DebugEntitlements.make(settings: settings, testToken: nil)

        let pro = await entitlements.isProNow()
        XCTAssertTrue(pro, "the switch shows the Pro screens")
        XCTAssertNil(entitlements.token(), "the backend then answers 401")
    }

    func testABlankTokenIsNoToken() {
        for blank in ["", "   ", "\n"] {
            let entitlements = DebugEntitlements(current: { true }, changes: { AsyncStream { $0.finish() } }, testToken: blank)
            XCTAssertNil(entitlements.token(), "'\(blank)'")
        }
        let padded = DebugEntitlements(current: { true }, changes: { AsyncStream { $0.finish() } }, testToken: "  abc \n")
        XCTAssertEqual(padded.token(), "abc")
    }

    func testTheProStreamStartsWithTheSwitchAndFollowsIt() async {
        let settings = AppSettingsStore(defaults: freshDefaults())
        let entitlements = DebugEntitlements.make(settings: settings, testToken: nil)
        var iterator = entitlements.isPro.makeAsyncIterator()

        let initial = await iterator.next()
        XCTAssertEqual(initial, false)

        settings.debugPro = true
        let on = await iterator.next()
        XCTAssertEqual(on, true)

        settings.debugPro = false
        let off = await iterator.next()
        XCTAssertEqual(off, false)
    }

    func testTheStreamEndsWhenTheConsumerStops() async {
        let settings = AppSettingsStore(defaults: freshDefaults())
        let entitlements = DebugEntitlements.make(settings: settings, testToken: nil)
        let consumer = Task { @MainActor in
            for await _ in entitlements.isPro { break }
        }
        await consumer.value // returns: the loop left after the first value and the observation task is cancelled
    }

    // MARK: The token's source

    func testTheTokenComesFromInfoPlistOrTheEnvironment() {
        XCTAssertNil(ProTestToken.load(bundle: Bundle(for: Self.self), environment: [:]))
        XCTAssertEqual(ProTestToken.load(bundle: Bundle(for: Self.self), environment: ["FOILARK_PRO_TEST_TOKEN": " from-env \n"]), "from-env")
        XCTAssertNil(ProTestToken.load(bundle: Bundle(for: Self.self), environment: ["FOILARK_PRO_TEST_TOKEN": "  "]))
    }

    // MARK: The gate in the repository

    /// Review d5a: the key comes from the Debug-only build setting; the release workflow checks the archive for it.
    func testTheTokenKeyIsADebugOnlyInfoPlistEntry() {
        let value = Bundle(for: AppContainer.self).object(forInfoDictionaryKey: ProTestToken.infoKey)
        #if DEBUG
        XCTAssertNotNil(value as? String, "Debug builds carry the key (empty unless a developer set the token)")
        #else
        XCTAssertNil(value, "no other configuration may ship the key")
        #endif
    }

    func testReleaseEntitlementsKeepTheHistoryRepositoryOffTheNetwork() async throws {
        let database = try inMemoryDatabase()
        let api = FakePriceHistoryApi { _, _ in [:] }
        let repository = GRDBPriceHistoryRepository(database: database, api: api, entitlements: NoEntitlements())

        let result = await repository.refresh(cardIds: ["sv03.5-025"], from: LocalDate.parse("2026-11-01")!)

        XCTAssertEqual(result, .notPro)
        XCTAssertTrue(api.calls.isEmpty)
    }

    func testTheDebugTokenIsWhatTheHistoryRequestSends() async throws {
        let settings = AppSettingsStore(defaults: freshDefaults())
        settings.debugPro = true
        let database = try inMemoryDatabase()
        let api = FakePriceHistoryApi { _, call in [call.sets[0]: HistoryMonth(cards: [:])] }
        let repository = GRDBPriceHistoryRepository(
            database: database, api: api, entitlements: DebugEntitlements.make(settings: settings, testToken: "tester-token"),
            clock: { Instant.parse("2026-11-17T10:00:00Z")! }
        )

        _ = await repository.refresh(cardIds: ["sv03.5-025"], from: LocalDate.parse("2026-11-01")!)

        XCTAssertEqual(api.calls.map(\.token), ["tester-token"])
    }

    func testTheContainersFactoryIsProOnlyInDebugBuilds() async {
        let settings = AppSettingsStore(defaults: freshDefaults())
        settings.debugPro = true
        let entitlements = ProEntitlements.makeDefault(settings: settings)
        let pro = await entitlements.isProNow()
        #if DEBUG
        XCTAssertTrue(pro, "debug builds follow the switch")
        #else
        XCTAssertFalse(pro, "release builds are never Pro until sign-in and billing exist (#16)")
        XCTAssertNil(entitlements.token())
        #endif
    }
}

/// `price_source` AUTO follows the region; an explicit choice wins (android `AppSettings.primarySource`).
@MainActor
final class MainPriceSourceTests: XCTestCase {
    func testAutoFollowsTheRegion() {
        XCTAssertEqual(MainPriceSource.resolve(.auto, regionCode: "DE"), .cardmarket)
        XCTAssertEqual(MainPriceSource.resolve(.auto, regionCode: "FR"), .cardmarket)
        XCTAssertEqual(MainPriceSource.resolve(.auto, regionCode: "US"), .tcgplayer)
        XCTAssertEqual(MainPriceSource.resolve(.auto, regionCode: "CA"), .tcgplayer)
        XCTAssertEqual(MainPriceSource.resolve(.auto, regionCode: "JP"), .cardmarket, "Japan has neither market; Cardmarket covers international prints")
        XCTAssertEqual(MainPriceSource.resolve(.auto, regionCode: nil), .cardmarket)
    }

    func testAnExplicitChoiceIgnoresTheRegion() {
        XCTAssertEqual(MainPriceSource.resolve(.tcgplayer, regionCode: "DE"), .tcgplayer)
        XCTAssertEqual(MainPriceSource.resolve(.cardmarket, regionCode: "US"), .cardmarket)
    }

    func testTheSettingsStoresPreferenceResolvesLikeTheCoresOne() {
        let settings = AppSettingsStore(defaults: freshDefaults())
        XCTAssertEqual(MainPriceSource.current(settings: settings, regionCode: "US"), .tcgplayer)
        settings.priceSource = .cardmarket
        XCTAssertEqual(MainPriceSource.current(settings: settings, regionCode: "US"), .cardmarket)
    }

    func testTheDeviceRegionIsLocaleCurrentsRegion() {
        // The default argument is the device's region; whatever it is, AUTO must agree with the core's rule for it.
        let region = Locale.current.region?.identifier
        XCTAssertEqual(MainPriceSource.resolve(.auto), PriceRegion.defaultSource(regionCode: region))
    }

    func testTheStreamFollowsTheSetting() async {
        let settings = AppSettingsStore(defaults: freshDefaults())
        var iterator = MainPriceSource.observe(settings: settings, regionCode: "DE").makeAsyncIterator()

        let initial = await iterator.next()
        XCTAssertEqual(initial, .cardmarket)
        settings.priceSource = .tcgplayer
        let changed = await iterator.next()
        XCTAssertEqual(changed, .tcgplayer)
    }
}
