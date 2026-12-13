// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A `URLProtocol` that answers from a closure and records what was sent: the stand-in for the CDN and the backend in
/// the image and contribution tests (android `MockWebServer`). One handler at a time, so tests using it run one after
/// the other (XCTest does that inside a process).
final class ScriptedURLProtocol: URLProtocol {
    /// What the app sent, with the body read from `httpBodyStream` (URLSession turns `upload(for:from:)` into a stream).
    struct Recorded: Sendable {
        let method: String
        let url: URL
        let headers: [String: String]
        let body: Data

        /// Path and query as the server sees them, e.g. `/v1/contributions?cardId=…`.
        var pathAndQuery: String {
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery
            return url.path + (query.map { "?" + $0 } ?? "")
        }

        func header(_ name: String) -> String? {
            headers.first { $0.key.lowercased() == name.lowercased() }?.value
        }
    }

    struct Answer: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        /// Seconds before the answer is delivered, so concurrent callers overlap.
        var delay: TimeInterval = 0

        static func status(_ code: Int, headers: [String: String] = [:], body: Data = Data()) -> Answer {
            Answer(status: code, headers: headers, body: body)
        }

        static func json(_ text: String, status: Int = 200) -> Answer {
            Answer(status: status, headers: ["Content-Type": "application/json"], body: Data(text.utf8))
        }
    }

    typealias Handler = @Sendable (Recorded) throws -> Answer

    private final class Shared: @unchecked Sendable {
        let lock = NSLock()
        var handler: Handler?
        var requests: [Recorded] = []
    }

    private static let shared = Shared()

    /// Starts answering with `handler` and forgets earlier requests.
    static func install(_ handler: @escaping Handler) {
        shared.lock.lock()
        defer { shared.lock.unlock() }
        shared.handler = handler
        shared.requests = []
    }

    static func uninstall() {
        shared.lock.lock()
        defer { shared.lock.unlock() }
        shared.handler = nil
    }

    static var requests: [Recorded] {
        shared.lock.lock()
        defer { shared.lock.unlock() }
        return shared.requests
    }

    /// A session that sends everything to the installed handler, never to the network.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScriptedURLProtocol.self]
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 10
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let recorded = Recorded(
            method: request.httpMethod ?? "GET", url: request.url!, headers: request.allHTTPHeaderFields ?? [:], body: Self.body(of: request)
        )
        let handler: Handler?
        Self.shared.lock.lock()
        Self.shared.requests.append(recorded)
        handler = Self.shared.handler
        Self.shared.lock.unlock()

        let answer: Answer
        do {
            guard let handler else { throw URLError(.notConnectedToInternet) }
            answer = try handler(recorded)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        if answer.delay > 0 {
            let me = Unsafe(value: self)
            let url = recorded.url
            DispatchQueue.global().asyncAfter(deadline: .now() + answer.delay) { me.value.deliver(answer, url: url) }
        } else {
            deliver(answer, url: recorded.url)
        }
    }

    override func stopLoading() {}

    private struct Unsafe<T>: @unchecked Sendable { let value: T }

    private func deliver(_ answer: Answer, url: URL) {
        let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
