// SPDX-License-Identifier: GPL-3.0-or-later
import BackgroundTasks
import FoilarkCore
import Foundation
import UserNotifications

private struct UncheckedSendable<Value>: @unchecked Sendable {
    let value: Value
}

/// The price-alert machinery the container owns (#76, ADR 0013): the repository the screens use, the check, its daily
/// schedule and the notifications. Android spreads this over `PriceAlertRepository`, `PriceAlertWorker` and
/// `PriceAlertNotifications`; this is the one object `AppContainer` holds.
///
/// Wiring (`AppContainer.init`, main actor):
///
///     let alerts = PriceAlerts.makeDefault(database: db, settings: settings, prices: prices, entitlements: entitlements)
///     alerts.registerBackgroundTask()                      // before the app finishes launching
///     alerts.installNotificationDelegate { url in Task { @MainActor in router.handle(url: url) } }
///
/// and on every `scenePhase == .active`: `Task { await alerts.appDidBecomeActive() }`.
final class PriceAlerts: Sendable {
    let repository: PriceAlertRepository
    let worker: PriceAlertWorker
    private let scheduler: any AlertBackgroundScheduling
    private let notifier: any AlertNotifying
    private let clock: @Sendable () -> Instant
    private let delegate = PriceGuarded<PriceAlertNotificationDelegate?>(nil)

    init(
        store: any PriceAlertStore, scheduler: any AlertBackgroundScheduling, notifier: any AlertNotifying, worker: PriceAlertWorker,
        clock: @escaping @Sendable () -> Instant = { Instant.now() }
    ) {
        self.worker = worker
        self.scheduler = scheduler
        self.notifier = notifier
        self.clock = clock
        // The closures reach the scheduler, not `self`, which isn't complete yet.
        repository = PriceAlertRepository(
            store: store,
            schedule: { await PriceAlerts.scheduleDaily(scheduler, clock: clock) },
            unschedule: { scheduler.cancel() },
            onFirstAlert: { _ = await notifier.requestPermissionIfNeeded() },
            clock: clock
        )
    }

    /// The app's alerts on the database, the deployed price API and the real system services. `settings` is unused
    /// today: the check follows the Pro entitlement, not a setting.
    static func makeDefault(
        database: AppDatabase, settings: AppSettingsStore? = nil, prices: any PriceRepository, entitlements: any Entitlements
    ) -> PriceAlerts {
        let store = GRDBPriceAlertStore(database: database)
        let notifier = UserNotificationAlertNotifier(database: database)
        let current = CachedCurrentPrices(prices: prices, database: database)
        let outbox = FilePendingAlertNotifications.makeDefault()
        let checker = PriceAlertChecker(store: store, prices: { await current.fetch(cardIds: $0) }, outbox: outbox)
        let worker = PriceAlertWorker(
            entitlements: entitlements, notifier: notifier, checker: checker, state: UserDefaultsPriceAlertCheckState(), outbox: outbox
        )
        return PriceAlerts(store: store, scheduler: BGAlertScheduler(), notifier: notifier, worker: worker)
    }

    // MARK: Schedule

    /// The daily check from the next 07:00 Berlin slot. Keeps a request that is pending, so calling it on every start
    /// or new alert doesn't move the time (`ExistingPeriodicWorkPolicy.KEEP`).
    static func scheduleDaily(_ scheduler: any AlertBackgroundScheduling, clock: @Sendable () -> Instant) async {
        if await scheduler.hasPendingRequest() { return }
        scheduler.submit(earliestBegin: PriceAlertSlots.next(after: clock()))
    }

    /// Registers the system's launch handler for `BGAlertScheduler.identifier`. Call once while the app launches. Does
    /// nothing when Info.plist doesn't permit the identifier; the foreground check works regardless.
    @discardableResult
    func registerBackgroundTask() -> Bool {
        BGAlertScheduler.register { [self] task in handleBackground(task) }
    }

    private func handleBackground(_ task: BGAppRefreshTask) {
        let box = UncheckedSendable(value: task)
        let work = Task { [self] in
            // The next day's wake-up first, so a crash or an expiry doesn't end the schedule.
            await Self.scheduleDaily(scheduler, clock: clock)
            let outcome = await worker.run()
            await apply(outcome)
            box.value.setTaskCompleted(success: outcome.succeeded)
        }
        task.expirationHandler = { work.cancel() }
    }

    /// On every foreground: keeps the schedule in line with the alerts (also after a restore or an update) and checks
    /// when the latest 07:00 slot has passed without a check.
    func appDidBecomeActive() async {
        try? await repository.syncSchedule()
        await apply(await worker.runIfDue())
    }

    /// The one place a run's outcome reaches the schedule, for the background task and the foreground check alike: a
    /// retry asks for a wake-up after its back-off (it replaces the daily request, which the retried run re-adds), and
    /// a run that left no alerts drops the wake-up.
    func apply(_ outcome: PriceAlertRunOutcome) async {
        if case .retry(let seconds) = outcome {
            scheduler.submit(earliestBegin: clock().plus(seconds: seconds))
            return
        }
        try? await repository.syncSchedule()
    }

    /// After a backup restore brought alerts in: keep the daily check in line with them and, when armed alerts arrived
    /// and the system hasn't asked yet, ask for the notification permission (the moment a first alert would ask).
    /// Hook for the Settings restore (`SettingsServices`), which calls it after a successful import.
    func alertsImported() async {
        try? await repository.syncSchedule()
        if (try? await repository.hasArmedAlerts()) == true { _ = await notifier.requestPermissionIfNeeded() }
    }

    /// Debug builds: one check now, to try alerts without waiting for the morning (Android `runNow`).
    func runNow() async -> PriceAlertRunOutcome { await worker.run() }

    // MARK: Notifications

    /// Whether notifications can show (the "Notifications are off" hint on the alerts screen).
    func notificationsPermitted() async -> Bool { await notifier.permitted() }

    /// Makes tapping an alert notification open `foilark://card/{cardId}/{language}` through `openURL`.
    @MainActor
    func installNotificationDelegate(openURL: @escaping @Sendable (URL) -> Void) {
        let installed = PriceAlertNotificationDelegate(openURL: openURL)
        delegate.withValue { $0 = installed } // the center holds its delegate weakly
        UNUserNotificationCenter.current().delegate = installed
    }
}
