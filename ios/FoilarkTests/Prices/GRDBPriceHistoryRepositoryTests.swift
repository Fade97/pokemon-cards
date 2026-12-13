// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// android `PriceHistoryRepository` (data/prices/PriceHistoryRepository.kt) on an in-memory database, a scripted API
/// and the Pro gate (`Entitlements`).
final class GRDBPriceHistoryRepositoryTests: XCTestCase {
    private var database: AppDatabase!
    private let clock = TestClock() // 2026-11-17T10:00:00Z
    private let sleeps = SleepRecorder()

    override func setUp() async throws {
        database = try inMemoryDatabase()
        try await database.seedCatalog()
    }

    private func makeRepository(
        _ api: FakePriceHistoryApi, entitlements: any Entitlements = FixedEntitlements(pro: true, bearer: "tester-token")
    ) -> GRDBPriceHistoryRepository {
        GRDBPriceHistoryRepository(
            database: database, api: api, entitlements: entitlements, clock: clock.function, sleep: sleeps.sleep
        )
    }

    /// Every requested set answers with one price on day 1 for each card the call names; the test says which cards.
    private func answering(cards: [String], amount: Int64 = 150) -> FakePriceHistoryApi {
        FakePriceHistoryApi { _, call in
            var out: [String: HistoryMonth] = [:]
            for set in call.sets {
                let mine = cards.filter { PriceShards.of($0) == set }
                out[set] = HistoryMonth(cards: Dictionary(uniqueKeysWithValues: mine.map {
                    ($0, historyRows($0, month: call.month.description, points: [(1, amount)]))
                }))
            }
            return out
        }
    }

    private func date(_ text: String) -> LocalDate { LocalDate.parse(text)! }

    // MARK: The Pro gate

    func testWithoutATokenNothingIsAskedAndTheAnswerIsNotPro() async throws {
        let api = answering(cards: ["sv03.5-025"])
        let repository = makeRepository(api, entitlements: NoEntitlements())

        let result = await repository.refresh(cardIds: ["sv03.5-025"], from: date("2026-11-01"))

        XCTAssertEqual(result, .notPro)
        XCTAssertTrue(api.calls.isEmpty, "release builds are never Pro: the backend isn't even asked")
        let stored = try await database.read { try PriceHistoryDao($0).allHistory(fromMonth: "2000-01") }
        XCTAssertTrue(stored.isEmpty)
    }

    func testTheTokenGoesWithEveryRequest() async throws {
        let api = answering(cards: ["sv03.5-025"])
        _ = await makeRepository(api).refresh(cardIds: ["sv03.5-025"], from: date("2026-10-01"))
        XCTAssertEqual(api.calls.map(\.token), ["tester-token", "tester-token"])
    }

    func testABackendRefusalStopsEverythingAndMeansNotPro() async throws {
        let api = FakePriceHistoryApi { _, _ in throw PriceAPIError.proRequired(status: 403) }

        let result = await makeRepository(api).refresh(cardIds: ["sv03.5-025"], from: date("2026-09-01"))

        XCTAssertEqual(result, .notPro)
        XCTAssertEqual(api.calls.count, 1, "retrying doesn't help: the first refusal ends the refresh")
        XCTAssertTrue(sleeps.milliseconds.isEmpty)
    }

    func testTodayIsTheUtcDate() {
        let repository = makeRepository(answering(cards: []))
        XCTAssertEqual(repository.today(), date("2026-11-17"))
        clock.advance(seconds: 14 * 3600) // 00:00 UTC on the 18th is the 18th everywhere in this repository
        XCTAssertEqual(repository.today(), date("2026-11-18"))
    }

    // MARK: Fetching

    func testItFetchesEveryMonthOfTheRangeAndStoresThePerCardRows() async throws {
        let api = answering(cards: ["sv03.5-025", "sv03.5-006"])
        let repository = makeRepository(api)

        let result = await repository.refresh(cardIds: ["sv03.5-025", "sv03.5-006"], from: date("2026-09-20"))

        XCTAssertEqual(result, .updated(cards: 6), "two cards in each of September, October and November")
        XCTAssertEqual(api.calls.map(\.month.description), ["2026-09", "2026-10", "2026-11"])
        XCTAssertEqual(api.calls.map(\.sets), [["sv03.5"], ["sv03.5"], ["sv03.5"]], "one request per month for all of a set's cards")
        let rows = try await first(repository.observeCard(cardId: "sv03.5-025", from: date("2026-09-20")))
        XCTAssertEqual(rows.map(\.month).sorted(), ["2026-09", "2026-10", "2026-11"])
        let all = try await first(repository.observeAll(from: date("2026-11-01")))
        XCTAssertEqual(Set(all.keys), ["sv03.5-025", "sv03.5-006"])
        XCTAssertEqual(all["sv03.5-006"]?.map(\.month), ["2026-11"], "observation starts at the month of `from`")
    }

    func testOnlyCardsTheBackendCanKnowAreAsked() async throws {
        let api = answering(cards: ["sv03.5-025"])
        _ = await makeRepository(api).refresh(cardIds: ["sv03.5-025", "no good"], from: date("2026-11-01"))
        XCTAssertEqual(api.calls.count, 1)
        let stored = try await database.read { try PriceHistoryDao($0).fetchesSince("2026-11") }
        XCTAssertEqual(stored.map(\.cardId), ["sv03.5-025"])
    }

    func testNoCardsOrNoValidCardsIsAnEmptyUpdate() async throws {
        let api = answering(cards: [])
        let repository = makeRepository(api)
        let none = await repository.refresh(cardIds: [], from: date("2026-11-01"))
        let invalid = await repository.refresh(cardIds: ["no good"], from: date("2026-11-01"))
        XCTAssertEqual(none, .updated(cards: 0))
        XCTAssertEqual(invalid, .updated(cards: 0))
        XCTAssertTrue(api.calls.isEmpty)
    }

    func testAFromAfterTodayAsksForNothing() async throws {
        let api = answering(cards: ["sv03.5-025"])
        let result = await makeRepository(api).refresh(cardIds: ["sv03.5-025"], from: date("2027-01-01"))
        XCTAssertEqual(result, .updated(cards: 0))
        XCTAssertTrue(api.calls.isEmpty)
    }

    func testAtMostTwentySetsPerRequest() async throws {
        let cards = (0..<25).map { "set\($0)-001" }
        let api = answering(cards: cards)

        let result = await makeRepository(api).refresh(cardIds: Set(cards), from: date("2026-11-01"))

        XCTAssertEqual(result, .updated(cards: 25))
        XCTAssertEqual(api.calls.map(\.sets.count), [20, 5])
        XCTAssertEqual(Set(api.calls.flatMap(\.sets)).count, 25)
    }

    func testACardTheFileDoesntHaveIsStoredEmptyAndNotAskedAgain() async throws {
        let api = answering(cards: []) // every set answers, with no card in it
        let repository = makeRepository(api)

        let first = await repository.refresh(cardIds: ["sv03.5-025"], from: date("2026-11-01"))
        let second = await repository.refresh(cardIds: ["sv03.5-025"], from: date("2026-11-01"))

        XCTAssertEqual(first, .updated(cards: 1))
        XCTAssertEqual(second, .updated(cards: 0))
        XCTAssertEqual(api.calls.count, 1)
    }

    // MARK: Staleness

    func testTheCurrentMonthIsAskedAgainWhenOlderThanTwelveHoursPastMonthsAreFinal() async throws {
        let api = answering(cards: ["sv03.5-025"])
        let repository = makeRepository(api)
        _ = await repository.refresh(cardIds: ["sv03.5-025"], from: date("2026-09-20"))
        XCTAssertEqual(api.calls.count, 3)

        clock.advance(seconds: 11 * 3600)
        _ = await repository.refresh(cardIds: ["sv03.5-025"], from: date("2026-09-20"))
        XCTAssertEqual(api.calls.count, 3, "11 h old is fresh enough")

        clock.advance(seconds: 2 * 3600)
        let result = await repository.refresh(cardIds: ["sv03.5-025"], from: date("2026-09-20"))
        XCTAssertEqual(result, .updated(cards: 1))
        XCTAssertEqual(api.calls.suffix(1).map(\.month.description), ["2026-11"], "September and October were final when fetched on the 17th")
    }

    func testAMonthFetchedBeforeItsFinalDayIsAskedAgain() async throws {
        // October fetched on 2026-10-20: the backend still rebuilt it until 2026-11-08, so it isn't final yet.
        try await database.write {
            try PriceHistoryDao($0).insertFetches([
                PriceHistoryFetchEntity(cardId: "sv03.5-025", month: "2026-10", fetchedAt: instant("2026-10-20T10:00:00Z")),
            ])
        }
        let api = answering(cards: ["sv03.5-025"])

        _ = await makeRepository(api).refresh(cardIds: ["sv03.5-025"], from: date("2026-10-01"))

        XCTAssertEqual(api.calls.map(\.month.description), ["2026-10", "2026-11"])
    }

    func testAMonthFetchedAfterItsFinalDayIsNeverAskedAgain() async throws {
        try await database.write {
            try PriceHistoryDao($0).insertFetches([
                PriceHistoryFetchEntity(cardId: "sv03.5-025", month: "2026-10", fetchedAt: instant("2026-11-08T00:00:00Z")),
            ])
        }
        let api = answering(cards: ["sv03.5-025"])

        _ = await makeRepository(api).refresh(cardIds: ["sv03.5-025"], from: date("2026-10-01"))

        XCTAssertEqual(api.calls.map(\.month.description), ["2026-11"])
    }

    // MARK: Pruning

    func testMonthsOlderThanThirteenAreDropped() async throws {
        // Today is 2026-11: 13 months back is 2025-10.
        try await database.write {
            let dao = PriceHistoryDao($0)
            try dao.insertHistory(
                historyRows("sv03.5-025", month: "2025-09", points: [(1, 100)]) + historyRows("sv03.5-025", month: "2025-10", points: [(1, 110)])
            )
            try dao.insertFetches([
                PriceHistoryFetchEntity(cardId: "sv03.5-025", month: "2025-09", fetchedAt: instant("2025-10-20T00:00:00Z")),
                PriceHistoryFetchEntity(cardId: "sv03.5-025", month: "2025-10", fetchedAt: instant("2025-11-20T00:00:00Z")),
            ])
        }

        _ = await makeRepository(answering(cards: ["sv03.5-025"])).refresh(cardIds: ["sv03.5-025"], from: date("2026-11-01"))

        let months = try await database.read { try PriceHistoryDao($0).allHistory(fromMonth: "2000-01").map(\.month).sorted() }
        XCTAssertEqual(months, ["2025-10", "2026-11"])
        let fetches = try await database.read { try PriceHistoryDao($0).fetchesSince("2000-01").map(\.month).sorted() }
        XCTAssertEqual(fetches, ["2025-10", "2026-11"])
    }

    // MARK: Failures and rate limits

    func testOfflineKeepsTheCache() async throws {
        let api = FakePriceHistoryApi { index, call in
            if index == 0 { return [call.sets[0]: HistoryMonth(cards: ["sv03.5-025": historyRows("sv03.5-025", month: "2026-10", points: [(1, 100)])])] }
            throw URLError(.notConnectedToInternet)
        }
        let repository = makeRepository(api)

        let result = await repository.refresh(cardIds: ["sv03.5-025"], from: date("2026-10-01"))

        guard case .failed(let reason) = result else { return XCTFail("expected a failure, got \(result)") }
        XCTAssertFalse(reason.isEmpty)
        let rows = try await first(repository.observeCard(cardId: "sv03.5-025", from: date("2026-10-01")))
        XCTAssertEqual(rows.map(\.month), ["2026-10"], "what was fetched before the failure stays")
    }

    func testARateLimitIsWaitedOutAndRetried() async throws {
        let limited = FakePriceHistoryApi { index, call in
            if index == 0 { throw PriceAPIError.rateLimited(retryAfterSeconds: 60) }
            return [call.sets[0]: HistoryMonth(cards: ["sv03.5-025": historyRows("sv03.5-025", month: call.month.description, points: [(1, 100)])])]
        }

        let result = await makeRepository(limited).refresh(cardIds: ["sv03.5-025"], from: date("2026-11-01"))

        XCTAssertEqual(result, .updated(cards: 1))
        XCTAssertEqual(sleeps.milliseconds, [60_000])
        XCTAssertEqual(limited.calls.count, 2)
    }

    func testRefreshesNeverOverlap() async throws {
        let api = FakePriceHistoryApi { _, call in
            Thread.sleep(forTimeInterval: 0.03)
            return [call.sets[0]: HistoryMonth(cards: [:])]
        }
        let repository = makeRepository(api)

        let from = date("2026-11-01")
        async let one = repository.refresh(cardIds: ["a-1"], from: from)
        async let two = repository.refresh(cardIds: ["b-1"], from: from)
        _ = await (one, two)

        XCTAssertEqual(api.calls.count, 2)
        XCTAssertEqual(api.log.maxInFlight, 1)
    }

    // MARK: Portfolio

    func testThePortfolioValuesTodaysCopiesWithEachDaysPrice() async throws {
        try await database.write {
            _ = try CopyDao($0).insert(OwnedCopyEntity(cardId: "sv03.5-025", cardLanguage: "de", quantity: 2, createdAt: .epoch))
            try PriceHistoryDao($0).insertHistory(historyRows("sv03.5-025", month: "2026-11", points: [(1, 100), (2, 150), (3, nil)]))
        }
        let repository = makeRepository(answering(cards: []))

        let points = try await first(repository.observePortfolio(from: date("2026-11-01"), source: .cardmarket))

        XCTAssertEqual(points.map(\.date), [date("2026-11-01"), date("2026-11-02")])
        XCTAssertEqual(points.map(\.valueMinor), [200, 300], "two copies times the day's price")
        XCTAssertEqual(points.map(\.pricedCopies), [2, 2])
    }
}
