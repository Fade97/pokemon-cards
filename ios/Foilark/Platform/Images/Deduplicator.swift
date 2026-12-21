// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Runs one piece of work per key at a time: callers that ask for a key while it is running wait for the same result
/// (request de-duplication). A caller that gives up does not cancel the work the others wait for, so a grid that
/// scrolls past a card does not throw away its half-finished download.
actor Deduplicator<Value: Sendable> {
    private var running: [String: Task<Value, any Error>] = [:]

    /// How many keys are being worked on.
    var inFlight: Int { running.count }

    func value(for key: String, work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        if let task = running[key] { return try await task.value }
        let task = Task<Value, any Error> {
            // The key is released as soon as the work is over, success or not, before any waiter sees the result.
            do {
                let value = try await work()
                self.finish(key)
                return value
            } catch {
                self.finish(key)
                throw error
            }
        }
        running[key] = task
        return try await task.value
    }

    private func finish(_ key: String) { running[key] = nil }
}
