// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why a card image did not arrive. The UI shows the placeholder for all of them.
enum CardImageError: Error, Equatable {
    case invalidURL(String)
    /// The CDN answered with something other than 2xx.
    case http(Int)
    /// 200, but the body is empty or not an image (a captive portal's page, say).
    case notAnImage
}

/// Card images and the user's own photos behind the FoilarkCore `ImageCache` contract: the TCGdex CDN through the
/// disk cache (Android: Coil + `OkHttpNetworkFetcherFactory` + `DiskCache`) and the photos of copies in the
/// `ScanImageStore`. Bytes stay encoded; decoding and downsampling are `CardImageLoader`'s job.
///
/// One download per URL at a time: a screen of 40 cards asking for the same set logo, or the grid and the detail
/// screen asking for one card, share a request.
final class CardImageService: ImageCache {
    private let session: URLSession
    private let disk: DiskImageCache
    private let scans: ScanImageStore
    private let downloads = Deduplicator<Data>()
    /// Bumped when a photo is replaced or deleted; the `CardImageLoader` keys decoded photos by it.
    let photoVersions = PhotoVersions()

    init(session: URLSession = CardImageService.makeSession(), disk: DiskImageCache, scans: ScanImageStore) {
        self.session = session
        self.disk = disk
        self.scans = scans
    }

    /// The app's instance: `Caches/card_images` (250 MB) and `Application Support/scans`.
    static func makeDefault() -> CardImageService {
        CardImageService(disk: DiskImageCache(directory: DiskImageCache.defaultDirectory()),
                         scans: ScanImageStore(directory: ScanImageStore.defaultDirectory()))
    }

    /// No URL cache of its own: the disk cache is the cache, and every byte is stored once. Images are public CDN
    /// files, so no cookies, credentials or other state go along.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: configuration)
    }

    // MARK: ImageCache

    /// Only the catalog's image CDN: an `imageUrl` restored from a backup file can name any address, and the app must
    /// not fetch from it (review d5a); such a card shows the placeholder.
    func cardImage(url: String) async throws -> Data {
        guard let remote = URL(string: url), CardImageOrigin.allows(remote) else { throw CardImageError.invalidURL(url) }
        if let cached = await disk.data(forKey: url) { return cached }
        let session = session
        let disk = disk
        return try await downloads.value(for: url) {
            // Another caller may have finished the same download between the first check and here.
            if let cached = await disk.data(forKey: url) { return cached }
            var request = URLRequest(url: remote)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            // A redirect off the CDN is not followed: the 3xx answer then fails the status check below.
            let (data, response) = try await session.data(for: request, delegate: CardImageRedirectGuard())
            guard let http = response as? HTTPURLResponse else { throw CardImageError.notAnImage }
            guard (200..<300).contains(http.statusCode) else { throw CardImageError.http(http.statusCode) }
            guard ImageBytes.looksLikeImage(data) else { throw CardImageError.notAnImage }
            await disk.store(data, forKey: url)
            return data
        }
    }

    func cachedCardImage(url: String) async -> Data? {
        await disk.data(forKey: url)
    }

    func observeCopiesWithPhoto() -> AsyncStream<Set<String>> {
        scans.copiesWithPhoto()
    }

    func scan(copyUuid: String) async -> Data? {
        await scans.data(copyUuid: copyUuid)
    }

    func saveScan(copyUuid: String, jpeg: Data) async throws {
        try await scans.save(copyUuid: copyUuid, jpeg: jpeg)
        photoVersions.bump(copyUuid)
    }

    func deleteScan(copyUuid: String) async throws {
        try await scans.delete(copyUuid: copyUuid)
        photoVersions.bump(copyUuid)
    }
}

/// Where card images may come from: the TCGdex image CDN that the language packs and the price API name, over HTTPS.
enum CardImageOrigin {
    static let hosts: Set<String> = ["assets.tcgdex.net"]

    static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return hosts.contains(host) && url.user == nil && url.password == nil
    }
}

/// Follows a redirect only while it stays on `CardImageOrigin`.
final class CardImageRedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(CardImageOrigin.allows(request.url) ? request : nil)
    }
}
