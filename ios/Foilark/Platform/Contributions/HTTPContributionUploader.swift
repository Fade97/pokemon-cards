// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The backend's contribution routes (#14, `backend/src/contributions.ts`) over URLSession: android
/// `HttpContributionApi`.
///
///     POST   /v1/contributions?cardId=…&lang=…&consent=…&id=…[&predicted=…&predictedLang=…]
///            Content-Type: image/jpeg   Authorization: Bearer <withdraw token>   body: the JPEG   → 201/200 {id, withdrawToken}
///     POST   /v1/contributions?kind=not_card&consent=debug-1&id=…[&predicted=…&predictedLang=…]
///     DELETE /v1/contributions/<id>   Authorization: Bearer <withdraw token>   → 200, or 404 for unknown id / other token
///
/// The body is the raw JPEG, not multipart: that is what the backend reads (`readBytes(request)`), and the query
/// carries the rest. Sends only what the contract names: the confirmed card id, the print's language, the consent
/// version and the image. No device, account or location data, and the token never goes into a log or an error.
struct HTTPContributionUploader: ContributionUploader {
    private let baseURL: String
    private let session: URLSession

    /// `baseURL` is the API origin (Android `BuildConfig.API_BASE_URL`); a trailing slash is fine.
    init(baseURL: URL, session: URLSession = HTTPContributionUploader.makeSession()) {
        self.baseURL = baseURL.absoluteString
        self.session = session
    }

    /// A session that keeps no state: no cookies, no credentials, no URL cache, no waiting for connectivity (the
    /// queue's retry does the waiting). Uploads go through the device's normal network, Wi-Fi or cellular.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration)
    }

    func upload(
        cardId: String, lang: String, consent: String, id: String, withdrawToken: String, jpeg: Data,
        kind: ContributionKind, predicted: CardKey?
    ) async throws -> UploadedContribution {
        // No consent, no upload: the queue checks too, this is the last gate.
        guard !consent.isEmpty else { throw ContributionClientError.consentMissing }
        let url = try Self.uploadURL(baseURL, cardId: cardId, lang: lang, consent: consent, id: id, kind: kind, predicted: predicted)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(withdrawToken)", forHTTPHeaderField: "Authorization")
        // Whatever the caller hands over leaves without metadata segments.
        request.httpBody = try JpegMetadata.strip(jpeg) // at most 256 KiB: a plain body, no upload task needed
        let (data, response) = try await session.data(for: request)
        try Self.ensureOK(response)
        guard let answer = try? JSONDecoder().decode(UploadAnswer.self, from: data) else { throw ContributionClientError.badResponse }
        return UploadedContribution(id: answer.id, withdrawToken: answer.withdrawToken)
    }

    func withdraw(id: String, withdrawToken: String) async throws {
        guard let url = URL(string: Self.contributionsURL(baseURL) + "/" + Self.percentEncode(id)) else {
            throw ContributionClientError.badResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(withdrawToken)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await session.data(for: request)
        // A 404 (unknown id, or a token that doesn't fit) counts as done: nothing is left to do.
        if (response as? HTTPURLResponse)?.statusCode == 404 { return }
        try Self.ensureOK(response)
    }

    // MARK: Request building

    private struct UploadAnswer: Decodable {
        let id: String
        let withdrawToken: String
    }

    /// `POST /v1/contributions?…` with the parameters in the order Android sends them: `cardId`, `lang` (or `kind`),
    /// `consent`, `id`, `predicted`, `predictedLang`.
    static func uploadURL(
        _ baseURL: String, cardId: String, lang: String, consent: String, id: String, kind: ContributionKind, predicted: CardKey?
    ) throws -> URL {
        var query: [(String, String)] = []
        switch kind {
        case .card: query += [("cardId", cardId), ("lang", lang)]
        case .notCard: query.append(("kind", kind.rawValue))
        }
        query += [("consent", consent), ("id", id)]
        if let predicted { query += [("predicted", predicted.id), ("predictedLang", predicted.language)] }
        let text = query.map { "\($0.0)=\(percentEncode($0.1))" }.joined(separator: "&")
        guard let url = URL(string: contributionsURL(baseURL) + "?" + text) else { throw ContributionClientError.badResponse }
        return url
    }

    private static func contributionsURL(_ baseURL: String) -> String {
        var base = baseURL
        while base.hasSuffix("/") { base.removeLast() }
        return base + "/v1/contributions"
    }

    /// Everything but the unreserved characters (RFC 3986) is escaped, in a query value as in a path segment.
    static func percentEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    // MARK: Answers

    /// Kotlin `ensureOk`: 2xx passes, 429 waits (`Retry-After`, 1...3600 s, default 60), the codes in `permanent` are
    /// refused for good, anything else is a transient failure.
    static func ensureOK(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw ContributionClientError.badResponse }
        let code = http.statusCode
        switch code {
        case 200...299: return
        case 429:
            let seconds = http.value(forHTTPHeaderField: "Retry-After").flatMap { Int64($0.trimmingCharacters(in: .whitespaces)) }
            throw ContributionError.rateLimited(retryAfterSeconds: min(max(seconds ?? 60, 1), 3600))
        case _ where permanent.contains(code): throw ContributionError.rejected(code: code)
        default: throw ContributionClientError.http(code)
        }
    }

    private static let permanent: Set<Int> = [400, 401, 409, 413, 415, 422]
}
