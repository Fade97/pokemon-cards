// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The backend's Pro history API (`backend/README.md`, "Price history"): android `PriceHistoryApi`. The JSON mapping
/// is `PriceHistoryJSON` in FoilarkCore.
protocol PriceHistoryApi: Sendable {
    /// The history of `month` for up to `PriceHistoryLimits.maxSets` sets (`PriceShards`), as cache rows per card.
    /// A set the backend has no file for is missing from the result. Throws `PriceAPIError.proRequired` for a 401/403.
    func fetchMonth(_ month: YearMonth, sets: [String], token: String) async throws -> [String: HistoryMonth]
}

enum PriceHistoryLimits {
    /// The backend's limit per request (`MAX_HISTORY_SETS`).
    static let maxSets = 20
}

/// `GET /v1/history/{month}?sets=a,b` with the bearer token: android `HttpPriceHistoryApi`.
///
///     GET /v1/history/2026-11?sets=sv03.5%2CSV2a   Authorization: Bearer <tester token>
///     → 200 {"sets":{"sv03.5":{…},"SV2a":null}} · 401/403 no Pro · 429 + Retry-After
///
/// The token goes only into the `Authorization` header, never into a URL, an error or a log.
struct HTTPPriceHistoryApi: PriceHistoryApi {
    private let baseURL: URL
    private let session: URLSession

    init(baseURL: URL = PriceHTTP.defaultBaseURL, session: URLSession = PriceHTTP.makeSession()) {
        self.baseURL = baseURL
        self.session = session
    }

    func fetchMonth(_ month: YearMonth, sets: [String], token: String) async throws -> [String: HistoryMonth] {
        guard sets.count <= PriceHistoryLimits.maxSets else {
            throw PriceAPIError.malformed("At most \(PriceHistoryLimits.maxSets) sets per request")
        }
        if sets.isEmpty { return [:] }
        let url = try Self.url(baseURL, month: month, sets: sets)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        // A month of 20 sets is a few MB: URLSession reads it off the main thread; parsing runs on the caller's task.
        let (data, response) = try await session.data(for: request)
        try PriceHTTP.ensureOK(response, proRoute: true)
        let text = try PriceHTTP.text(data)
        // A stream cut off mid-way is invalid JSON: a failed request, not an empty month.
        return try PriceHTTP.parse { try PriceHistoryJSON.parseEnvelope(text) }
    }

    /// `…/v1/history/2026-11?sets=a%2Cb`: the sets joined by a comma, escaped like OkHttp's `addQueryParameter` does.
    static func url(_ baseURL: URL, month: YearMonth, sets: [String]) throws -> URL {
        let joined = sets.joined(separator: ",").addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
        guard let url = URL(string: PriceHTTP.url(baseURL, path: "/v1/history/\(month)") + "?sets=" + joined) else {
            throw PriceAPIError.malformed("bad URL")
        }
        return url
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}
