// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The backend's price API (`backend/README.md`, "API"): android `PriceApi`. The JSON mapping is `PriceJSON` in
/// FoilarkCore; this is the transport.
protocol PriceApi: Sendable {
    /// Prices for up to `PriceJSON.maxBatch` TCGdex card ids. Ids the backend doesn't know come back in
    /// `PriceBatch.missing`. Throws `PriceAPIError` (429, other status, malformed) or a `URLError`.
    func fetch(ids: [String]) async throws -> PriceBatch
}

/// `POST /v1/prices` with `{"ids":[…]}` over URLSession: android `HttpPriceApi`.
///
///     POST /v1/prices   Content-Type: application/json   body {"ids":["sv03.5-025",…]}
///     → 200 {"prices":{…},"missing":[…]} · 429 + Retry-After · 400 for an id that breaks the backend's pattern
///
/// Sends nothing else: no account, device or location data, no cookies, and the same headers as the Android client
/// (content type; the system adds its own user agent and `Accept-Encoding`).
struct HTTPPriceApi: PriceApi {
    private let baseURL: URL
    private let session: URLSession
    private let clock: @Sendable () -> Instant

    init(
        baseURL: URL = PriceHTTP.defaultBaseURL, session: URLSession = PriceHTTP.makeSession(),
        clock: @escaping @Sendable () -> Instant = { Instant.now() }
    ) {
        self.baseURL = baseURL
        self.session = session
        self.clock = clock
    }

    func fetch(ids: [String]) async throws -> PriceBatch {
        guard ids.count <= PriceJSON.maxBatch else { throw PriceAPIError.malformed("At most \(PriceJSON.maxBatch) ids per request") }
        if ids.isEmpty { return PriceBatch(prices: [:], missing: []) }
        guard let url = URL(string: PriceHTTP.url(baseURL, path: "/v1/prices")) else { throw PriceAPIError.malformed("bad URL") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(PriceJSON.requestBody(ids: ids).utf8)
        let (data, response) = try await session.data(for: request)
        try PriceHTTP.ensureOK(response, proRoute: false)
        let fetchedAt = clock()
        let text = try PriceHTTP.text(data)
        return try PriceHTTP.parse { try PriceJSON.parseBatch(text, fetchedAt: fetchedAt) }
    }
}
