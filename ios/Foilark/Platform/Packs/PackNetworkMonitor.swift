// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Network

/// The network rule for language packs (Android `PackSyncWorker.networkType`, #137): an unmetered network unless the
/// user allowed mobile data. iOS names a metered network `isExpensive` (cellular, personal hotspot) and a network the
/// user limited `isConstrained` (Low Data Mode).
enum PackNetworkRule {
    /// `NetworkType.CONNECTED` with mobile data allowed, `UNMETERED` without.
    static func allows(satisfied: Bool, expensive: Bool, constrained: Bool, mobileData: Bool) -> Bool {
        guard satisfied else { return false }
        return mobileData || (!expensive && !constrained)
    }
}

/// Whether a sync may use the network now, and a way to wait until it may.
protocol PackNetworkGate: Sendable {
    func isAllowed(mobileData: Bool) -> Bool

    /// Returns when the rule allows the network; throws `CancellationError` when the task is cancelled first.
    func waitUntilAllowed(mobileData: @escaping @Sendable () -> Bool) async throws
}

/// Watches the network path so a sync can wait for a network the rule allows and start when one comes.
final class PackNetworkMonitor: PackNetworkGate, @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "de.fabianduerkop.foilark.pack-network")
    private let lock = NSLock()
    private var path: NWPath?
    private var waiters: [UUID: AsyncStream<Void>.Continuation] = [:]

    init() {
        monitor.pathUpdateHandler = { [weak self] path in self?.update(path) }
        monitor.start(queue: queue)
    }

    deinit { monitor.cancel() }

    /// Unknown until the first path arrives: then the request itself decides.
    func isAllowed(mobileData: Bool) -> Bool {
        lock.lock()
        let current = path
        lock.unlock()
        guard let current else { return true }
        return PackNetworkRule.allows(
            satisfied: current.status == .satisfied, expensive: current.isExpensive,
            constrained: current.isConstrained, mobileData: mobileData
        )
    }

    func waitUntilAllowed(mobileData: @escaping @Sendable () -> Bool) async throws {
        if isAllowed(mobileData: mobileData()) { return }
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let id = UUID()
        register(id, continuation)
        defer { unregister(id, continuation) }
        // A path may have changed between the first check and the registration.
        if isAllowed(mobileData: mobileData()) { return }
        for await _ in stream {
            if isAllowed(mobileData: mobileData()) { return }
        }
        try Task.checkCancellation()
    }

    private func register(_ id: UUID, _ continuation: AsyncStream<Void>.Continuation) {
        lock.lock()
        waiters[id] = continuation
        lock.unlock()
    }

    private func unregister(_ id: UUID, _ continuation: AsyncStream<Void>.Continuation) {
        lock.lock()
        waiters[id] = nil
        lock.unlock()
        continuation.finish()
    }

    private func update(_ path: NWPath) {
        lock.lock()
        self.path = path
        let current = Array(waiters.values)
        lock.unlock()
        for waiter in current { waiter.yield() }
    }
}
