// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import Observation

// Slots for the services Wave B provides. Each feature agent grows its protocol (or swaps in a concrete type) and
// assigns its implementation in `AppContainer.init`; until then a slot is nil and the screens show their stub.

/// Collections, copies, wishlist (Android `data/collections`, `data/db`).
protocol CollectionsService: AnyObject {}
/// Prices, price history and alerts (Android `data/prices`, `data/alerts`).
protocol PricesService: AnyObject {}
/// Language packs (Android `data/packs`); the implementation is `PackManager`.
@MainActor
protocol PacksService: AnyObject {
    /// At least one language pack is on the device (Android `packs.installed.value.isEmpty == false`).
    var hasInstalledPacks: Bool { get }
}
/// Card recognition (Android `recognition/`).
protocol RecognitionService: AnyObject {}
/// Card images and the user's own photos (Android `data/images`).
protocol ImagesService: AnyObject {}
/// Scan contributions (Android `data/contributions`).
protocol ContributionsService: AnyObject {}

/// The app's dependencies, created once in `FoilarkApp` and handed down with `.environment`. Port of the Android
/// `AppContainer` reached through `LocalContext.current.appContainer`.
@MainActor
@Observable
final class AppContainer {
    let settings: AppSettingsStore
    let packPreferences: PackPreferences
    let router: AppRouter

    var collections: (any CollectionsService)? = nil
    var prices: (any PricesService)? = nil
    var packs: (any PacksService)? = nil
    /// Runs the pack syncs in the background and the daily poll (Android `PackSyncWorker`); nil without a packs service.
    var packSync: PackSyncCoordinator? = nil
    var recognition: (any RecognitionService)? = nil
    var images: (any ImagesService)? = nil
    var contributions: (any ContributionsService)? = nil

    /// The language-pack manager when the packs service is the real one (always, outside tests).
    var packManager: PackManager? { packs as? PackManager }

    // MARK: Data layer (`AppBootstrap.install` fills these; nil in a container without data or when the database
    // could not be opened)

    /// The one database of the app (Android `CardIndexDatabase.get`): every repository shares it, so every
    /// observation sees every write.
    var database: AppDatabase? = nil
    /// Why the database could not be opened at launch (review d5a); nil when it is open or the container has none by
    /// design (previews). The screens must show this instead of an empty collection; the file is left untouched.
    var startupError: AppStartupError? = nil
    /// Opens the database again and wires the data layer on success (`AppBootstrap.live` sets it).
    @ObservationIgnored var retryDataLayer: (@MainActor () -> Void)? = nil

    /// "Try again" on the startup error: opens the database again; `startupError` clears once it worked.
    func retryOpeningDatabase() { retryDataLayer?() }
    /// Card metadata from the language packs (Android `AppContainer.catalog`).
    var catalog: (any CatalogSource)? = nil
    /// Writes language packs into the catalog; the pack manager calls it (Android `PackCatalogImporter`).
    var catalogImporter: PackCatalogImporter? = nil
    /// Live-scan hits into All Cards (Android `ScanRepository`).
    var scans: ScanRepository? = nil
    /// The scanning session ledger and its receipt (#163).
    var scanSessions: ScanSessionRepository? = nil
    /// Unsure scans waiting for the user (Android `ReviewQueueRepository`).
    var reviewQueue: ReviewQueueRepository? = nil
    /// Wanted prints (#134).
    var wishlist: WishlistRepository? = nil
    /// The collection scans also go into (Android `AppContainer.scanTarget`).
    var scanTarget: ScanTargetChoice? = nil
    /// Set milestones (#169): what was celebrated lives in the settings, the progress comes from the copies.
    var milestones: SetMilestones? = nil
    /// Pro price alerts on the device (Android `RoomPriceAlertStore`); the alert repository (prices task) wraps it.
    var priceAlertStore: GRDBPriceAlertStore? = nil
    /// Decodes and memory-caches card images and own photos for every screen (Android: Coil's singleton loader).
    var imageLoader: CardImageLoader? = nil
    /// Makes the Scan screen's frame source: the camera, or stills for demo, lab, screenshots and the simulator.
    @ObservationIgnored var makeFrameSource: @MainActor (FrameSourceFactory.Mode, [URL]) -> any FrameSource = {
        FrameSourceFactory.make(mode: $0, stillImageURLs: $1)
    }

    /// The Scan screen's session (view model, frame source), kept while the user moves between destinations.
    let scanSessionKeeper = ScanSessionKeeper()

    /// Overrides the language packs the Scan screen loads recognition from (demo mode's scripted engine); nil uses
    /// the pack manager.
    @ObservationIgnored var scanPacks: (any ScanPackSource)? = nil

    /// The collections service as its concrete type, for calls beyond `CollectionStore`.
    var collectionRepository: CollectionRepository? { collections as? CollectionRepository }
    /// The images service as its concrete type (`ImageCache`).
    var imageService: CardImageService? { images as? CardImageService }
    /// The contribution queue behind the contributions service.
    var contributionRepository: ContributionRepository? { (contributions as? ContributionService)?.repository }
    /// The prices service as its concrete type: current prices, history, alerts and Pro.
    var pricesHub: PricesHub? { prices as? PricesHub }
    /// Cached current prices (Android `AppContainer.prices`).
    var priceRepository: GRDBPriceRepository? { pricesHub?.prices }
    /// The Pro price history cache (Android `AppContainer.priceHistory`).
    var priceHistory: GRDBPriceHistoryRepository? { pricesHub?.history }
    /// Price alerts with their schedule and notifications (Android `AppContainer.priceAlerts`).
    var priceAlerts: PriceAlerts? { pricesHub?.alerts }
    /// Whether the user has Pro (Android `AppContainer.entitlements`).
    var entitlements: (any Entitlements)? { pricesHub?.entitlements }

    /// The market whose price leads (Android `primaryPriceSource`), now.
    var mainPriceSource: PriceSource { MainPriceSource.current(settings: settings) }

    /// The market whose price leads, now and after every change of the setting.
    func observeMainPriceSource() -> AsyncStream<PriceSource> { MainPriceSource.observe(settings: settings) }

    /// On every `scenePhase == .active`: the alerts' schedule and a missed daily check, the pack poll iOS didn't run in
    /// the background, and the contribution queue's background request.
    func appDidBecomeActive() {
        packSync?.appDidBecomeActive()
        if let contributions = contributionRepository { Task { await ContributionBackground.reconcile(contributions) } }
        guard let alerts = priceAlerts else { return }
        Task { await alerts.appDidBecomeActive() }
    }

    /// The first-run language picker shows instead of the tabs (#39). Decided once at start, as Android's
    /// `rememberSaveable` does: answered once, Settings changes the languages later.
    private(set) var isPickingLanguages: Bool

    init(
        defaults: UserDefaults = .standard,
        router: AppRouter? = nil,
        packs: (any PacksService)? = nil,
        settings: AppSettingsStore? = nil,
        packPreferences: PackPreferences? = nil
    ) {
        let settings = settings ?? AppSettingsStore(defaults: defaults)
        let packPreferences = packPreferences ?? PackPreferences(defaults: defaults)
        self.settings = settings
        self.packPreferences = packPreferences
        self.router = router ?? AppRouter()
        self.packs = packs
        isPickingLanguages = FirstRunGate.needsLanguagePicker(
            pickerDone: packPreferences.pickerDone,
            wanted: packPreferences.wanted,
            anyPackInstalled: FirstRunGate.anyPackInstalled(packs: packs, stub: settings.languagePackInstalledStub)
        )
    }

    /// The "Use mobile data for language packs" switch (#137): stores it and moves waiting pack work to the new rule
    /// (Android `AppContainer.setPacksOnMobileData`).
    func setPacksOnMobileData(_ value: Bool) async {
        settings.packsOnMobileData = value
        await packSync?.applyNetworkSetting()
    }

    /// The picker was answered, with a choice or "Not now" (`LanguagesViewModel`: `packs.pickerDone = true`).
    func finishLanguagePicker() {
        packPreferences.pickerDone = true
        isPickingLanguages = false
    }
}

/// The database failed to open at launch: the collection is unreadable, not empty. `message` is for the log and a
/// support report, not a user-facing text.
struct AppStartupError: Equatable, Sendable {
    let message: String
}

/// When the app opens the language picker before anything else (`CardIndexApp.kt`, #39).
enum FirstRunGate {
    /// Android: `!packs.pickerDone && packs.wanted.isEmpty() && packs.installed.value.isEmpty`.
    static func needsLanguagePicker(pickerDone: Bool, wanted: Set<String>, anyPackInstalled: Bool) -> Bool {
        !pickerDone && wanted.isEmpty && !anyPackInstalled
    }

    /// The packs service decides. Only without one (previews, tests) does the "language pack installed" stub flag
    /// stand in, and only in debug builds.
    @MainActor
    static func anyPackInstalled(packs: (any PacksService)?, stub: Bool) -> Bool {
        if let packs { return packs.hasInstalledPacks }
        #if DEBUG
        return stub
        #else
        return false
        #endif
    }
}
