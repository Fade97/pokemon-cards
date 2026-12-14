// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

/// Settings (#100, Pearl): one section per topic on the page, built from the shared rows, buttons and notices. What each
/// control stores is unchanged. About has the version, the privacy policy and the tester feedback form, and the
/// open-source licenses (#136). Port of `ui/settings/SettingsScreen.kt` (route `settings/home`).
///
/// The services come from `AppContainer`; while one is not there its buttons are off and its lists empty.
struct SettingsView: View {
    @Environment(AppContainer.self) private var container: AppContainer?
    @Environment(AppRouter.self) private var router: AppRouter?

    var body: some View {
        SettingsHost(
            settings: container?.settings ?? AppSettingsStore.ephemeral(),
            backup: container?.backupService,
            prices: container?.priceRefresher,
            alerts: container?.alertsSource,
            contributions: container?.contributionRecords,
            languagesInstalled: container?.packs?.hasInstalledPacks ?? false,
            router: router,
            onAddSampleData: container?.addSampleDataAction,
            onCheckAlerts: container?.checkAlertsAction
        )
        // The services arrive after the first frame: a screen built for the old ones starts over.
        .id(container?.settingsServiceIdentity)
    }
}

// MARK: Resolving the services

/// Which services the screen was built with, so a change of them rebuilds it.
struct SettingsServiceIdentity: Hashable {
    let collections: ObjectIdentifier?
    let prices: ObjectIdentifier?
    let contributions: ObjectIdentifier?
}

extension AppContainer {
    var settingsServiceIdentity: SettingsServiceIdentity {
        SettingsServiceIdentity(
            collections: collections.map { ObjectIdentifier($0) },
            prices: prices.map { ObjectIdentifier($0) },
            contributions: contributions.map { ObjectIdentifier($0) }
        )
    }

    /// Backup export and import over the collections service as a `CollectionStore`.
    var backupService: (any BackupService)? {
        guard let store = collections as? any CollectionStore else { return nil }
        let alerts = priceAlerts
        return CollectionStoreBackupService(store: store, onAlertsImported: { await alerts?.alertsImported() })
    }

    /// "Update prices now": the prices service as a `PriceRepository` and the collections service as a `CollectionStore`.
    var priceRefresher: (any PriceRefresher)? {
        guard let store = collections as? any CollectionStore, let repository = prices as? any PriceRepository else { return nil }
        return PriceRepositoryRefresher(prices: repository, store: store)
    }

    /// The Pro alerts list: the prices service as a `PriceAlertStore`.
    var alertsSource: (any SettingsAlertsSource)? {
        guard let store = collections as? any CollectionStore, let alerts = prices as? any PriceAlertStore else { return nil }
        return StoreAlertsSource(alerts: alerts, store: store)
    }

    /// The contribution service as `ContributionRecords` (the app's repository is adapted to it).
    var contributionRecords: (any ContributionRecords)? {
        contributions as? any ContributionRecords
    }
}

extension AppSettingsStore {
    /// Settings that live only as long as the screen: for a screen shown without an `AppContainer` (previews).
    static func ephemeral() -> AppSettingsStore {
        AppSettingsStore(defaults: UserDefaults(suiteName: "foilark.ephemeral.\(UUID().uuidString)") ?? .standard)
    }
}

// MARK: Host

/// Owns the view model, the file exporter and the file importer.
private struct SettingsHost: View {
    @State private var model: SettingsViewModel
    @State private var notificationsOff = false
    private let languagesInstalled: Bool
    private let router: AppRouter?
    private let onAddSampleData: (() -> Void)?
    private let onCheckAlerts: (() -> Void)?

    init(
        settings: AppSettingsStore,
        backup: (any BackupService)?,
        prices: (any PriceRefresher)?,
        alerts: (any SettingsAlertsSource)?,
        contributions: (any ContributionRecords)?,
        languagesInstalled: Bool,
        router: AppRouter?,
        onAddSampleData: (() -> Void)? = nil,
        onCheckAlerts: (() -> Void)? = nil
    ) {
        _model = State(initialValue: SettingsViewModel(
            settings: settings, backup: backup, prices: prices, alerts: alerts, contributions: contributions
        ))
        self.languagesInstalled = languagesInstalled
        self.router = router
        self.onAddSampleData = onAddSampleData
        self.onCheckAlerts = onCheckAlerts
    }

    var body: some View {
        @Bindable var model = model
        SettingsScreen(
            model: model,
            languagesInstalled: languagesInstalled,
            notificationsOff: notificationsOff,
            onOpenLanguages: { router?.navigate(.languages) },
            onOpenConsent: { router?.navigate(.consent) },
            onOpenContributions: { router?.navigate(.contributions) },
            onOpenDesignGallery: { router?.navigate(.design) },
            onOpenLicenses: { router?.navigate(.licenses) },
            onExport: { type in Task { await model.prepareExport(type) } },
            onImport: { model.isImporterPresented = true },
            onAddSampleData: onAddSampleData,
            onCheckAlerts: onCheckAlerts
        )
        // The alerts list follows Pro: turning it on or off restarts the observation.
        .task(id: model.isPro) { await model.observeAlerts() }
        .task { notificationsOff = await NotificationPermission.isOff() }
        .fileExporter(
            isPresented: $model.isExporterPresented,
            document: BackupDocument(data: model.pendingExport?.contents ?? Data()),
            contentType: model.pendingExport?.type.contentType ?? .json,
            defaultFilename: model.pendingExport?.fileName
        ) { result in
            switch result {
            case .success:
                model.exportSaved()
            case let .failure(error):
                model.exportEnded(error: (error as? CocoaError)?.code == .userCancelled ? nil : error)
            }
        }
        .fileImporter(
            isPresented: $model.isImporterPresented,
            // Some file managers label CSV as plain text or don't type it at all.
            allowedContentTypes: [.json, .commaSeparatedText, .plainText, .data]
        ) { result in
            switch result {
            case let .success(url):
                Task { await model.importFile(at: url) }
            case let .failure(error):
                if (error as? CocoaError)?.code != .userCancelled { model.importFailed(error) }
            }
        }
        // The Pearl bar is drawn by the scaffold.
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// Whether the system settings turned this app's notifications off, so price alerts could not show (#76).
enum NotificationPermission {
    static func isOff() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }
}

// MARK: Backup file

extension BackupFileType {
    var contentType: UTType {
        switch self {
        case .json: .json
        case .csv: .commaSeparatedText
        }
    }
}

/// The bytes of a backup, for `fileExporter`.
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: Screen

/// The screen: scaffold and sections. Everything it shows comes from `model` and the parameters, so the screenshot test
/// can draw it with sample data.
struct SettingsScreen: View {
    let model: SettingsViewModel
    var appInfo: AppInfo = .current
    /// At least one language pack is installed (`packs.installed.isNotEmpty`).
    var languagesInstalled = false
    /// The system turned notifications off (`NotificationsOffHint`).
    var notificationsOff = false
    var onOpenLanguages: () -> Void = {}
    var onOpenConsent: () -> Void = {}
    var onOpenContributions: () -> Void = {}
    var onOpenDesignGallery: () -> Void = {}
    var onOpenLicenses: () -> Void = {}
    var onExport: (BackupFileType) -> Void = { _ in }
    var onImport: () -> Void = {}
    /// Debug builds: "Add sample data" (`DebugTools.addSampleData`); off while nothing provides it.
    var onAddSampleData: (() -> Void)? = nil
    /// Debug builds: "Check price alerts now" (`PriceAlertWorker.runNow`); off while nothing provides it.
    var onCheckAlerts: (() -> Void)? = nil
    /// Lays the sections out at full height without a scroll view, for `ImageRenderer`.
    var scrollable = true

    var body: some View {
        TopLevelScaffold(title: String(localized: "nav_settings")) {
            if scrollable {
                PearlScrollView { column }
            } else {
                column.frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: 0) { sections }
            .padding(.horizontal, Spacing.gutter)
            .padding(.bottom, Spacing.xl)
            .settingsColumn()
    }

    @ViewBuilder
    private var sections: some View {
        SettingsSection(String(localized: "settings_languages"), first: true) { languages }
        SettingsSection(String(localized: "settings_prices")) { prices }
        if let alerts = model.alerts {
            SettingsSection(String(localized: "alerts_title")) { alertsList(alerts) }
        }
        SettingsSection(String(localized: "settings_appearance")) {
            // Read-only, so plain text: a row with a value looked like something to tap (#218).
            SettingsHint(String(localized: "settings_theme_follows"))
        }
        SettingsSection(String(localized: "settings_images")) {
            SwitchRow(
                title: String(localized: "settings_prefer_own_photos"),
                hint: String(localized: "settings_prefer_own_photos_hint"),
                checked: model.preferOwnPhotos,
                onCheckedChange: { model.preferOwnPhotos = $0 }
            )
        }
        SettingsSection(String(localized: "contribute_section")) { contribute }
        SettingsSection(String(localized: "settings_backup")) { backup }
        #if DEBUG
        SettingsSection(String(localized: "settings_debug_title")) {
            VStack(alignment: .leading, spacing: 0) {
                TextAction(String(localized: "collections_debug_sample"), enabled: onAddSampleData != nil, alignToText: true) {
                    onAddSampleData?()
                }
                TextAction(String(localized: "settings_debug_design_gallery"), alignToText: true, action: onOpenDesignGallery)
            }
        }
        SettingsSection(String(localized: "settings_debug_pro_title")) {
            SwitchRow(
                title: String(localized: "settings_debug_pro"),
                hint: String(localized: "settings_debug_pro_hint"),
                checked: model.debugPro,
                onCheckedChange: { model.debugPro = $0 }
            )
            TextAction(String(localized: "settings_debug_check_alerts"), enabled: onCheckAlerts != nil, alignToText: true) {
                onCheckAlerts?()
            }
        }
        #endif
        SettingsSection(String(localized: "settings_about")) { about }
    }

    // MARK: Card languages

    /// Android's `LanguagesSection` lists each installed pack with its size, Remove and a progress bar. That needs the
    /// packs service; here the section has what does not: the explanation, the "none installed" notice, the way to the
    /// language picker and the mobile data switch.
    @ViewBuilder
    private var languages: some View {
        SettingsHint(String(localized: "packs_section_hint"))
        if !languagesInstalled {
            StatusNotice(String(localized: "packs_none"), tone: .warning)
        }
        SecondaryButton(String(localized: "packs_add"), icon: .add, action: onOpenLanguages)
            .accessibilityIdentifier("settings.languages")
        // Room between the button and the switch, as between the other settings groups (#218).
        Color.clear.frame(height: Spacing.sm)
        SwitchRow(
            title: String(localized: "packs_mobile_data"),
            // Follows the switch (#221).
            hint: model.packsOnMobileData ? String(localized: "packs_mobile_data_hint_on") : String(localized: "packs_mobile_data_hint"),
            checked: model.packsOnMobileData,
            onCheckedChange: { model.packsOnMobileData = $0 }
        )
    }

    // MARK: Prices

    /// The main price as three stacked options, each naming its currency (#100). Segments cut "Cardmarket, EUR" to
    /// "Cardmarket," at normal text sizes already; rows wrap instead.
    @ViewBuilder
    private var prices: some View {
        Text(String(localized: "settings_main_price"))
            .pearlText(.titleSmall)
            .foregroundStyle(Pearl.onSurface)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(PriceSourcePreference.allCases, id: \.self) { option in
                let label = SettingsLabels.priceOption(option, region: model.regionSource)
                ChoiceRow(label.title, subtitle: label.subtitle, selected: model.priceSource == option) {
                    model.priceSource = option
                }
            }
        }
        SettingsHint(String(localized: "settings_price_hint"))
        HStack(spacing: Spacing.sm) {
            SecondaryButton(String(localized: "settings_price_refresh"), enabled: model.canRefreshPrices) {
                Task { await model.refreshPrices() }
            }
            if model.refreshing { ProgressView().controlSize(.small).tint(Pearl.primary) }
        }
        if let result = model.refreshResult {
            switch result {
            // Announced: the result of the refresh the user just started (#250).
            case let .updated(cards):
                StatusNotice(SettingsLabels.refreshed(cards: cards), announce: true)
            case .failed:
                StatusNotice(String(localized: "settings_price_failed"), tone: .error)
            }
        }
    }

    // MARK: Price alerts (Pro, #76)

    @ViewBuilder
    private func alertsList(_ list: [AlertListItem]) -> some View {
        SettingsHint(list.isEmpty ? String(localized: "alerts_settings_none") : String(localized: "alerts_settings_hint"))
        if !list.isEmpty && notificationsOff {
            Text(String(localized: "alerts_notifications_off"))
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.error)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(list, id: \.alert.uuid) { item in
                SettingsAlertRow(item: item) { model.deleteAlert(uuid: item.alert.uuid) }
            }
        }
    }

    // MARK: Contributions

    @ViewBuilder
    private var contribute: some View {
        // Turning this on only opens the consent screen; contributing starts when the user agrees there.
        SwitchRow(
            title: String(localized: "contribute_toggle"),
            hint: String(localized: "contribute_toggle_hint"),
            checked: model.contributing,
            onCheckedChange: { on in
                if on { onOpenConsent() } else { model.stopContributing() }
            }
        )
        SecondaryButton(String(localized: "contribute_mine"), action: onOpenContributions)
    }

    // MARK: Backup

    @ViewBuilder
    private var backup: some View {
        SettingsHint(String(localized: "settings_backup_hint"))
        FlowLayout {
            SecondaryButton(String(localized: "settings_export_json"), enabled: model.canExport) { onExport(.json) }
            SecondaryButton(String(localized: "settings_export_csv"), enabled: model.canExport) { onExport(.csv) }
            SecondaryButton(String(localized: "settings_import"), enabled: model.canExport, action: onImport)
        }
        if model.backupBusy {
            ProgressView().progressViewStyle(.linear).tint(Pearl.primary)
        }
        if let message = model.backupMessage {
            switch message {
            case let .exported(copies):
                StatusNotice(SettingsLabels.exported(copies), announce: true)
            case let .imported(result):
                StatusNotice(SettingsLabels.imported(result), announce: true)
            case let .failed(reason):
                StatusNotice(SettingsLabels.backupFailed(reason), tone: .error)
            }
        }
    }

    // MARK: About

    @ViewBuilder
    private var about: some View {
        SettingsHint(SettingsLabels.version(appInfo))
        VStack(alignment: .leading, spacing: 0) {
            ExternalLink(
                url: SettingsLinks.privacyPolicy,
                label: String(localized: "settings_privacy_policy"),
                noBrowser: SettingsLabels.noBrowser(.privacyPolicy, SettingsLinks.privacyPolicy),
                alignToText: true
            )
            ExternalLink(
                url: SettingsLinks.imprint,
                label: String(localized: "settings_imprint"),
                noBrowser: SettingsLabels.noBrowser(.imprint, SettingsLinks.imprint),
                alignToText: true
            )
            ExternalLink(
                url: SettingsLinks.sourceCode,
                label: String(localized: "settings_source_code"),
                noBrowser: SettingsLabels.noBrowser(.sourceCode, SettingsLinks.sourceCode),
                alignToText: true
            )
            TextAction(String(localized: "settings_licenses"), alignToText: true, action: onOpenLicenses)
                .accessibilityIdentifier("settings.licenses")
            testerFeedback
        }
        SettingsHint(String(format: String(localized: "settings_disclaimer"), SettingsLabels.appName))
        SettingsHint(String(format: String(localized: "settings_credits"), SettingsLabels.appName))
    }

    /// Opens the tester feedback form (#88), a GitHub issue form with the version and phone filled in, or an e-mail
    /// with the same details. Only the app version, the phone model and the iOS version are sent.
    @ViewBuilder
    private var testerFeedback: some View {
        ExternalLink(
            url: TesterFeedback.url(appVersion: appInfo.versionAndBuild, device: appInfo.device, os: appInfo.os),
            label: String(localized: "settings_feedback"),
            noBrowser: SettingsLabels.noBrowser(.feedback, TesterFeedback.newIssueURL),
            alignToText: true
        )
        SettingsHint(String(localized: "settings_feedback_hint"))
        ExternalLink(
            url: TesterFeedback.mailto(
                appName: SettingsLabels.appName, appVersion: appInfo.versionAndBuild, device: appInfo.device, os: appInfo.os
            ),
            label: String(localized: "settings_feedback_email"),
            noBrowser: SettingsLabels.noBrowser(.feedbackEmail, TesterFeedback.email),
            alignToText: true
        )
    }
}

// MARK: Alert row

/// "Rises to €15.00", the market and printing, whether it already notified, and delete. The card leads
/// (`SettingsAlertRow`).
struct SettingsAlertRow: View {
    let item: AlertListItem
    let onDelete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.title).pearlText(.titleSmall).foregroundStyle(Pearl.onSurface)
                    Text(SettingsLabels.alertRule(item.alert)).pearlText(.bodyMedium).foregroundStyle(Pearl.onSurface)
                    JoinedText(parts: SettingsLabels.alertDetails(item.alert), style: .bodySmall, color: Pearl.onSurfaceVariant)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                PearlIconButton(.close, label: String(localized: "alerts_delete"), action: onDelete)
            }
            .padding(.vertical, 6)
            PearlDivider()
        }
    }
}
