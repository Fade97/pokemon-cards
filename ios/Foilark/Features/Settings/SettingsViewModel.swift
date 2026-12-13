// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import Observation

/// Outcome of the last export or import, shown under the backup buttons (Android `BackupMessage`).
enum BackupMessage: Equatable, Sendable {
    case exported(copies: Int)
    case imported(ImportResult)
    case failed(reason: String)
}

/// State and actions of Settings. Port of `SettingsViewModel.kt`. The stored settings are read straight from
/// `AppSettingsStore` (both are observable, so the screen follows a change); what is slow or can fail (prices, backup)
/// runs through the services, which are nil while the app does not provide them. The buttons that need one are then
/// disabled, and the lists are empty, as Android's are with nothing to show.
@MainActor
@Observable
final class SettingsViewModel {
    let settings: AppSettingsStore
    /// What "Automatic" means in this region (Android `SettingsUiState.regionSource`).
    let regionSource: PriceSource

    private(set) var refreshing = false
    private(set) var refreshResult: RefreshResult?
    private(set) var backupBusy = false
    private(set) var backupMessage: BackupMessage?
    /// A backup written and waiting for the user to pick where it goes; the screen shows the file exporter for it.
    private(set) var pendingExport: BackupExport?
    var isExporterPresented = false
    var isImporterPresented = false
    /// Every price alert, oldest first, with its card; nil without Pro (Android `alerts`).
    private(set) var alerts: [AlertListItem]?

    @ObservationIgnored private let backup: (any BackupService)?
    @ObservationIgnored private let prices: (any PriceRefresher)?
    @ObservationIgnored private let alertsSource: (any SettingsAlertsSource)?
    @ObservationIgnored private let contributions: (any ContributionRecords)?
    @ObservationIgnored private let today: @Sendable () -> Date

    init(
        settings: AppSettingsStore,
        regionSource: PriceSource = PriceRegion.defaultSource(),
        backup: (any BackupService)? = nil,
        prices: (any PriceRefresher)? = nil,
        alerts: (any SettingsAlertsSource)? = nil,
        contributions: (any ContributionRecords)? = nil,
        today: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.settings = settings
        self.regionSource = regionSource
        self.backup = backup
        self.prices = prices
        self.alertsSource = alerts
        self.contributions = contributions
        self.today = today
    }

    // MARK: Stored settings

    var preferOwnPhotos: Bool {
        get { settings.preferOwnPhotos }
        set { settings.preferOwnPhotos = newValue }
    }

    var priceSource: PriceSourcePreference {
        get { settings.priceSource }
        set { settings.priceSource = newValue }
    }

    var packsOnMobileData: Bool {
        get { settings.packsOnMobileData }
        set { settings.packsOnMobileData = newValue }
    }

    /// Debug builds only (#17): Pro without sign-in or billing.
    var debugPro: Bool {
        get { settings.debugPro }
        set { settings.debugPro = newValue }
    }

    /// Pro (#76). There is no billing on iOS yet, so only the debug switch grants it.
    var isPro: Bool { ProAccess.isPro(settings) }

    /// Scan contributions are on: the current consent text was accepted (`consent == ContributionConsent.VERSION`).
    var contributing: Bool { settings.contributionConsent == ContributionConsent.version }

    var canExport: Bool { backup != nil && !backupBusy }
    var canRefreshPrices: Bool { prices != nil && !refreshing }

    // MARK: Prices

    /// Fetches the prices of every owned card now, ignoring the 12-hour cache age.
    func refreshPrices() async {
        guard let prices, !refreshing else { return }
        refreshing = true
        refreshResult = nil
        let result = await prices.refreshAllOwned()
        refreshing = false
        refreshResult = result
    }

    // MARK: Alerts

    /// Keeps `alerts` current while Pro is on (Android `flatMapLatest` on `isPro`); the screen starts it with
    /// `.task(id: isPro)`, so turning Pro on or off restarts it.
    func observeAlerts() async {
        guard isPro, let alertsSource else {
            alerts = nil
            return
        }
        for await list in alertsSource.observeAlerts() {
            if Task.isCancelled { return }
            alerts = list
        }
    }

    func deleteAlert(uuid: String) {
        guard let alertsSource else { return }
        Task { try? await alertsSource.deleteAlert(uuid: uuid) }
    }

    // MARK: Contributions

    /// Turning contributions on goes through the consent screen; off works right here and drops unsent scans.
    func stopContributing() {
        settings.stopContributing()
        guard let contributions else { return }
        Task { try? await contributions.dropQueued() }
    }

    // MARK: Backup

    /// Writes the backup and offers it to the file exporter (Android picks the file first, then writes).
    func prepareExport(_ type: BackupFileType) async {
        guard let backup, !backupBusy else { return }
        backupBusy = true
        backupMessage = nil
        do {
            pendingExport = try await backup.export(type, on: today())
            backupBusy = false
            isExporterPresented = true
        } catch {
            backupBusy = false
            backupMessage = .failed(reason: Self.reason(error))
        }
    }

    /// The user saved the file.
    func exportSaved() {
        guard let export = pendingExport else { return }
        pendingExport = nil
        backupMessage = .exported(copies: export.copies)
    }

    /// The exporter was closed without saving, or saving failed.
    func exportEnded(error: Error?) {
        pendingExport = nil
        if let error { backupMessage = .failed(reason: Self.reason(error)) }
    }

    /// Reads the picked file and merges it in.
    func importFile(at url: URL) async {
        await runImport { try await Task.detached { try BackupFileReader.read(url) }.value }
    }

    /// Merges backup contents that are already read.
    func importBackup(_ contents: Data) async {
        await runImport { contents }
    }

    /// The importer was closed with an error (not a cancel).
    func importFailed(_ error: Error) {
        guard !backupBusy else { return }
        backupMessage = .failed(reason: Self.reason(error))
    }

    private func runImport(_ read: () async throws -> Data) async {
        guard let backup, !backupBusy else { return }
        backupBusy = true
        backupMessage = nil
        do {
            let contents = try await read()
            backupMessage = .imported(try await backup.importBackup(contents))
        } catch {
            backupMessage = .failed(reason: Self.reason(error))
        }
        backupBusy = false
    }

    /// What the error says: Android shows `e.message` for a format error, an I/O error or a security error.
    static func reason(_ error: Error) -> String {
        if let format = error as? BackupFormatError { return format.message }
        return error.localizedDescription
    }
}
