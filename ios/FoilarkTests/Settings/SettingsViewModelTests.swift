// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import XCTest

@testable import Foilark

/// Settings view model (Android `SettingsViewModel`): the stored switches, the price refresh, the contribution switch,
/// the Pro alerts list and the backup flow.
@MainActor
final class SettingsViewModelTests: XCTestCase {
    private func makeModel(
        backup: (any BackupService)? = nil, prices: (any PriceRefresher)? = nil, alerts: (any SettingsAlertsSource)? = nil,
        contributions: (any ContributionRecords)? = nil, settings: AppSettingsStore? = nil
    ) -> SettingsViewModel {
        SettingsViewModel(
            settings: settings ?? AppSettingsStore(defaults: freshDefaults()), regionSource: .cardmarket, backup: backup,
            prices: prices, alerts: alerts, contributions: contributions,
            today: { Date(timeIntervalSince1970: 1_797_000_000) }
        )
    }

    // MARK: Stored settings

    func testStartsWithAndroidsDefaults() {
        let model = makeModel()
        XCTAssertFalse(model.preferOwnPhotos)
        XCTAssertEqual(model.priceSource, .auto)
        XCTAssertFalse(model.packsOnMobileData)
        XCTAssertFalse(model.contributing)
        XCTAssertFalse(model.isPro)
        XCTAssertFalse(model.refreshing)
        XCTAssertFalse(model.backupBusy)
        XCTAssertNil(model.backupMessage)
        XCTAssertNil(model.refreshResult)
        XCTAssertNil(model.alerts)
    }

    func testSwitchesWriteThroughToTheSettings() {
        let defaults = freshDefaults()
        let model = makeModel(settings: AppSettingsStore(defaults: defaults))
        model.preferOwnPhotos = true
        model.priceSource = .tcgplayer
        model.packsOnMobileData = true
        XCTAssertTrue(defaults.bool(forKey: "prefer_own_photos"))
        XCTAssertEqual(defaults.string(forKey: "price_source"), "TCGPLAYER")
        XCTAssertTrue(defaults.bool(forKey: "packs_on_mobile_data"))
        // A model made later reads them back.
        let again = makeModel(settings: AppSettingsStore(defaults: defaults))
        XCTAssertTrue(again.preferOwnPhotos)
        XCTAssertEqual(again.priceSource, .tcgplayer)
    }

    /// `contributing = consent == ContributionConsent.VERSION`: an older consent text does not count.
    func testContributingNeedsTheCurrentConsentVersion() {
        let settings = AppSettingsStore(defaults: freshDefaults())
        let model = makeModel(settings: settings)
        settings.acceptContributionConsent("cc0-1")
        XCTAssertFalse(model.contributing)
        settings.acceptContributionConsent(ContributionConsentText.version)
        XCTAssertTrue(model.contributing)
        XCTAssertEqual(ContributionConsentText.version, "train-1")
    }

    func testStoppingContributingTurnsItOffAndDropsQueuedScans() async {
        let settings = AppSettingsStore(defaults: freshDefaults())
        settings.acceptContributionConsent(ContributionConsentText.version)
        let records = PreviewContributionRecords()
        let model = makeModel(contributions: records, settings: settings)
        XCTAssertTrue(model.contributing)

        model.stopContributing()

        XCTAssertFalse(model.contributing)
        XCTAssertNil(settings.contributionConsent)
        await waitUntil("the queued scan to be dropped") { !records.current.contains { !$0.uploaded && !$0.withdrawRequested } }
        // What was sent stays on the list until the user withdraws it.
        XCTAssertTrue(records.current.contains { $0.uploaded })
    }

    func testStoppingContributingWorksWithoutTheService() {
        let settings = AppSettingsStore(defaults: freshDefaults())
        settings.acceptContributionConsent(ContributionConsentText.version)
        let model = makeModel(settings: settings)
        model.stopContributing()
        XCTAssertFalse(model.contributing)
    }

    // MARK: Prices

    func testRefreshShowsTheResultAndBlocksASecondRun() async {
        let refresher = FakePriceRefresher(.updated(cards: 12), held: true)
        let model = makeModel(prices: refresher)
        XCTAssertTrue(model.canRefreshPrices)

        let first = Task { await model.refreshPrices() }
        await waitUntil("the refresh to start") { model.refreshing }
        XCTAssertFalse(model.canRefreshPrices)
        XCTAssertNil(model.refreshResult)

        // Android: `if (refresh.value.first) return`.
        await model.refreshPrices()
        XCTAssertEqual(refresher.callCount, 1)

        refresher.release()
        await first.value
        XCTAssertFalse(model.refreshing)
        XCTAssertEqual(model.refreshResult, .updated(cards: 12))
        XCTAssertTrue(model.canRefreshPrices)
    }

    func testRefreshFailureIsKept() async {
        let model = makeModel(prices: FakePriceRefresher(.failed(cards: 4, reason: "offline")))
        await model.refreshPrices()
        XCTAssertEqual(model.refreshResult, .failed(cards: 4, reason: "offline"))
    }

    func testRefreshIsDisabledWithoutThePriceService() async {
        let model = makeModel()
        XCTAssertFalse(model.canRefreshPrices)
        await model.refreshPrices()
        XCTAssertNil(model.refreshResult)
        XCTAssertFalse(model.refreshing)
    }

    // MARK: Pro alerts

    private func alertItems() -> [AlertListItem] {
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

    /// Android lists the alerts only when the entitlement is active (`alerts` is null without Pro).
    func testAlertsShowOnlyWithPro() async {
        let source = FakeAlertsSource(alertItems())
        let settings = AppSettingsStore(defaults: freshDefaults())
        let model = makeModel(alerts: source, settings: settings)

        await model.observeAlerts()
        XCTAssertNil(model.alerts)

        model.debugPro = true
        XCTAssertTrue(model.isPro)
        let task = Task { await model.observeAlerts() }
        await waitUntil("the alerts") { model.alerts?.count == 2 }
        XCTAssertEqual(model.alerts?.map(\.title), ["025 Pikachu", "006 Glurak-ex"])

        model.deleteAlert(uuid: "a1")
        await waitUntil("the deletion") { model.alerts?.count == 1 }
        XCTAssertEqual(source.deleted, ["a1"])
        task.cancel()
    }

    // MARK: Backup export

    func testExportPreparesTheFileAndOpensTheExporter() async throws {
        let store = SettingsFixtures.populatedStore()
        let model = makeModel(backup: CollectionStoreBackupService(store: store))

        await model.prepareExport(.json)

        let export = try XCTUnwrap(model.pendingExport)
        XCTAssertTrue(model.isExporterPresented)
        XCTAssertFalse(model.backupBusy)
        XCTAssertEqual(export.copies, 3)
        XCTAssertEqual(export.type, .json)
        XCTAssertTrue(export.fileName.hasPrefix("cardindex-backup-"))
        XCTAssertTrue(export.fileName.hasSuffix(".json"))
        XCTAssertTrue(String(decoding: export.contents, as: UTF8.self).contains("cardindex-backup"))
        XCTAssertNil(model.backupMessage)

        // The message comes when the user has saved it.
        model.exportSaved()
        XCTAssertEqual(model.backupMessage, .exported(copies: 3))
        XCTAssertNil(model.pendingExport)
    }

    func testExportingCSVNamesTheFileLikeAndroid() async throws {
        let model = makeModel(backup: CollectionStoreBackupService(store: SettingsFixtures.populatedStore()))
        await model.prepareExport(.csv)
        let name = try XCTUnwrap(model.pendingExport).fileName
        XCTAssertTrue(name.hasPrefix("cardindex-backup-"))
        XCTAssertTrue(name.hasSuffix(".csv"))
    }

    func testAnExportThatFailsShowsTheReason() async {
        let model = makeModel(backup: FailingBackupService(error: BackupFormatError("Cannot write the file")))
        await model.prepareExport(.json)
        XCTAssertEqual(model.backupMessage, .failed(reason: "Cannot write the file"))
        XCTAssertNil(model.pendingExport)
        XCTAssertFalse(model.isExporterPresented)
        XCTAssertFalse(model.backupBusy)
    }

    func testExportEndedWithAnErrorShowsItAndWithoutOneShowsNothing() async {
        let model = makeModel(backup: CollectionStoreBackupService(store: SettingsFixtures.populatedStore()))
        await model.prepareExport(.json)
        model.exportEnded(error: nil)
        XCTAssertNil(model.backupMessage)

        await model.prepareExport(.json)
        model.exportEnded(error: BackupFormatError("Disk full"))
        XCTAssertEqual(model.backupMessage, .failed(reason: "Disk full"))
    }

    func testBackupButtonsAreOffWithoutTheService() async {
        let model = makeModel()
        XCTAssertFalse(model.canExport)
        await model.prepareExport(.json)
        XCTAssertNil(model.pendingExport)
        await model.importBackup(Data("{}".utf8))
        XCTAssertNil(model.backupMessage)
    }

    // MARK: Backup import

    func testImportReportsWhatChanged() async throws {
        let export = try await CollectionStoreBackupService(store: SettingsFixtures.populatedStore()).export(.json, on: Date())
        let target = SettingsFixtures.emptyStore()
        let model = makeModel(backup: CollectionStoreBackupService(store: target))

        await model.importBackup(export.contents)

        guard case let .imported(result)? = model.backupMessage else { return XCTFail("\(String(describing: model.backupMessage))") }
        XCTAssertEqual(result.copiesAdded, 3)
        XCTAssertEqual(result.copiesSkipped, 0)
        XCTAssertEqual(result.alertsAdded, 1)
        XCTAssertTrue(result.hasAlerts)
        XCTAssertFalse(model.backupBusy)
    }

    func testImportingAFileThatIsNoBackupFailsWithItsMessage() async {
        let target = SettingsFixtures.emptyStore()
        let model = makeModel(backup: CollectionStoreBackupService(store: target))

        await model.importBackup(Data("{\"format\":\"something-else\"}".utf8))

        guard case let .failed(reason)? = model.backupMessage else { return XCTFail("\(String(describing: model.backupMessage))") }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertTrue(target.allCopies.isEmpty)
    }

    func testAnOversizedFileIsRefusedBeforeItIsRead() async {
        let model = makeModel(backup: CollectionStoreBackupService(store: SettingsFixtures.emptyStore()))
        let big = Data(count: BackupFile.maxImportBytes + 1)
        await model.importBackup(big)
        guard case let .failed(reason)? = model.backupMessage else { return XCTFail("no failure") }
        XCTAssertTrue(reason.contains("50 MB"), reason)
    }

    func testARejectedRowRollsBackAndShowsTheStoresMessage() async throws {
        let export = try await CollectionStoreBackupService(store: SettingsFixtures.populatedStore()).export(.json, on: Date())
        let target = SettingsFixtures.emptyStore()
        target.failsOnApply = true
        let model = makeModel(backup: CollectionStoreBackupService(store: target))

        await model.importBackup(export.contents)

        XCTAssertEqual(model.backupMessage, .failed(reason: "Backup doesn't fit this app's data: constraint failed"))
        XCTAssertTrue(target.allCopies.isEmpty)
    }

    func testImportReadsThePickedFile() async throws {
        let export = try await CollectionStoreBackupService(store: SettingsFixtures.populatedStore()).export(.csv, on: Date())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).csv")
        try export.contents.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let target = SettingsFixtures.emptyStore()
        let model = makeModel(backup: CollectionStoreBackupService(store: target))

        await model.importFile(at: url)

        guard case let .imported(result)? = model.backupMessage else { return XCTFail("\(String(describing: model.backupMessage))") }
        XCTAssertEqual(result.copiesAdded, 3)
        XCTAssertEqual(target.allCopies.count, 3)
    }

    func testAFileThatCannotBeReadShowsAnError() async {
        let model = makeModel(backup: CollectionStoreBackupService(store: SettingsFixtures.emptyStore()))
        await model.importFile(at: URL(fileURLWithPath: "/nonexistent/backup.json"))
        guard case let .failed(reason)? = model.backupMessage else { return XCTFail("no failure") }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertFalse(model.backupBusy)
    }

    func testFileReaderRefusesAFileOverTheLimit() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("big-\(UUID().uuidString).json")
        try Data(count: 2048).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try BackupFileReader.read(url, maxBytes: 1024)) { error in
            XCTAssertTrue(error is BackupFormatError)
        }
        XCTAssertEqual(try BackupFileReader.read(url, maxBytes: 4096).count, 2048)
    }

    func testImportFailedFromTheImporterShowsTheError() {
        let model = makeModel(backup: CollectionStoreBackupService(store: SettingsFixtures.emptyStore()))
        model.importFailed(BackupFormatError("Not allowed"))
        XCTAssertEqual(model.backupMessage, .failed(reason: "Not allowed"))
    }
}
