// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// What the price and history clients share: the backend origin, the URLSession, the status mapping of android
/// `HttpPriceApi.read` / `HttpPriceHistoryApi.read`, and the `Retry-After` wait of the repositories.
enum PriceHTTP {
    /// `BuildConfig.API_BASE_URL`: the deployed backend (`backend/README.md`).
    static let defaultBaseURL = URL(string: "https://cards-api.fdu.gg")!

    /// Android uses a plain `OkHttpClient()`: 10 s to connect, to read and to write, no call timeout, no cache, no
    /// cookie jar, and no headers beyond the ones the requests set. The same here: `timeoutIntervalForRequest` is the
    /// idle timeout between two packets (OkHttp's read timeout); the resource timeout only stops a stalled transfer.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 120
        // `waitsForConnectivity` stays off (its default): a check in the background must fail fast when offline, the
        // next run does the waiting.
        return URLSession(configuration: configuration)
    }

    /// `base` without trailing slashes plus `path` (`/v1/prices`).
    static func url(_ base: URL, path: String) -> String {
        var text = base.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        return text + path
    }

    /// 429 → `.rateLimited` (`Retry-After`, 60 s when the header is missing), 401/403 → `.proRequired` when
    /// `proRoute`, any other non-2xx → `.http`.
    static func ensureOK(_ response: URLResponse, proRoute: Bool) throws {
        guard let http = response as? HTTPURLResponse else { throw PriceAPIError.malformed("no HTTP response") }
        let code = http.statusCode
        if proRoute, code == 401 || code == 403 { throw PriceAPIError.proRequired(status: code) }
        if code == 429 {
            let seconds = http.value(forHTTPHeaderField: "Retry-After").flatMap { Int64($0.trimmingCharacters(in: .whitespaces)) }
            throw PriceAPIError.rateLimited(retryAfterSeconds: seconds ?? 60)
        }
        guard (200...299).contains(code) else { throw PriceAPIError.http(status: code) }
    }

    /// The body as text; anything that isn't UTF-8 is a malformed answer.
    static func text(_ data: Data) throws -> String {
        guard let text = String(data: data, encoding: .utf8) else { throw PriceAPIError.malformed("not UTF-8") }
        return text
    }

    /// Maps what a parser throws onto `PriceAPIError.malformed` (Kotlin: `JSONException` → `IOException`), leaving
    /// the API's own errors as they are.
    static func parse<T>(_ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let error as PriceAPIError {
            throw error
        } catch {
            throw PriceAPIError.malformed(String(describing: error))
        }
    }

    /// Waits out a 429 as the backend asks, up to `maxAttempts` tries (the repositories' `fetchWithRetry`). A cancelled
    /// task stops here with `CancellationError` instead of sleeping through or trying again (review d5a).
    static func withRetry<T>(
        maxAttempts: Int = 3, sleep: @Sendable (_ milliseconds: Int64) async -> Void, _ attempt: () async throws -> T
    ) async throws -> T {
        for _ in 0..<(maxAttempts - 1) {
            try Task.checkCancellation()
            do {
                return try await attempt()
            } catch PriceAPIError.rateLimited(let seconds) {
                await sleep(min(max(seconds, 1), 300) * 1000)
            }
        }
        try Task.checkCancellation()
        return try await attempt()
    }

    /// The reason text of `RefreshResult.failed` / `HistoryRefresh.failed` (Kotlin `IOException.message`).
    static func reason(_ error: Error) -> String {
        switch error {
        case PriceAPIError.rateLimited(let seconds): return "Rate limited, retry after \(seconds) s"
        case PriceAPIError.proRequired(let status): return "Pro required (HTTP \(status))"
        case PriceAPIError.http(let status): return "Price API answered \(status)"
        case PriceAPIError.malformed(let detail): return "Malformed answer: \(detail)"
        default: return (error as? URLError)?.localizedDescription ?? error.localizedDescription
        }
    }

    /// The default wait of the repositories (Kotlin `delay`).
    static func sleep(milliseconds: Int64) async {
        _ = try? await Task.sleep(nanoseconds: UInt64(max(milliseconds, 0)) * 1_000_000)
    }
}

/// A value several tasks reach, under a lock. The repositories keep their small mutable state (cards the backend
/// doesn't know) in one; the long operations are serialized by an `AsyncLock`.
final class PriceGuarded<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func withValue<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}
