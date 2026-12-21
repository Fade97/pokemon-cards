// SPDX-License-Identifier: GPL-3.0-or-later
import BackgroundTasks
import Foundation
import os

/// Uploads and withdrawals of scan contributions while the app is not open (Android `ContributionWorker` on
/// WorkManager with a network constraint): a `BGProcessingTask` that needs a network and runs
/// `ContributionRepository.processQueue`. The foreground runner (`ContributionQueueRunner`) does the same while the app
/// is open; this covers a queue left behind when the app goes to the background.
///
/// Needs in Info.plist: `BGTaskSchedulerPermittedIdentifiers` with the identifier and `UIBackgroundModes` with
/// `processing`. Without the identifier nothing is registered and `schedule` fails quietly.
enum ContributionBackground {
    static let identifier = "de.fabianduerkop.foilark.contributions"
    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "Contributions")
    private static let registered = PriceGuarded<Bool>(false)

    static func isPermitted(bundle: Bundle = .main) -> Bool {
        (bundle.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])?.contains(identifier) ?? false
    }

    /// Registers the launch handler; once, before the app finishes launching. Returns whether it registered.
    @discardableResult
    static func register(_ repository: ContributionRepository, bundle: Bundle = .main) -> Bool {
        guard isPermitted(bundle: bundle) else { return false }
        let first = registered.withValue { (done: inout Bool) -> Bool in
            if done { return false }
            done = true
            return true
        }
        guard first else { return false }
        return BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            let box = ContributionTaskBox(value: task)
            let work = Task {
                let outcome = (try? await repository.processQueue()) ?? .retry
                // Android retries with backoff: ask for another run after the first backoff step.
                if outcome == .retry {
                    schedule(after: ContributionBackoff.delay(afterAttempts: 1))
                } else {
                    await reconcile(repository)
                }
                box.value.setTaskCompleted(success: outcome != .retry)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    /// Keeps the background request in line with the queue (review d5a): requested while uploads or withdrawals wait,
    /// cancelled once the queue is empty. Runs when work enters the queue, when a run drains it and on foreground.
    static func reconcile(
        _ repository: ContributionRepository,
        request: @Sendable () -> Void = { ContributionBackground.schedule() },
        drop: @Sendable () -> Void = { ContributionBackground.cancel() }
    ) async {
        guard let pending = try? await repository.hasPendingWork() else { return }
        if pending { request() } else { drop() }
    }

    /// Drops a pending request: nothing is queued.
    static func cancel() {
        guard registered.withValue({ $0 }) else { return }
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }

    /// Asks the system for a run with a network, not before `delay` seconds; replaces a pending request.
    static func schedule(after delay: TimeInterval = 0) {
        // Submitting before the launch handler is registered raises.
        guard isPermitted(), registered.withValue({ $0 }) else { return }
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        if delay > 0 { request.earliestBeginDate = Date(timeIntervalSinceNow: delay) }
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Simulator, or Background App Refresh off: the foreground runner still uploads.
            log.notice("Could not schedule contribution uploads: \(String(describing: error), privacy: .public)")
        }
    }
}

/// Carries the system's task into the upload `Task`; only `setTaskCompleted` is called on it, once.
private struct ContributionTaskBox: @unchecked Sendable {
    let value: BGTask
}
