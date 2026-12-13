// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Review d5a: a task waiting for `AsyncLock`/`SyncLock` leaves with `CancellationError` when it is cancelled, never
/// runs its body afterwards, and the price retry stops on cancellation instead of sleeping and trying again.
final class LockCancellationTests: XCTestCase {
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    func testACancelledAsyncLockWaiterLeavesWithoutRunningItsBody() async throws {
        let lock = AsyncLock()
        let release = AsyncStream<Void>.makeStream()
        let ran = Flag()
        let holder = Task { try await lock.withLock { for await _ in release.stream { break } } }
        try await Task.sleep(nanoseconds: 20_000_000)

        let waiter = Task { try await lock.withLock { ran.set() } }
        try await Task.sleep(nanoseconds: 20_000_000)
        waiter.cancel()

        do {
            try await waiter.value
            XCTFail("a cancelled waiter must not get the lock")
        } catch is CancellationError {}
        XCTAssertFalse(ran.isSet)

        release.continuation.yield()
        release.continuation.finish()
        try await holder.value
        // The lock is free again: the queue lost the cancelled waiter.
        let after = try await lock.withLock { 42 }
        XCTAssertEqual(after, 42)
    }

    func testAnAlreadyCancelledTaskDoesNotTakeAFreeAsyncLock() async {
        let lock = AsyncLock()
        let ran = Flag()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await lock.withLock { ran.set() }
        }
        do {
            try await task.value
            XCTFail("cancelled before acquiring")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertFalse(ran.isSet)
    }

    @MainActor
    func testACancelledSyncLockWaiterLeavesWithoutRunningItsBody() async throws {
        let lock = SyncLock()
        let release = AsyncStream<Void>.makeStream()
        let ran = Flag()
        let holder = Task { @MainActor in try await lock.withLock { for await _ in release.stream { break } } }
        try await Task.sleep(nanoseconds: 20_000_000)

        let waiter = Task { @MainActor in try await lock.withLock { ran.set() } }
        try await Task.sleep(nanoseconds: 20_000_000)
        waiter.cancel()

        do {
            try await waiter.value
            XCTFail("a cancelled waiter must not get the lock")
        } catch is CancellationError {}
        XCTAssertFalse(ran.isSet)

        release.continuation.yield()
        release.continuation.finish()
        try await holder.value
        let after = try await lock.withLock { 7 }
        XCTAssertEqual(after, 7)
    }

    func testThePriceRetryStopsOnCancellationInsteadOfTryingAgain() async {
        let attempts = PriceGuarded(0)
        let task = Task {
            try await PriceHTTP.withRetry(maxAttempts: 3, sleep: { _ in withUnsafeCurrentTask { $0?.cancel() } }) { () async throws -> Int in
                attempts.withValue { $0 += 1 }
                throw PriceAPIError.rateLimited(retryAfterSeconds: 1)
            }
        }
        do {
            _ = try await task.value
            XCTFail("cancelled during the wait")
        } catch {
            XCTAssertTrue(error is CancellationError, "got \(error)")
        }
        XCTAssertEqual(attempts.withValue { $0 }, 1)
    }
}
