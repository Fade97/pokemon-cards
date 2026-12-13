// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import XCTest

@testable import Foilark

/// Fixtures of the price tests: scripted APIs, a recorder for the waits, and the rows the repositories write.

func instant(_ text: String) -> Instant { Instant.parse(text)! }

func cardmarketRow(_ cardId: String, variant: PriceVariant = .normal, trend: Int64? = 100, fetchedAt: Instant) -> CachedPriceEntity {
    CachedPriceEntity(
        cardId: cardId, source: .cardmarket, variant: variant, currency: "EUR", trend: trend, low: nil, avg: nil,
        priceDate: nil, fetchedAt: fetchedAt
    )
}

/// What `PriceApi.fetch` returns when every id has one Cardmarket row.
func batch(_ ids: [String], fetchedAt: Instant, trend: Int64 = 100, missing: [String] = []) -> PriceBatch {
    PriceBatch(prices: Dictionary(uniqueKeysWithValues: ids.map { ($0, [cardmarketRow($0, trend: trend, fetchedAt: fetchedAt)]) }), missing: missing)
}

/// Kotlin's list of calls plus a counter for how many were in flight at once.
final class CallLog<Call: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Call] = []
    private var inFlight = 0
    private(set) var maxInFlight = 0

    var calls: [Call] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    /// Returns the index of this call.
    func begin(_ call: Call) -> Int {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(call)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        return recorded.count - 1
    }

    func end() {
        lock.lock()
        inFlight -= 1
        lock.unlock()
    }
}

/// A `PriceApi` that answers from a closure `(callIndex, ids)` and records its calls.
final class FakePriceApi: PriceApi {
    typealias Handler = @Sendable (_ call: Int, _ ids: [String]) throws -> PriceBatch

    let log = CallLog<[String]>()
    private let handler: Handler
    private let delayNanoseconds: UInt64

    init(delayMilliseconds: UInt64 = 0, _ handler: @escaping Handler) {
        self.handler = handler
        delayNanoseconds = delayMilliseconds * 1_000_000
    }

    var calls: [[String]] { log.calls }

    func fetch(ids: [String]) async throws -> PriceBatch {
        let index = log.begin(ids)
        defer { log.end() }
        if delayNanoseconds > 0 { try await Task.sleep(nanoseconds: delayNanoseconds) }
        return try handler(index, ids)
    }
}

struct HistoryCall: Sendable, Hashable {
    var month: YearMonth
    var sets: [String]
    var token: String
}

/// A `PriceHistoryApi` that answers from a closure `(callIndex, call)` and records its calls.
final class FakePriceHistoryApi: PriceHistoryApi {
    typealias Handler = @Sendable (_ index: Int, _ call: HistoryCall) throws -> [String: HistoryMonth]

    let log = CallLog<HistoryCall>()
    private let handler: Handler

    init(_ handler: @escaping Handler) { self.handler = handler }

    var calls: [HistoryCall] { log.calls }

    func fetchMonth(_ month: YearMonth, sets: [String], token: String) async throws -> [String: HistoryMonth] {
        let call = HistoryCall(month: month, sets: sets, token: token)
        let index = log.begin(call)
        defer { log.end() }
        return try handler(index, call)
    }
}

/// The history rows of one card and month, `points` = (day, amount) with Cardmarket normal prices.
func historyRows(_ cardId: String, month: String, points: [(Int, Int64?)]) -> [PriceHistoryEntity] {
    let ym = YearMonth.parse(month)!
    return [PriceHistoryCodec.entity(
        cardId: cardId, source: .cardmarket, variant: .normal, month: ym,
        points: points.map { (ym.atDay($0.0)!, $0.1) }
    )]
}

/// Entitlements with a fixed answer, for tests of the gate.
struct FixedEntitlements: Entitlements {
    var pro: Bool
    var bearer: String?

    var isPro: AsyncStream<Bool> { AsyncStream { $0.yield(pro); $0.finish() } }
    func isProNow() async -> Bool { pro }
    func token() -> String? { bearer }
}

/// Collects the waits the repositories ask for, instead of sleeping.
final class SleepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var waits: [Int64] = []

    var milliseconds: [Int64] {
        lock.lock()
        defer { lock.unlock() }
        return waits
    }

    private func record(_ ms: Int64) {
        lock.lock()
        waits.append(ms)
        lock.unlock()
    }

    var sleep: @Sendable (Int64) async -> Void {
        { [self] ms in record(ms) }
    }
}
