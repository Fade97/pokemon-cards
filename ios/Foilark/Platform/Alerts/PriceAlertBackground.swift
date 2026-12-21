// SPDX-License-Identifier: GPL-3.0-or-later
import BackgroundTasks
import FoilarkCore
import Foundation
import os

/// The system's daily wake-up for the alert check (WorkManager's periodic work on Android): a `BGAppRefreshTask`
/// requested for after the next 07:00 Berlin slot. The system decides when it really runs (never before
/// `earliestBegin`, often hours later, not at all when the user doesn't use the app); the foreground check
/// (`PriceAlertWorker.runIfDue`) covers the gaps.
protocol AlertBackgroundScheduling: Sendable {
    /// Whether a wake-up is already requested (WorkManager's `ExistingPeriodicWorkPolicy.KEEP`).
    func hasPendingRequest() async -> Bool
    /// Requests a wake-up not before `earliestBegin`, replacing a pending one.
    func submit(earliestBegin: Instant)
    /// No alerts left: no daily wake-up either.
    func cancel()
}

/// `BGTaskScheduler` for the task `de.fabianduerkop.foilark.alerts`.
///
/// Needs in Info.plist: `BGTaskSchedulerPermittedIdentifiers` with the identifier and `UIBackgroundModes` with `fetch`.
/// Without the identifier `register` is skipped (registering an unlisted one throws an Objective-C exception) and
/// `submit` fails quietly, so the foreground check still works.
struct BGAlertScheduler: AlertBackgroundScheduling {
    static let identifier = "de.fabianduerkop.foilark.alerts"
    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "PriceAlerts")
    private static let registered = PriceGuarded<Bool>(false)

    func hasPendingRequest() async -> Bool {
        await BGTaskScheduler.shared.pendingTaskRequests().contains { $0.identifier == Self.identifier }
    }

    func submit(earliestBegin: Instant) {
        // Submitting before the launch handler is registered raises (demo mode and tests never register it).
        guard Self.registered.withValue({ $0 }) else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.identifier)
        request.earliestBeginDate = earliestBegin.date
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Simulator, Background App Refresh off, or the identifier missing from Info.plist.
            Self.log.notice("Could not schedule the alert check: \(String(describing: error), privacy: .public)")
        }
    }

    func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier)
    }

    /// Whether Info.plist lists the identifier.
    static func isPermitted(bundle: Bundle = .main) -> Bool {
        (bundle.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])?.contains(identifier) ?? false
    }

    /// Registers the launch handler. Must run once, before the app finishes launching (the container's `init`
    /// qualifies); a second call and a build without the Info.plist entry do nothing. Returns whether it registered.
    @discardableResult
    static func register(bundle: Bundle = .main, handler: @escaping @Sendable (BGAppRefreshTask) -> Void) -> Bool {
        guard isPermitted(bundle: bundle) else {
            log.notice("BGTaskSchedulerPermittedIdentifiers lacks \(identifier, privacy: .public): the alert check runs in the foreground only")
            return false
        }
        let first = registered.withValue { (done: inout Bool) -> Bool in
            if done { return false }
            done = true
            return true
        }
        guard first else { return false }
        return BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handler(refresh)
        }
    }
}
