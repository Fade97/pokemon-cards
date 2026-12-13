// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import os

/// Wires the data layer into the `AppContainer`: the database, the catalog and its pack importer, the repositories,
/// card images and scan contributions. Port of the Room/HTTP half of android `data/AppContainer.kt`; the packs half
/// is `AppContainer.live(defaults:importer:)` (`PackServices.swift`), which this builds on.
@MainActor
enum AppBootstrap {
    /// The backend (Android `BuildConfig.API_BASE_URL`): prices, language packs and contributions.
    static let apiBaseURL = URL(string: PackHttp.defaultBaseURL)!

    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "AppBootstrap")

    /// The container the app runs with. Opens `cardindex.db` in Application Support; the packs service imports into
    /// its catalog. If the database can't be opened the app still starts (packs, settings, images), the error is
    /// logged and kept in `AppContainer.startupError` with a retry (review d5a), and the data services stay nil, so
    /// nothing writes into a throwaway database. The file is left alone, never deleted or recreated.
    static func live(defaults: UserDefaults = .standard) -> AppContainer {
        let importer = DeferredPackCatalogImporter()
        let container = AppContainer.live(defaults: defaults, importer: importer)
        let files = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory
        let images = CardImageService.makeDefault()
        let uploader = HTTPContributionUploader(baseURL: apiBaseURL)
        let connect = { @MainActor [weak container] (launching: Bool) in
            guard let container else { return }
            Self.connect(
                container, open: { try AppDatabase.open() }, importer: importer, defaults: defaults, filesDirectory: files,
                images: images, uploader: uploader, launching: launching
            )
        }
        container.retryDataLayer = { connect(false) }
        connect(true)
        return container
    }

    /// Opens the database and wires everything on it into `container`; on failure records `startupError` and keeps
    /// only the images. `launching` registers the background launch handlers, which iOS accepts only while the app
    /// launches; a later retry leaves them to the next start. Returns whether the database opened.
    @discardableResult
    static func connect(
        _ container: AppContainer,
        open: () throws -> AppDatabase,
        importer: DeferredPackCatalogImporter,
        defaults: UserDefaults,
        filesDirectory: URL,
        images: CardImageService,
        uploader: any ContributionUploader,
        launching: Bool
    ) -> Bool {
        guard container.database == nil else { return true }
        let database: AppDatabase
        do {
            database = try open()
        } catch {
            log.error("the database could not be opened: \(String(describing: error), privacy: .public)")
            container.startupError = AppStartupError(message: String(describing: error))
            if container.images == nil {
                install(
                    into: container, database: nil, importer: nil, defaults: defaults, filesDirectory: filesDirectory,
                    images: images, uploader: uploader
                )
            }
            return false
        }
        container.startupError = nil
        let catalogImporter = PackCatalogImporter(database: database, preferredLanguages: { PackCatalogImporter.phoneLanguages() })
        importer.connect(catalogImporter)
        install(
            into: container, database: database, importer: catalogImporter, defaults: defaults, filesDirectory: filesDirectory,
            images: images, uploader: uploader
        )
        // Scan contributions (#14): uploads and withdrawals also while the app is in the background. The request follows
        // the queue: made when work enters it (`requestRun`), dropped when a run drains it.
        if let contributions = container.contributionRepository {
            if launching { ContributionBackground.register(contributions) }
            Task { await ContributionBackground.reconcile(contributions) }
        }
        // Price alerts (#76): the daily check's launch handler (before launching ends) and notification taps that open
        // `foilark://card/{cardId}/{language}`.
        if let alerts = container.priceAlerts {
            if launching { alerts.registerBackgroundTask() }
            let router = container.router
            alerts.installNotificationDelegate { url in Task { @MainActor in router.handle(url: url) } }
        }
        // Packs installed while the database was closed reach the catalog now.
        if !launching, let packs = container.packManager { Task { try? await packs.fillCatalogFromInstalled() } }
        return true
    }

    /// A container on an empty in-memory database (GRDB `DatabaseQueue`) with files in a temporary directory, for
    /// previews and tests. No packs service, no network until something asks for an image or contributes.
    static func inMemory(
        defaults: UserDefaults,
        filesDirectory: URL? = nil,
        clock: @escaping @Sendable () -> Instant = { Instant.now() }
    ) throws -> AppContainer {
        let database = try AppDatabase.inMemory()
        let files = filesDirectory
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("foilark-\(UUID().uuidString)", isDirectory: true)
        let container = AppContainer(defaults: defaults)
        let images = CardImageService(
            disk: DiskImageCache(directory: files.appendingPathComponent("card_images", isDirectory: true)),
            scans: ScanImageStore(directory: files.appendingPathComponent("scans", isDirectory: true))
        )
        install(
            into: container, database: database,
            importer: PackCatalogImporter(database: database, preferredLanguages: { PackCatalogImporter.phoneLanguages() }),
            defaults: defaults, filesDirectory: files, images: images, uploader: HTTPContributionUploader(baseURL: apiBaseURL),
            clock: clock
        )
        return container
    }

    /// Fills every data slot of `container` that has an implementation. Without a database only the images are set.
    static func install(
        into container: AppContainer,
        database: AppDatabase?,
        importer: PackCatalogImporter?,
        defaults: UserDefaults,
        filesDirectory: URL,
        images: CardImageService,
        uploader: any ContributionUploader,
        entitlements: (any Entitlements)? = nil,
        priceApi: (any PriceApi)? = nil,
        historyApi: (any PriceHistoryApi)? = nil,
        clock: @escaping @Sendable () -> Instant = { Instant.now() }
    ) {
        container.images = images
        container.imageLoader = CardImageLoader(service: images)
        guard let database else { return }

        let scanTarget = ScanTargetChoice(database: database, settings: container.settings)
        let reviewQueue = ReviewQueueRepository(
            database: database, filesDir: filesDirectory, scanTarget: ReviewScanTarget(scanTarget), clock: clock
        )
        let collections = CollectionRepository(database: database, images: images, review: reviewQueue, clock: clock)
        container.database = database
        container.catalog = DatabaseCatalogSource(database: database)
        container.catalogImporter = importer
        container.collections = collections
        container.scans = ScanRepository(database: database, clock: clock)
        container.scanSessions = ScanSessionRepository(database: database)
        container.reviewQueue = reviewQueue
        container.wishlist = WishlistRepository(database: database, clock: clock)
        container.scanTarget = scanTarget
        let alertStore = GRDBPriceAlertStore(database: database)
        container.priceAlertStore = alertStore

        // Prices, history, alerts and Pro (b5), on the deployed price API.
        let entitlements = entitlements ?? ProEntitlements.makeDefault(settings: container.settings)
        // Demo mode passes offline APIs; the app talks to the deployed backend.
        let prices = priceApi.map { GRDBPriceRepository(database: database, api: $0) }
            ?? GRDBPriceRepository.makeDefault(database: database, settings: container.settings)
        let history = historyApi.map { GRDBPriceHistoryRepository(database: database, api: $0, entitlements: entitlements) }
            ?? GRDBPriceHistoryRepository.makeDefault(database: database, settings: container.settings, entitlements: entitlements)
        container.prices = PricesHub(
            prices: prices,
            history: history,
            alerts: PriceAlerts.makeDefault(database: database, settings: container.settings, prices: prices, entitlements: entitlements),
            alertStore: alertStore,
            entitlements: entitlements
        )

        let stored = StoredSettings(defaults: defaults)
        container.milestones = SetMilestones(
            celebrated: stored.celebratedMilestones,
            seeded: stored.milestonesSeeded,
            allCopies: { try await collections.allCopies() },
            copiesInSet: { try await collections.copiesInSet($0) }
        )

        let runner = ContributionQueueRunner(onIdle: { await ContributionBackground.reconcile($0) })
        let contributions = ContributionRepository(
            store: GRDBContributionStore(database: database),
            filesDir: filesDirectory,
            api: uploader,
            // Only while the consent the user accepted is the text this app shows: a newer text needs a new consent.
            acceptedConsent: { stored.acceptedContributionConsent },
            // In-process now, and a background request in case the app leaves before the queue is through.
            requestRun: {
                runner.request()
                ContributionBackground.schedule()
            },
            collectsNotCards: isDebugBuild,
            clock: clock
        )
        container.contributions = ContributionService(repository: contributions)
        runner.attach(contributions)
    }

    static var isDebugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }
}

extension CardImageService: ImagesService {}

/// Settings the data layer reads off the main actor, straight from `UserDefaults` under the `AppSettingsStore` keys.
/// `AppSettingsStore` is main-actor state for the screens; the milestone decisions and the upload queue run elsewhere.
/// The celebrated milestones are written only here, so the store's copy is the value at launch.
struct StoredSettings: @unchecked Sendable {
    let defaults: UserDefaults

    /// `AppSettings.contributionConsent?.takeIf { it == ContributionConsent.VERSION }`.
    var acceptedContributionConsent: String? {
        let accepted = defaults.string(forKey: AppSettingsStore.Keys.contributionConsent)
        return accepted == ContributionConsent.version ? accepted : nil
    }

    var celebratedMilestones: SetMilestones.Store<Set<String>> {
        SetMilestones.Store(
            get: { Set(self.defaults.stringArray(forKey: AppSettingsStore.Keys.celebratedMilestones) ?? []) },
            set: { self.defaults.set($0.sorted(), forKey: AppSettingsStore.Keys.celebratedMilestones) }
        )
    }

    var milestonesSeeded: SetMilestones.Store<Bool> {
        SetMilestones.Store(
            get: { self.defaults.bool(forKey: AppSettingsStore.Keys.milestonesSeeded) },
            set: { self.defaults.set($0, forKey: AppSettingsStore.Keys.milestonesSeeded) }
        )
    }
}

/// Runs the contribution queue while the app is open (Android `ContributionWorker` on WorkManager): one run at a
/// time, a request during a run runs it again afterwards, and `QueueOutcome.retry` (or an error) waits
/// `ContributionBackoff` before the next attempt. In the background `ContributionBackground` runs the same queue.
final class ContributionQueueRunner: Sendable {
    private let state: State
    private let sleep: @Sendable (TimeInterval) async -> Void

    /// - Parameter onIdle: after a run left nothing to retry: `ContributionBackground.reconcile` in the app.
    init(
        sleep: @escaping @Sendable (TimeInterval) async -> Void = { seconds in
            try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
        },
        onIdle: @escaping @Sendable (ContributionRepository) async -> Void = { _ in }
    ) {
        self.sleep = sleep
        state = State(onIdle: onIdle)
    }

    /// The queue to run; a request before this is kept and runs once it is attached.
    func attach(_ repository: ContributionRepository) {
        Task { await state.attach(repository, sleep: sleep) }
    }

    func request() {
        Task { await state.request(sleep: sleep) }
    }

    private actor State {
        private var repository: ContributionRepository?
        private var running = false
        private var again = false
        private let onIdle: @Sendable (ContributionRepository) async -> Void

        init(onIdle: @escaping @Sendable (ContributionRepository) async -> Void) { self.onIdle = onIdle }

        func attach(_ repository: ContributionRepository, sleep: @escaping @Sendable (TimeInterval) async -> Void) {
            self.repository = repository
            // Work queued in an earlier launch waits for this run.
            request(sleep: sleep)
        }

        func request(sleep: @escaping @Sendable (TimeInterval) async -> Void) {
            again = true
            guard !running, let repository else { return }
            running = true
            Task { await loop(repository, sleep: sleep) }
        }

        private func loop(_ repository: ContributionRepository, sleep: @Sendable (TimeInterval) async -> Void) async {
            var failures = 0
            while again {
                again = false
                let outcome = (try? await repository.processQueue()) ?? .retry
                if outcome == .retry {
                    failures += 1
                    await sleep(ContributionBackoff.delay(afterAttempts: failures))
                    again = true
                } else {
                    failures = 0
                }
            }
            running = false
            await onIdle(repository)
        }
    }
}
