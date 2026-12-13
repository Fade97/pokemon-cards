// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// android `PriceRepository` (data/prices/PriceRepository.kt) on an in-memory database and a scripted API.
final class GRDBPriceRepositoryTests: XCTestCase {
    private var database: AppDatabase!
    private let clock = TestClock()
    private let sleeps = SleepRecorder()

    override func setUp() async throws {
        database = try inMemoryDatabase()
    }

    private func makeRepository(_ api: FakePriceApi, maxAgeSeconds: Int64 = 12 * 3600) -> GRDBPriceRepository {
        GRDBPriceRepository(database: database, api: api, clock: clock.function, maxAgeSeconds: maxAgeSeconds, sleep: sleeps.sleep)
    }

    private func answeringEveryId() -> FakePriceApi {
        let now = clock.function
        return FakePriceApi { _, ids in batch(ids, fetchedAt: now()) }
    }

    // MARK: Refresh

    func testRefreshFetchesUncachedCardsAndCachesThem() async throws {
        let api = answeringEveryId()
        let repository = makeRepository(api)

        let result = await repository.refresh(cardIds: ["sv03.5-025", "sv03.5-006"], force: false)

        XCTAssertEqual(result, .updated(cards: 2))
        XCTAssertEqual(api.calls.count, 1)
        XCTAssertEqual(Set(api.calls[0]), ["sv03.5-025", "sv03.5-006"])
        let cached = try await repository.cached(cardId: "sv03.5-025")
        XCTAssertEqual(cached.map(\.trend), [100])
        let observed = try await first(repository.observe(cardId: "sv03.5-006"))
        XCTAssertEqual(observed.count, 1)
    }

    func testAFreshCacheIsNotAskedAgainAStaleOneIs() async throws {
        let api = answeringEveryId()
        let repository = makeRepository(api)
        _ = await repository.refresh(cardIds: ["sv03.5-025"], force: false)

        clock.advance(seconds: 11 * 3600)
        let fresh = await repository.refresh(cardIds: ["sv03.5-025"], force: false)
        XCTAssertEqual(fresh, .updated(cards: 0))
        XCTAssertEqual(api.calls.count, 1, "11 h old is fresh enough: the backend imports once a night")

        clock.advance(seconds: 2 * 3600)
        let stale = await repository.refresh(cardIds: ["sv03.5-025"], force: false)
        XCTAssertEqual(stale, .updated(cards: 1))
        XCTAssertEqual(api.calls.count, 2, "13 h old is stale")
    }

    func testForceIgnoresTheAgeOfTheCache() async throws {
        let api = answeringEveryId()
        let repository = makeRepository(api)
        _ = await repository.refresh(cardIds: ["sv03.5-025"], force: false)

        let result = await repository.refresh(cardIds: ["sv03.5-025"], force: true)

        XCTAssertEqual(result, .updated(cards: 1))
        XCTAssertEqual(api.calls.count, 2, "the alert check wants tonight's import, not the evening's cache")
    }

    func testAFetchedCardsPricesAreReplacedSoDroppedPrintingsDisappear() async throws {
        let old = clock.now
        try await database.write {
            try CatalogDao($0).upsertPrices([
                cardmarketRow("sv03.5-025", variant: .normal, trend: 100, fetchedAt: old),
                cardmarketRow("sv03.5-025", variant: .reverseHolo, trend: 300, fetchedAt: old),
            ])
        }
        clock.advance(seconds: 24 * 3600)
        let now = clock.function
        let api = FakePriceApi { _, ids in batch(ids, fetchedAt: now(), trend: 120) }
        let repository = makeRepository(api)

        _ = await repository.refresh(cardIds: ["sv03.5-025"], force: false)

        let cached = try await repository.cached(cardId: "sv03.5-025")
        XCTAssertEqual(cached.map(\.variant), [.normal])
        XCTAssertEqual(cached.map(\.trend), [120])
    }

    func testCardsTheBackendDoesNotKnowAreNotAskedAgain() async throws {
        let now = clock.function
        let api = FakePriceApi { _, ids in
            batch(ids.filter { $0 != "sv03.5-180" }, fetchedAt: now(), missing: ids.filter { $0 == "sv03.5-180" })
        }
        let repository = makeRepository(api)

        _ = await repository.refresh(cardIds: ["sv03.5-025", "sv03.5-180"], force: true)
        _ = await repository.refresh(cardIds: ["sv03.5-025", "sv03.5-180"], force: true)

        XCTAssertEqual(api.calls.map { $0.sorted() }, [["sv03.5-025", "sv03.5-180"], ["sv03.5-025"]])
    }

    func testIdsTheBackendRefusesAreSkippedNotSent() async throws {
        let api = answeringEveryId()
        let repository = makeRepository(api)

        let result = await repository.refresh(cardIds: ["sv03.5-025", "has space", "ä-1", String(repeating: "a", count: 41)], force: false)

        XCTAssertEqual(result, .updated(cards: 1))
        XCTAssertEqual(api.calls, [["sv03.5-025"]], "one bad id would make the backend answer 400 for the whole batch")
    }

    func testRequestsMixAtMostTwoSetsEach() async throws {
        let api = answeringEveryId()
        let repository = makeRepository(api)

        let result = await repository.refresh(cardIds: ["a-1", "a-2", "b-1", "c-1", "c-2"], force: false)

        XCTAssertEqual(result, .updated(cards: 5))
        XCTAssertEqual(api.calls.map { Set($0.map(PriceShards.of)).count }, [2, 1])
        XCTAssertEqual(api.calls.flatMap { $0 }.sorted(), ["a-1", "a-2", "b-1", "c-1", "c-2"])
    }

    func testNothingToFetchAsksNobody() async throws {
        let api = answeringEveryId()
        let result = await makeRepository(api).refresh(cardIds: [], force: true)
        XCTAssertEqual(result, .updated(cards: 0))
        XCTAssertTrue(api.calls.isEmpty)
    }

    // MARK: Offline and rate limits

    func testAFailureKeepsTheLastKnownPricesAndSaysHowManyCardsWereUpdated() async throws {
        let old = clock.now.minus(seconds: 48 * 3600)
        try await database.write { try CatalogDao($0).upsertPrices([cardmarketRow("c-1", trend: 777, fetchedAt: old)]) }
        let now = clock.function
        // a- and b- share the first request; c- is the second, and the network is gone by then.
        let api = FakePriceApi { call, ids in
            if call == 0 { return batch(ids, fetchedAt: now()) }
            throw URLError(.notConnectedToInternet)
        }
        let repository = makeRepository(api)

        let result = await repository.refresh(cardIds: ["a-1", "b-1", "c-1"], force: false)

        guard case .failed(let cards, let reason) = result else { return XCTFail("expected a failure, got \(result)") }
        XCTAssertEqual(cards, 2)
        XCTAssertFalse(reason.isEmpty)
        let kept = try await repository.cached(cardId: "c-1")
        XCTAssertEqual(kept.map(\.trend), [777], "offline keeps what the phone knew")
        let fetched = try await repository.cached(cardId: "a-1")
        XCTAssertEqual(fetched.count, 1)
    }

    func testARateLimitWaitsRetryAfterAndTriesAgain() async throws {
        let now = clock.function
        let api = FakePriceApi { call, ids in
            if call == 0 { throw PriceAPIError.rateLimited(retryAfterSeconds: 60) }
            return batch(ids, fetchedAt: now())
        }
        let result = await makeRepository(api).refresh(cardIds: ["sv03.5-025"], force: false)

        XCTAssertEqual(result, .updated(cards: 1))
        XCTAssertEqual(sleeps.milliseconds, [60_000])
        XCTAssertEqual(api.calls.count, 2)
    }

    func testTheWaitIsClampedToBetweenOneAndThreeHundredSeconds() async throws {
        let now = clock.function
        let api = FakePriceApi { call, ids in
            switch call {
            case 0: throw PriceAPIError.rateLimited(retryAfterSeconds: 0)
            case 1: throw PriceAPIError.rateLimited(retryAfterSeconds: 9_999)
            default: return batch(ids, fetchedAt: now())
            }
        }
        let result = await makeRepository(api).refresh(cardIds: ["sv03.5-025"], force: false)

        XCTAssertEqual(result, .updated(cards: 1))
        XCTAssertEqual(sleeps.milliseconds, [1_000, 300_000])
    }

    func testItGivesUpAfterThreeRateLimitedAttempts() async throws {
        let api = FakePriceApi { _, _ in throw PriceAPIError.rateLimited(retryAfterSeconds: 5) }
        let result = await makeRepository(api).refresh(cardIds: ["sv03.5-025"], force: false)

        guard case .failed(let cards, _) = result else { return XCTFail("expected a failure, got \(result)") }
        XCTAssertEqual(cards, 0)
        XCTAssertEqual(api.calls.count, 3)
        XCTAssertEqual(sleeps.milliseconds, [5_000, 5_000])
    }

    func testAnErrorStatusIsAFailureNotAnEmptyUpdate() async throws {
        let api = FakePriceApi { _, _ in throw PriceAPIError.http(status: 503) }
        let result = await makeRepository(api).refresh(cardIds: ["sv03.5-025"], force: false)
        XCTAssertEqual(result, .failed(cards: 0, reason: "Price API answered 503"))
        XCTAssertTrue(sleeps.milliseconds.isEmpty, "only a 429 is waited out")
    }

    // MARK: Mutex

    func testRefreshesNeverOverlap() async throws {
        let now = clock.function
        let api = FakePriceApi(delayMilliseconds: 40) { _, ids in batch(ids, fetchedAt: now()) }
        let repository = makeRepository(api)

        async let first = repository.refresh(cardIds: ["a-1"], force: true)
        async let second = repository.refresh(cardIds: ["b-1"], force: true)
        async let third = repository.refresh(cardIds: ["c-1"], force: true)
        _ = await (first, second, third)

        XCTAssertEqual(api.calls.count, 3)
        XCTAssertEqual(api.log.maxInFlight, 1, "Kotlin Mutex: one refresh at a time, so two screens don't ask for the same cards twice")
    }

    func testAWaitingRefreshSeesWhatTheRunningOneCached() async throws {
        let now = clock.function
        let api = FakePriceApi(delayMilliseconds: 40) { _, ids in batch(ids, fetchedAt: now()) }
        let repository = makeRepository(api)

        async let first = repository.refresh(cardIds: ["a-1"], force: false)
        async let second = repository.refresh(cardIds: ["a-1"], force: false)
        let results = await [first, second]

        XCTAssertEqual(api.calls.count, 1, "the second caller finds the card fresh once the first is done")
        XCTAssertEqual(results.sorted { "\($0)" < "\($1)" }, [.updated(cards: 0), .updated(cards: 1)])
    }

    // MARK: Observing

    func testObserveAllGroupsTheCacheByCard() async throws {
        let now = clock.now
        try await database.write {
            try CatalogDao($0).upsertPrices([
                cardmarketRow("a-1", variant: .normal, fetchedAt: now),
                cardmarketRow("a-1", variant: .reverseHolo, fetchedAt: now),
                cardmarketRow("b-1", fetchedAt: now),
            ])
        }
        let repository = makeRepository(answeringEveryId())

        let all = try await first(repository.observeAll())

        XCTAssertEqual(all["a-1"]?.count, 2)
        XCTAssertEqual(all["b-1"]?.count, 1)
        XCTAssertEqual(Set(all.keys), ["a-1", "b-1"])
    }

    func testObservingSeesARefresh() async throws {
        let repository = makeRepository(answeringEveryId())
        var iterator = repository.observe(cardId: "sv03.5-025").makeAsyncIterator()
        let initial = await iterator.next()
        XCTAssertEqual(initial?.count, 0)

        _ = await repository.refresh(cardIds: ["sv03.5-025"], force: false)

        let updated = await iterator.next()
        XCTAssertEqual(updated?.count, 1)
    }
}
