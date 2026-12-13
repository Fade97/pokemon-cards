// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore

/// Result of a conditional catalog request. Port of `CatalogFetch`.
enum CatalogFetch: Sendable {
    case notModified
    case fetched(body: Data, etag: String?)
}

/// A response head: status and headers (names lowercased), the body comes as a stream.
struct PackResponse: Sendable {
    let status: Int
    let headers: [String: String]

    func header(_ name: String) -> String? { headers[name.lowercased()] }
}

/// The backend's pack routes (backend/README.md): the catalog with `If-None-Match`, and pack files with `Range`
/// resume into `downloadDir`. Files are cached by their SHA-256, so a key the catalog reuses for other bytes (it never
/// should) can't resume into the wrong file. Port of `PackHttp.kt`.
///
/// Timeouts match OkHttp's defaults on Android (10 s without data). Pack files are large, so the rule "mobile data
/// only when the user allowed it" (`packs_on_mobile_data`) is set on every request: URLSession then refuses an
/// expensive (cellular, hotspot) or constrained (Low Data Mode) path by itself.
struct PackHttp: Sendable {
    /// docs/packs.md: a file that fails its check is downloaded again at most twice.
    static let maxRefetches = 2
    static let requestTimeout: TimeInterval = 10
    static let defaultBaseURL = "https://cards-api.fdu.gg"
    private static let progressStep: Int64 = 256 * 1024

    let baseURL: String
    let downloadDir: URL
    let allowsMobileData: @Sendable () -> Bool
    let makeConfiguration: @Sendable () -> URLSessionConfiguration

    init(
        baseURL: String = PackHttp.defaultBaseURL,
        downloadDir: URL,
        allowsMobileData: @escaping @Sendable () -> Bool = { false },
        configuration: @escaping @Sendable () -> URLSessionConfiguration = { PackHttp.defaultConfiguration() }
    ) {
        self.baseURL = baseURL
        self.downloadDir = downloadDir
        self.allowsMobileData = allowsMobileData
        self.makeConfiguration = configuration
    }

    static func defaultConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.waitsForConnectivity = false
        return configuration
    }

    private func url(_ path: String) throws -> URL {
        var base = baseURL
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/v1/packs/" + path) else { throw PackIOError("Bad pack URL for \(path)") }
        return url
    }

    private func makeRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.requestTimeout)
        let mobileData = allowsMobileData()
        request.allowsExpensiveNetworkAccess = mobileData
        request.allowsConstrainedNetworkAccess = mobileData
        return request
    }

    // MARK: Catalog

    func fetchCatalog(etag: String?) async throws -> CatalogFetch {
        var request = makeRequest(try url("catalog.json"))
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (response, body) = try await open(request)
        switch response.status {
        case 304:
            return .notModified
        case 429:
            throw Self.rateLimit(response)
        case 200..<300:
            var data = Data()
            for try await chunk in body { data.append(chunk) }
            try Task.checkCancellation()
            return .fetched(body: data, etag: response.header("ETag"))
        default:
            throw PackIOError("Pack catalog: HTTP \(response.status)")
        }
    }

    // MARK: Files

    /// Downloads `file` (or finishes a partial download), checks size and SHA-256 and returns the verified file. A
    /// file that doesn't match is deleted and fetched again, at most `maxRefetches` times; then
    /// `PackIntegrityException`. Network errors throw and keep the partial file for the next attempt.
    func download(_ file: PackFile, onProgress: @Sendable (Int64) -> Void = { _ in }) async throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: downloadDir, withIntermediateDirectories: true)
        let name = file.path.split(separator: "/").last.map(String.init) ?? file.path
        let target = downloadDir.appendingPathComponent("\(file.sha256)-\(name)")
        if PackFileSystem.exists(target), PackFileSystem.size(of: target) == file.size,
           try PackChecksums.sha256Hex(file: target) == file.sha256 {
            onProgress(file.size)
            return target
        }
        try? fileManager.removeItem(at: target)
        let part = URL(fileURLWithPath: target.path + ".part")
        for _ in 0...Self.maxRefetches {
            try await fetchInto(file, part: part, onProgress: onProgress)
            if PackFileSystem.exists(part), PackFileSystem.size(of: part) == file.size,
               try PackChecksums.sha256Hex(file: part) == file.sha256 {
                try PackFileSystem.move(part, to: target)
                return target
            }
            try? fileManager.removeItem(at: part)
        }
        throw PackIntegrityException("\(file.path) does not match its checksum after \(Self.maxRefetches + 1) downloads")
    }

    /// Fills `part` up to the catalog size, resuming with `Range` (no `If-Range`: a key's bytes never change).
    private func fetchInto(_ file: PackFile, part: URL, onProgress: @Sendable (Int64) -> Void) async throws {
        let fileManager = FileManager.default
        var have: Int64 = PackFileSystem.exists(part) ? PackFileSystem.size(of: part) : 0
        if have > file.size {
            try? fileManager.removeItem(at: part)
            have = 0
        }
        if have == file.size { return }
        var request = makeRequest(try url(file.path))
        if have > 0 { request.setValue("bytes=\(have)-", forHTTPHeaderField: "Range") }
        let (response, body) = try await open(request)
        let append: Bool
        switch response.status {
        case 206: append = true
        case 200: append = false
        // The partial file is already as long as the server's: let the checksum decide.
        case 416: return
        case 429: throw Self.rateLimit(response)
        default: throw PackIOError("\(file.path): HTTP \(response.status)")
        }
        if !append { have = 0 }
        if !append || !PackFileSystem.exists(part) {
            guard fileManager.createFile(atPath: part.path, contents: nil) else { throw PackIOError("Cannot create \(part.lastPathComponent)") }
        }
        let handle = try FileHandle(forWritingTo: part)
        do {
            if append { try handle.seekToEnd() }
            var sinceReport: Int64 = 0
            for try await chunk in body {
                try Task.checkCancellation()
                try handle.write(contentsOf: chunk)
                have += Int64(chunk.count)
                sinceReport += Int64(chunk.count)
                // A server sending more than the catalog says is broken; stop instead of filling the disk.
                if have > file.size { break }
                if sinceReport >= Self.progressStep {
                    onProgress(have)
                    sinceReport = 0
                }
            }
            try Task.checkCancellation()
        } catch {
            try? handle.close()
            throw error
        }
        try handle.close()
        onProgress(min(have, file.size))
    }

    private static func rateLimit(_ response: PackResponse) -> PackIOError {
        PackIOError("Pack service rate limit, retry after \(response.header("Retry-After") ?? "60") s")
    }

    // MARK: Transport

    /// Sends the request and returns the head with the body as a stream of chunks. Cancelling the task (or leaving the
    /// stream early) cancels the transfer. URLSession errors surface as `URLError` (`.cancelled` as cancellation).
    private func open(_ request: URLRequest) async throws -> (PackResponse, AsyncThrowingStream<Data, Error>) {
        let transfer = PackTransfer()
        let session = URLSession(configuration: makeConfiguration(), delegate: transfer, delegateQueue: nil)
        let task = session.dataTask(with: request)
        let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        continuation.onTermination = { _ in
            task.cancel()
            session.finishTasksAndInvalidate()
        }
        transfer.attach(body: continuation)
        let head: PackResponse
        do {
            head = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (waiting: CheckedContinuation<PackResponse, Error>) in
                    transfer.attach(head: waiting)
                    task.resume()
                }
            } onCancel: {
                task.cancel()
            }
        } catch {
            session.finishTasksAndInvalidate()
            if let error = error as? URLError, error.code == .cancelled { throw CancellationError() }
            throw error
        }
        return (head, stream)
    }
}

/// The delegate of one request: hands the response head to the waiting caller and the body chunks to the stream.
private final class PackTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var head: CheckedContinuation<PackResponse, Error>?
    private var body: AsyncThrowingStream<Data, Error>.Continuation?

    func attach(head: CheckedContinuation<PackResponse, Error>) {
        lock.lock()
        defer { lock.unlock() }
        self.head = head
    }

    func attach(body: AsyncThrowingStream<Data, Error>.Continuation) {
        lock.lock()
        defer { lock.unlock() }
        self.body = body
    }

    private func takeHead() -> CheckedContinuation<PackResponse, Error>? {
        lock.lock()
        defer { lock.unlock() }
        let waiting = head
        head = nil
        return waiting
    }

    private func currentBody() -> AsyncThrowingStream<Data, Error>.Continuation? {
        lock.lock()
        defer { lock.unlock() }
        return body
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            takeHead()?.resume(throwing: PackIOError("Not an HTTP response"))
            completionHandler(.cancel)
            return
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields { headers["\(key)".lowercased()] = "\(value)" }
        takeHead()?.resume(returning: PackResponse(status: http.statusCode, headers: headers))
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        _ = currentBody()?.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            if let waiting = takeHead() {
                waiting.resume(throwing: error)
            } else {
                currentBody()?.finish(throwing: error)
            }
        } else {
            takeHead()?.resume(throwing: PackIOError("Empty response"))
            currentBody()?.finish()
        }
        session.finishTasksAndInvalidate()
    }
}
