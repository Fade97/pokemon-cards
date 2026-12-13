// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import XCTest

@testable import Foilark

/// Renders Settings and the Licenses screen in light and dark, at a large text size and on an iPad. Compare with
/// `design/screenshots/pearl-101/light-3-settings-tabs.png` and `dark-3-search-settings-review.png`.
@MainActor
final class SettingsScreenshotTests: XCTestCase {
    private let info = AppInfo(version: "0.1.0", build: 1, device: "Apple iPhone17,1", os: "26.1")

    private func makeModel(
        pro: Bool = false, contributing: Bool = false, packsOnMobileData: Bool = false, ownPhotos: Bool = false,
        priceSource: Foilark.PriceSourcePreference = .auto, region: PriceSource = .cardmarket
    ) -> SettingsViewModel {
        let settings = AppSettingsStore(defaults: freshDefaults())
        settings.debugPro = pro
        settings.preferOwnPhotos = ownPhotos
        settings.packsOnMobileData = packsOnMobileData
        settings.priceSource = priceSource
        if contributing { settings.acceptContributionConsent(ContributionConsentText.version) }
        return SettingsViewModel(
            settings: settings, regionSource: region,
            backup: CollectionStoreBackupService(store: SettingsFixtures.emptyStore()),
            prices: FakePriceRefresher(.updated(cards: 27)),
            alerts: FakeAlertsSource(Self.alerts()),
            contributions: PreviewContributionRecords()
        )
    }

    static func alerts() -> [AlertListItem] {
        [
            AlertListItem(alert: PriceAlert(
                uuid: "a1", cardId: "sv03.5-025", cardLanguage: "en", source: .cardmarket, variant: .normal,
                direction: .above, thresholdMinor: 1500, currency: "EUR", createdAt: SettingsFixtures.created
            ), title: "025 Pikachu"),
            AlertListItem(alert: PriceAlert(
                uuid: "a2", cardId: "sv03.5-006", cardLanguage: "de", source: .tcgplayer, variant: .holo,
                direction: .below, thresholdMinor: 800, currency: "USD", createdAt: SettingsFixtures.later,
                triggeredAt: SettingsFixtures.later, armed: false
            ), title: "006 Glurak-ex"),
        ]
    }

    private func screen(_ model: SettingsViewModel, languagesInstalled: Bool = true, notificationsOff: Bool = false) -> some View {
        SettingsScreen(
            model: model, appInfo: info, languagesInstalled: languagesInstalled, notificationsOff: notificationsOff,
            onAddSampleData: {}, onCheckAlerts: {}, scrollable: false
        )
    }

    /// Runs the alert observation until the list is there.
    private func withAlerts(_ model: SettingsViewModel) async {
        let task = Task { await model.observeAlerts() }
        await waitUntil("the alerts") { model.alerts != nil }
        task.cancel()
    }

    // MARK: Settings

    func testRenderSettingsLight() throws {
        let model = makeModel()
        try Shots.render("settings-light", scheme: .light) { screen(model) }
    }

    func testRenderSettingsDark() throws {
        let model = makeModel(ownPhotos: true, priceSource: .cardmarket)
        try Shots.render("settings-dark", scheme: .dark) { screen(model) }
    }

    func testRenderSettingsNoPacksLight() throws {
        let model = makeModel()
        try Shots.render("settings-nopacks-light", scheme: .light) { screen(model, languagesInstalled: false) }
    }

    func testRenderSettingsLargeText() throws {
        let model = makeModel()
        try Shots.render("settings-light-xxl", scheme: .light, textSize: .xxxLarge) { screen(model) }
    }

    func testRenderSettingsIPad() throws {
        let model = makeModel(contributing: true)
        try Shots.render("settings-ipad-light", scheme: .light, device: .iPad) { screen(model) }
    }

    /// Pro on, with its alerts; contributing on; the mobile data switch on; TCGplayer chosen in a US region.
    func testRenderSettingsProAndSwitchesOnDark() async throws {
        let model = makeModel(pro: true, contributing: true, packsOnMobileData: true, ownPhotos: true, priceSource: .tcgplayer, region: .tcgplayer)
        await withAlerts(model)
        try Shots.render("settings-pro-dark", scheme: .dark) { screen(model, notificationsOff: true) }
    }

    /// After "Update prices now" and an import.
    func testRenderSettingsResultsLight() async throws {
        let model = makeModel()
        await model.refreshPrices()
        let export = try await CollectionStoreBackupService(store: SettingsFixtures.populatedStore()).export(.json, on: Date())
        await model.importBackup(export.contents)
        try Shots.render("settings-results-light", scheme: .light) { screen(model) }
    }

    func testRenderSettingsFailuresDark() async throws {
        let model = SettingsViewModel(
            settings: AppSettingsStore(defaults: freshDefaults()), regionSource: .cardmarket,
            backup: FailingBackupService(error: BackupFormatError("Backup is damaged: format")),
            prices: FakePriceRefresher(.failed(cards: 3, reason: "offline"))
        )
        await model.refreshPrices()
        await model.importBackup(Data("x".utf8))
        try Shots.render("settings-failures-dark", scheme: .dark) { screen(model) }
    }

    /// Services that are not there: the buttons are off.
    func testRenderSettingsWithoutServicesLight() throws {
        let model = SettingsViewModel(settings: AppSettingsStore(defaults: freshDefaults()), regionSource: .cardmarket)
        try Shots.render("settings-noservices-light", scheme: .light) {
            SettingsScreen(model: model, appInfo: info, scrollable: false)
        }
    }

    // MARK: Licenses

    func testRenderLicensesLight() throws {
        try Shots.render("licenses-light", scheme: .light) {
            LicensesScreen(libraries: PreviewLicenseSource.sample, onBack: {}, scrollable: false)
        }
    }

    func testRenderLicensesDark() throws {
        try Shots.render("licenses-dark", scheme: .dark) {
            LicensesScreen(libraries: PreviewLicenseSource.sample, onBack: {}, scrollable: false)
        }
    }
}
