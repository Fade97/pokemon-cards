// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// android `HttpPriceApi` and `HttpPriceHistoryApi` against a scripted server (android uses `MockWebServer`).
final class PriceApiTests: XCTestCase {
    private let fetchedAt = instant("2026-11-17T10:00:00Z")

    private func makeApi(base: String = "https://api.example.test/") -> HTTPPriceApi {
        addTeardownBlock { ScriptedURLProtocol.uninstall() }
        return HTTPPriceApi(baseURL: URL(string: base)!, session: ScriptedURLProtocol.makeSession(), clock: { [fetchedAt] in fetchedAt })
    }

    private let answer = """
        {"prices":{"sv03.5-025":{"cardmarket":{"productId":123,"priceDate":"2026-11-17T04:30:00Z",
          "normal":{"trend":1.5,"low":0.5,"avg":1.25},"holo":{"trend":4,"low":2,"avg":3}},
         "tcgplayer":{"productId":9,"priceDate":"2026-11-17T04:30:00Z","variants":{"Normal":{"market":2.5,"low":1,"mid":2}}}}},
         "missing":["sv03.5-180"]}
        """

    func testItPostsTheIdsAsJsonAndMapsTheAnswerOntoCacheRows() async throws {
        let body = answer
        ScriptedURLProtocol.install { _ in .json(body) }

        let batch = try await makeApi().fetch(ids: ["sv03.5-025", "sv03.5-180"])

        let request = try XCTUnwrap(ScriptedURLProtocol.requests.first)
        XCTAssertEqual(ScriptedURLProtocol.requests.count, 1)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.absoluteString, "https://api.example.test/v1/prices", "a trailing slash on the base is fine")
        XCTAssertEqual(request.header("Content-Type"), "application/json")
        XCTAssertNil(request.header("Authorization"), "the price API is free: no token")
        XCTAssertEqual(String(data: request.body, encoding: .utf8), #"{"ids":["sv03.5-025","sv03.5-180"]}"#)

        XCTAssertEqual(batch.missing, ["sv03.5-180"])
        let rows = try XCTUnwrap(batch.prices["sv03.5-025"])
        XCTAssertEqual(Set(rows.map { "\($0.source)-\($0.variant)" }), ["cardmarket-normal", "cardmarket-reverseHolo", "tcgplayer-normal"])
        let normal = try XCTUnwrap(rows.first { $0.source == .cardmarket && $0.variant == .normal })
        XCTAssertEqual(normal.trend, 150)
        XCTAssertEqual(normal.productId, 123)
        XCTAssertEqual(normal.fetchedAt, fetchedAt, "the fetch time comes from the clock, not the file")
        XCTAssertEqual(normal.priceDate, instant("2026-11-17T04:30:00Z"))
    }

    func testTheDefaultBaseIsTheDeployedBackend() {
        XCTAssertEqual(PriceHTTP.url(PriceHTTP.defaultBaseURL, path: "/v1/prices"), "https://cards-api.fdu.gg/v1/prices")
    }

    func testNoIdsMeansNoRequest() async throws {
        ScriptedURLProtocol.install { _ in .json("{}") }
        let batch = try await makeApi().fetch(ids: [])
        XCTAssertEqual(batch, PriceBatch(prices: [:], missing: []))
        XCTAssertTrue(ScriptedURLProtocol.requests.isEmpty)
    }

    func testMoreThanTheBackendsLimitIsRefusedBeforeAnythingIsSent() async throws {
        ScriptedURLProtocol.install { _ in .json("{}") }
        let ids = (0...PriceJSON.maxBatch).map { "set-\($0)" }
        do {
            _ = try await makeApi().fetch(ids: ids)
            XCTFail("101 ids should be refused")
        } catch {
            XCTAssertTrue(error is PriceAPIError)
        }
        XCTAssertTrue(ScriptedURLProtocol.requests.isEmpty)
    }

    func testA429CarriesRetryAfter() async throws {
        ScriptedURLProtocol.install { _ in .status(429, headers: ["Retry-After": "42"]) }
        await assertThrows(PriceAPIError.rateLimited(retryAfterSeconds: 42)) { _ = try await self.makeApi().fetch(ids: ["a-1"]) }
    }

    func testA429WithoutAHeaderWaitsAMinute() async throws {
        ScriptedURLProtocol.install { _ in .status(429) }
        await assertThrows(PriceAPIError.rateLimited(retryAfterSeconds: 60)) { _ = try await self.makeApi().fetch(ids: ["a-1"]) }
    }

    func testAnyOtherStatusIsAnHttpError() async throws {
        for status in [400, 404, 500, 503] {
            ScriptedURLProtocol.install { _ in .status(status) }
            await assertThrows(PriceAPIError.http(status: status)) { _ = try await self.makeApi().fetch(ids: ["a-1"]) }
        }
    }

    func testAnAnswerThatIsNotJsonIsMalformedNotAnEmptyBatch() async throws {
        ScriptedURLProtocol.install { _ in .json(#"{"prices":{"a-1":{"cardmarket":"#) }
        do {
            _ = try await makeApi().fetch(ids: ["a-1"])
            XCTFail("a cut-off body is a failed request")
        } catch let error as PriceAPIError {
            guard case .malformed = error else { return XCTFail("unexpected \(error)") }
        }
    }

    func testOfflineSurfacesAsAUrlError() async throws {
        ScriptedURLProtocol.uninstall()
        do {
            _ = try await makeApi().fetch(ids: ["a-1"])
            XCTFail("no server, no answer")
        } catch {
            XCTAssertTrue(error is URLError)
        }
    }

    func testTheSessionKeepsNoStateAndUsesAndroidsTimeouts() {
        let configuration = PriceHTTP.makeSession().configuration
        XCTAssertNil(configuration.urlCache)
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertFalse(configuration.httpShouldSetCookies)
        XCTAssertEqual(configuration.timeoutIntervalForRequest, 10, "OkHttp's default connect and read timeout")
    }

    // MARK: History

    private func makeHistoryApi() -> HTTPPriceHistoryApi {
        addTeardownBlock { ScriptedURLProtocol.uninstall() }
        return HTTPPriceHistoryApi(baseURL: URL(string: "https://api.example.test")!, session: ScriptedURLProtocol.makeSession())
    }

    private let historyAnswer = """
        {"sets":{"sv03.5":{"month":"2026-11","days":["2026-11-01","2026-11-02","2026-11-03"],"cards":{
          "sv03.5-025":{"cardmarket":{"normal":[120,null,130],"holo":[300,310,0]},"tcgplayer":{"Normal":[200,210,220]}}}},
         "SV2a":null}}
        """

    func testItGetsTheMonthWithTheBearerTokenAndTheSetsInOneParameter() async throws {
        let body = historyAnswer
        ScriptedURLProtocol.install { _ in .json(body) }

        let months = try await makeHistoryApi().fetchMonth(YearMonth.parse("2026-11")!, sets: ["sv03.5", "SV2a"], token: "tester-token")

        let request = try XCTUnwrap(ScriptedURLProtocol.requests.first)
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.pathAndQuery, "/v1/history/2026-11?sets=sv03.5%2CSV2a", "the comma is escaped, as OkHttp's addQueryParameter does")
        XCTAssertEqual(request.header("Authorization"), "Bearer tester-token")
        XCTAssertFalse(request.url.absoluteString.contains("tester-token"), "the token never goes into a URL")
        XCTAssertEqual(Set(months.keys), ["sv03.5"], "a set without a file (null) is left out")
        let rows = try XCTUnwrap(months["sv03.5"]?.cards["sv03.5-025"])
        XCTAssertEqual(rows.count, 3)
        let normal = try XCTUnwrap(rows.first { $0.source == .cardmarket && $0.variant == .normal })
        XCTAssertEqual(normal.days, "1,2,3")
        XCTAssertEqual(normal.amounts, "120,,130", "null is a day without a price")
        let holo = try XCTUnwrap(rows.first { $0.variant == .reverseHolo })
        XCTAssertEqual(holo.amounts, "300,310,", "0 is no price either")
    }

    func testNoSetsMeansNoRequest() async throws {
        ScriptedURLProtocol.install { _ in .json("{}") }
        let months = try await makeHistoryApi().fetchMonth(YearMonth.parse("2026-11")!, sets: [], token: "t")
        XCTAssertTrue(months.isEmpty)
        XCTAssertTrue(ScriptedURLProtocol.requests.isEmpty)
    }

    func testMoreThanTwentySetsAreRefused() async throws {
        ScriptedURLProtocol.install { _ in .json("{}") }
        let sets = (0...PriceHistoryLimits.maxSets).map { "set\($0)" }
        do {
            _ = try await makeHistoryApi().fetchMonth(YearMonth.parse("2026-11")!, sets: sets, token: "t")
            XCTFail("21 sets should be refused")
        } catch {
            XCTAssertTrue(error is PriceAPIError)
        }
        XCTAssertTrue(ScriptedURLProtocol.requests.isEmpty)
    }

    func testA401AndA403MeanProIsRequired() async throws {
        for status in [401, 403] {
            ScriptedURLProtocol.install { _ in .status(status) }
            await assertThrows(PriceAPIError.proRequired(status: status)) {
                _ = try await self.makeHistoryApi().fetchMonth(YearMonth.parse("2026-11")!, sets: ["sv03.5"], token: "t")
            }
        }
    }

    func testHistoryRateLimitsAndFailuresMapLikeThePriceApi() async throws {
        ScriptedURLProtocol.install { _ in .status(429, headers: ["Retry-After": "7"]) }
        await assertThrows(PriceAPIError.rateLimited(retryAfterSeconds: 7)) {
            _ = try await self.makeHistoryApi().fetchMonth(YearMonth.parse("2026-11")!, sets: ["sv03.5"], token: "t")
        }
        ScriptedURLProtocol.install { _ in .status(500) }
        await assertThrows(PriceAPIError.http(status: 500)) {
            _ = try await self.makeHistoryApi().fetchMonth(YearMonth.parse("2026-11")!, sets: ["sv03.5"], token: "t")
        }
    }

    func testAHistoryAnswerCutOffMidwayIsAFailedRequestNotAnEmptyMonth() async throws {
        ScriptedURLProtocol.install { _ in .json(#"{"sets":{"sv03.5":{"month":"2026-11","days":["2026-11-01"#) }
        do {
            _ = try await makeHistoryApi().fetchMonth(YearMonth.parse("2026-11")!, sets: ["sv03.5"], token: "t")
            XCTFail("cut-off JSON must fail")
        } catch let error as PriceAPIError {
            guard case .malformed = error else { return XCTFail("unexpected \(error)") }
        }
    }

    // MARK: Helpers

    private func assertThrows(
        _ expected: PriceAPIError, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> Void
    ) async {
        do {
            try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? PriceAPIError, expected, file: file, line: line)
        }
    }
}
