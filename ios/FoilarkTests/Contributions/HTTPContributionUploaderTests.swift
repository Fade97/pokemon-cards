// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// android `ContributionsTest.httpClientSendsExactlyTheContract` and the backend's rules (`backend/src/contributions.ts`),
/// against a scripted server.
final class HTTPContributionUploaderTests: XCTestCase {
    private let id = "0b6f5c1e-8a4d-4f2b-9c3e-1d2a3b4c5d6e"
    private let token = String(repeating: "A", count: 43)
    private var answer: String { #"{"id":"\#(id)","withdrawToken":"\#(token)"}"# }

    private func makeUploader(base: String = "https://api.example.test/") -> HTTPContributionUploader {
        addTeardownBlock { ScriptedURLProtocol.uninstall() }
        return HTTPContributionUploader(baseURL: URL(string: base)!, session: ScriptedURLProtocol.makeSession())
    }

    private func upload(
        _ uploader: HTTPContributionUploader, card: String = "sv03.5-006", lang: String = "de", consent: String = "cc0-1",
        id: String? = nil, token: String? = nil, jpeg: Data = jpegWithoutMetadataFixture, kind: ContributionKind = .card, predicted: CardKey? = nil
    ) async throws -> UploadedContribution {
        try await uploader.upload(
            cardId: card, lang: lang, consent: consent, id: id ?? self.id, withdrawToken: token ?? self.token, jpeg: jpeg,
            kind: kind, predicted: predicted
        )
    }

    func testAnUploadIsOneRawJpegPostWithTheContractsQueryAndBearerToken() async throws {
        let body = answer
        ScriptedURLProtocol.install { _ in .json(body, status: 201) }
        let result = try await upload(makeUploader())

        XCTAssertEqual(result.id, id)
        XCTAssertEqual(result.withdrawToken, token)
        XCTAssertFalse("\(result)".contains(token), "the token is never in a description")
        let request = try XCTUnwrap(ScriptedURLProtocol.requests.first)
        XCTAssertEqual(ScriptedURLProtocol.requests.count, 1)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.pathAndQuery, "/v1/contributions?cardId=sv03.5-006&lang=de&consent=cc0-1&id=\(id)")
        XCTAssertEqual(request.url.host, "api.example.test")
        XCTAssertEqual(request.header("Content-Type"), "image/jpeg")
        XCTAssertEqual(request.header("Authorization"), "Bearer \(token)")
        XCTAssertEqual(request.body, jpegWithoutMetadataFixture, "the body is the JPEG itself, not multipart")
    }

    func testNothingButTheContractTravels() async throws {
        let body = answer
        ScriptedURLProtocol.install { _ in .json(body, status: 201) }
        _ = try await upload(makeUploader())
        let request = try XCTUnwrap(ScriptedURLProtocol.requests.first)
        let names = Set(request.headers.keys.map { $0.lowercased() })
        XCTAssertFalse(names.contains("cookie"))
        XCTAssertFalse(names.contains("x-device-id"))
        XCTAssertFalse(request.pathAndQuery.lowercased().contains("device"))
        let query = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name)
        XCTAssertEqual(query, ["cardId", "lang", "consent", "id"], "no device, account or location fields")
    }

    func testTheSameUploadAgainGetsTheStoredValuesBack() async throws {
        let body = answer
        ScriptedURLProtocol.install { _ in .json(body, status: 200) } // the answer to a retry: 200, not 201
        let again = try await upload(makeUploader())
        XCTAssertEqual([again.id, again.withdrawToken], [id, token])
    }

    func testANotCardScanNamesNoCardOnlyTheOneItWasTakenFor() async throws {
        let body = answer
        ScriptedURLProtocol.install { _ in .json(body, status: 201) }
        let uploader = makeUploader()
        _ = try await upload(uploader, card: "", lang: "", consent: "debug-1", kind: .notCard, predicted: CardKey(id: "xy9-110", language: "de"))
        XCTAssertEqual(
            ScriptedURLProtocol.requests.last?.pathAndQuery,
            "/v1/contributions?kind=not_card&consent=debug-1&id=\(id)&predicted=xy9-110&predictedLang=de"
        )
        // A corrected card scan carries the wrong top match.
        _ = try await upload(uploader, consent: "train-1", predicted: CardKey(id: "xy9-110", language: "it"))
        XCTAssertEqual(
            ScriptedURLProtocol.requests.last?.pathAndQuery,
            "/v1/contributions?cardId=sv03.5-006&lang=de&consent=train-1&id=\(id)&predicted=xy9-110&predictedLang=it"
        )
    }

    func testBaseUrlsWithAndWithoutTrailingSlashAndPathWork() async throws {
        let body = answer
        ScriptedURLProtocol.install { _ in .json(body, status: 201) }
        _ = try await upload(makeUploader(base: "https://api.example.test"))
        _ = try await upload(makeUploader(base: "https://api.example.test///"))
        _ = try await upload(makeUploader(base: "https://example.test/api/"))
        XCTAssertEqual(ScriptedURLProtocol.requests.map(\.url.path), ["/v1/contributions", "/v1/contributions", "/api/v1/contributions"])
    }

    func testQueryValuesAreEscaped() async throws {
        let body = answer
        ScriptedURLProtocol.install { _ in .json(body, status: 201) }
        _ = try await upload(makeUploader(), card: "a&b=c d+e", lang: "pt-br")
        let request = try XCTUnwrap(ScriptedURLProtocol.requests.first)
        XCTAssertTrue(request.pathAndQuery.contains("cardId=a%26b%3Dc%20d%2Be&lang=pt-br&"), request.pathAndQuery)
    }

    func testNoConsentNoRequest() async {
        let body = answer
        ScriptedURLProtocol.install { _ in .json(body, status: 201) }
        do {
            _ = try await upload(makeUploader(), consent: "")
            XCTFail("an upload without a consent version must not be sent")
        } catch {
            XCTAssertEqual(error as? ContributionClientError, .consentMissing)
        }
        XCTAssertTrue(ScriptedURLProtocol.requests.isEmpty)
    }

    func testMetadataIsStrippedFromWhatEverTheCallerHandsOver() async throws {
        let body = answer
        ScriptedURLProtocol.install { _ in .json(body, status: 201) }
        _ = try await upload(makeUploader(), jpeg: jpegWithMetadataFixture)
        let sent = try XCTUnwrap(ScriptedURLProtocol.requests.first?.body)
        XCTAssertEqual(sent, jpegWithoutMetadataFixture)
        XCTAssertFalse(String(decoding: sent, as: UTF8.self).contains("GPS"))
    }

    func testNotAJpegIsNeverSent() async {
        let body = answer
        ScriptedURLProtocol.install { _ in .json(body, status: 201) }
        do {
            _ = try await upload(makeUploader(), jpeg: Data("RIFF....WEBP".utf8))
            XCTFail("the backend takes the crop as JPEG")
        } catch {
            XCTAssertEqual(error as? JpegMetadata.Failure, .notAJpeg)
        }
        XCTAssertTrue(ScriptedURLProtocol.requests.isEmpty)
    }

    func testRateLimitCarriesRetryAfterClampedTo1Through3600AndDefaultsTo60() async {
        let uploader = makeUploader()
        for (header, expected): (String?, Int64) in [("30", 30), (nil, 60), ("0", 1), ("99999", 3600), ("soon", 60)] {
            ScriptedURLProtocol.install { _ in .status(429, headers: header.map { ["Retry-After": $0] } ?? [:]) }
            do {
                _ = try await upload(uploader)
                XCTFail("429 must throw")
            } catch {
                XCTAssertEqual(error as? ContributionError, .rateLimited(retryAfterSeconds: expected), "Retry-After \(header ?? "none")")
            }
        }
    }

    func testPermanentRefusalsAreRejectedForGood() async {
        let uploader = makeUploader()
        for code in [400, 401, 409, 413, 415, 422] {
            ScriptedURLProtocol.install { _ in .status(code) }
            do {
                _ = try await upload(uploader)
                XCTFail("\(code) must throw")
            } catch {
                XCTAssertEqual(error as? ContributionError, .rejected(code: code))
            }
        }
    }

    func testOtherAnswersAreTransient() async {
        let uploader = makeUploader()
        for code in [500, 502, 503, 404, 301] {
            ScriptedURLProtocol.install { _ in .status(code, headers: ["Retry-After": "30"]) }
            do {
                _ = try await upload(uploader)
                XCTFail("\(code) must throw")
            } catch {
                XCTAssertEqual(error as? ContributionClientError, .http(code), "\(code) is retried later, not dropped")
            }
        }
    }

    func testAnAnswerWithoutIdAndTokenIsBadAndNetworkErrorsPassThrough() async {
        let uploader = makeUploader()
        ScriptedURLProtocol.install { _ in .json("{}", status: 201) }
        do {
            _ = try await upload(uploader)
            XCTFail("no id and token in the answer")
        } catch {
            XCTAssertEqual(error as? ContributionClientError, .badResponse)
        }
        ScriptedURLProtocol.install { _ in throw URLError(.notConnectedToInternet) }
        do {
            _ = try await upload(uploader)
            XCTFail("offline")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
        }
    }

    func testWithdrawIsADeleteWithTheBearerTokenAndA404CountsAsDone() async throws {
        ScriptedURLProtocol.install { _ in .status(404) }
        try await makeUploader().withdraw(id: "abc", withdrawToken: "t0k") // unknown id or other token: nothing is left to do
        let delete = try XCTUnwrap(ScriptedURLProtocol.requests.first)
        XCTAssertEqual(delete.method, "DELETE")
        XCTAssertEqual(delete.pathAndQuery, "/v1/contributions/abc")
        XCTAssertEqual(delete.header("Authorization"), "Bearer t0k")
        XCTAssertTrue(delete.body.isEmpty)

        let withdrawnId = id
        ScriptedURLProtocol.install { _ in .json(#"{"id":"\#(withdrawnId)","withdrawnAt":"2026-12-13T10:00:00.000Z"}"#) }
        try await makeUploader().withdraw(id: id, withdrawToken: token)
        XCTAssertEqual(ScriptedURLProtocol.requests.first?.pathAndQuery, "/v1/contributions/\(id)")
    }

    func testWithdrawFailuresAreRaisedExceptA404() async {
        for (code, expected): (Int, any Error) in [
            (401, ContributionError.rejected(code: 401)), (429, ContributionError.rateLimited(retryAfterSeconds: 60)),
            (500, ContributionClientError.http(500)),
        ] {
            ScriptedURLProtocol.install { _ in .status(code) }
            do {
                try await makeUploader().withdraw(id: id, withdrawToken: token)
                XCTFail("\(code) must throw")
            } catch {
                XCTAssertEqual("\(error)", "\(expected)")
            }
        }
    }

    func testThePathSegmentOfAnIdCannotEscape() async throws {
        ScriptedURLProtocol.install { _ in .status(404) }
        try await makeUploader().withdraw(id: "../../x?y#z", withdrawToken: "t")
        XCTAssertEqual(
            ScriptedURLProtocol.requests.first?.url.absoluteString, "https://api.example.test/v1/contributions/..%2F..%2Fx%3Fy%23z",
            "slash, question mark and hash are escaped: one path segment"
        )
    }

    func testTheSessionKeepsNoStateAndNoCache() {
        let configuration = HTTPContributionUploader.makeSession().configuration
        XCTAssertNil(configuration.urlCache)
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertFalse(configuration.httpShouldSetCookies)
        XCTAssertNil(configuration.urlCredentialStorage)
        #if !canImport(FoundationNetworking)
        XCTAssertFalse(configuration.waitsForConnectivity, "the queue's retry waits, not the request")
        #endif
    }
}
