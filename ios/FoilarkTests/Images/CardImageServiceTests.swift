// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Counts concurrent callers that arrive during a download, for the de-duplication test.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func increment() {
        lock.lock()
        value += 1
        lock.unlock()
    }
    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

/// `CardImageService` against a scripted CDN: the download, the disk cache in front of it, request de-duplication, and
/// what is never cached.
final class CardImageServiceTests: XCTestCase {
    private let url = "https://assets.tcgdex.net/en/sv/sv03.5/025/low.webp"
    /// `RIFF` size `WEBP` and some payload: all `ImageBytes` looks at.
    private let webp = Data("RIFF".utf8) + Data([0x20, 0, 0, 0]) + Data("WEBPVP8 ".utf8) + Data(repeating: 9, count: 40)

    private func makeService(maxBytes: Int = 10_000) -> (CardImageService, URL) {
        addTeardownBlock { ScriptedURLProtocol.uninstall() }
        let directory = makeCacheTestDirectory()
        let service = CardImageService(
            session: ScriptedURLProtocol.makeSession(),
            disk: DiskImageCache(directory: directory.appendingPathComponent("card_images"), maxBytes: maxBytes),
            scans: ScanImageStore(directory: directory.appendingPathComponent("scans"))
        )
        return (service, directory)
    }

    func testTheFirstCallDownloadsAndTheSecondComesFromTheDiskCache() async throws {
        let body = webp
        ScriptedURLProtocol.install { _ in .status(200, headers: ["Content-Type": "image/webp"], body: body) }
        let (service, _) = makeService()

        let before = await service.cachedCardImage(url: url)
        XCTAssertNil(before, "nothing is downloaded by asking the cache")

        let first = try await service.cardImage(url: url)
        let second = try await service.cardImage(url: url)
        XCTAssertEqual(first, webp)
        XCTAssertEqual(second, webp)
        XCTAssertEqual(ScriptedURLProtocol.requests.count, 1)
        let request = try XCTUnwrap(ScriptedURLProtocol.requests.first)
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.url.absoluteString, url)
        XCTAssertNil(request.header("Authorization"), "a public CDN file: no credentials go along")
        XCTAssertNil(request.header("Cookie"))
        let cached = await service.cachedCardImage(url: url)
        XCTAssertEqual(cached, webp)
    }

    func testConcurrentRequestsForOneImageShareOneDownload() async throws {
        let body = webp
        ScriptedURLProtocol.install { _ in ScriptedURLProtocol.Answer(status: 200, body: body, delay: 0.3) }
        let (service, _) = makeService()

        let results = try await withThrowingTaskGroup(of: Data.self) { group in
            for _ in 0..<8 { group.addTask { [url] in try await service.cardImage(url: url) } }
            var all: [Data] = []
            for try await data in group { all.append(data) }
            return all
        }

        XCTAssertEqual(results.count, 8)
        XCTAssertTrue(results.allSatisfy { $0 == webp })
        XCTAssertEqual(ScriptedURLProtocol.requests.count, 1, "eight callers, one request")
    }

    func testDifferentImagesAreDifferentRequests() async throws {
        let body = webp
        ScriptedURLProtocol.install { _ in .status(200, body: body) }
        let (service, _) = makeService()
        _ = try await service.cardImage(url: url)
        _ = try await service.cardImage(url: url.replacingOccurrences(of: "low", with: "high"))
        XCTAssertEqual(ScriptedURLProtocol.requests.count, 2)
    }

    func testOfflineAndNotCachedThrowsAndOfflineWithACachedImageStillWorks() async throws {
        let body = webp
        let online = Counter()
        ScriptedURLProtocol.install { _ in
            online.increment()
            throw URLError(.notConnectedToInternet)
        }
        let (service, _) = makeService()
        do {
            _ = try await service.cardImage(url: url)
            XCTFail("offline and not cached must throw")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
        }
        let after = await service.cachedCardImage(url: url)
        XCTAssertNil(after, "a failed download leaves nothing behind")

        ScriptedURLProtocol.install { _ in .status(200, body: body) }
        _ = try await service.cardImage(url: url) // back online: downloaded once

        ScriptedURLProtocol.install { _ in throw URLError(.notConnectedToInternet) } // offline again
        let offline = try await service.cardImage(url: url)
        XCTAssertEqual(offline, webp)
        XCTAssertEqual(ScriptedURLProtocol.requests.count, 0, "served from the disk cache, no request made")
        XCTAssertEqual(online.count, 1)
    }

    func testAnErrorStatusAndANonImageBodyAreNotCached() async throws {
        let (service, _) = makeService()

        ScriptedURLProtocol.install { _ in .status(404) }
        do {
            _ = try await service.cardImage(url: url)
            XCTFail("404 must throw")
        } catch {
            XCTAssertEqual(error as? CardImageError, .http(404))
        }

        // A captive portal answers 200 with a page.
        ScriptedURLProtocol.install { _ in .status(200, headers: ["Content-Type": "text/html"], body: Data("<html>Wi-Fi login</html>".utf8)) }
        do {
            _ = try await service.cardImage(url: url)
            XCTFail("HTML must not pass as an image")
        } catch {
            XCTAssertEqual(error as? CardImageError, .notAnImage)
        }
        let cached = await service.cachedCardImage(url: url)
        XCTAssertNil(cached)
    }

    // Review d5a: a backup's `imageUrl` can name any address; only the TCGdex CDN is fetched, redirects included.
    func testOnlyTheCatalogImageOriginIsFetched() async {
        ScriptedURLProtocol.install { _ in .status(200) }
        let (service, _) = makeService()
        for foreign in [
            "https://evil.example/x.webp", "http://assets.tcgdex.net/en/x.webp", "https://assets.tcgdex.net.evil.example/x.webp",
            "https://user:pw@assets.tcgdex.net/x.webp", "https://192.168.1.1/x.webp",
        ] {
            do {
                _ = try await service.cardImage(url: foreign)
                XCTFail("\(foreign) must not be fetched")
            } catch {
                XCTAssertEqual(error as? CardImageError, .invalidURL(foreign))
            }
        }
        XCTAssertTrue(ScriptedURLProtocol.requests.isEmpty)
        XCTAssertTrue(CardImageOrigin.allows(URL(string: url)))
        XCTAssertTrue(CardImageOrigin.allows(URL(string: "https://ASSETS.tcgdex.net/en/x.webp")))
    }

    func testARedirectOffTheCdnIsNotFollowed() {
        let guardDelegate = CardImageRedirectGuard()
        let task = URLSession.shared.dataTask(with: URL(string: url)!)
        let response = HTTPURLResponse(url: URL(string: url)!, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: nil)!
        final class Box: @unchecked Sendable { var request: URLRequest? }
        func follow(_ target: String) -> URLRequest? {
            let followed = Box()
            guardDelegate.urlSession(
                .shared, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: URL(string: target)!)
            ) { followed.request = $0 }
            return followed.request
        }
        XCTAssertNil(follow("https://evil.example/x.webp"))
        XCTAssertNotNil(follow("https://assets.tcgdex.net/en/other.webp"))
    }

    func testAnInvalidUrlThrowsWithoutARequest() async {
        ScriptedURLProtocol.install { _ in .status(200) }
        let (service, _) = makeService()
        for bad in ["", "not a url", "ftp://assets.tcgdex.net/x.webp", "file:///etc/passwd"] {
            do {
                _ = try await service.cardImage(url: bad)
                XCTFail("\(bad) must throw")
            } catch {
                XCTAssertEqual(error as? CardImageError, .invalidURL(bad))
            }
        }
        XCTAssertTrue(ScriptedURLProtocol.requests.isEmpty)
    }

    func testTheDiskLimitEvictsOlderImagesAcrossDownloads() async throws {
        let body = webp // 56 bytes
        ScriptedURLProtocol.install { _ in .status(200, body: body) }
        let (service, _) = makeService(maxBytes: 130) // two images fit, three do not
        let urls = (1...3).map { "https://assets.tcgdex.net/en/sv/sv03.5/00\($0)/low.webp" }
        for u in urls { _ = try await service.cardImage(url: u) }

        let first = await service.cachedCardImage(url: urls[0])
        let last = await service.cachedCardImage(url: urls[2])
        XCTAssertNil(first, "the first image was the least recently used")
        XCTAssertNotNil(last)
    }

    // MARK: Own photos

    func testOwnPhotosAreSavedReplacedObservedAndDeleted() async throws {
        let (service, directory) = makeService()
        let photoDirectory = directory.appendingPathComponent("scans")
        var changes = service.observeCopiesWithPhoto().makeAsyncIterator()
        let initial = await changes.next()
        XCTAssertEqual(initial, [])

        let none = await service.scan(copyUuid: "u1")
        XCTAssertNil(none)
        try await service.saveScan(copyUuid: "u1", jpeg: Data([1, 2, 3]))
        let afterSave = await changes.next()
        XCTAssertEqual(afterSave, ["u1"])
        let saved = await service.scan(copyUuid: "u1")
        XCTAssertEqual(saved, Data([1, 2, 3]))

        try await service.saveScan(copyUuid: "u1", jpeg: Data([4, 5]))
        let replaced = await service.scan(copyUuid: "u1")
        XCTAssertEqual(replaced, Data([4, 5]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: photoDirectory.appendingPathComponent("u1.jpg.tmp").path))
        _ = await changes.next()

        try await service.deleteScan(copyUuid: "u1")
        let afterDelete = await changes.next()
        XCTAssertEqual(afterDelete, [])
        let gone = await service.scan(copyUuid: "u1")
        XCTAssertNil(gone)
        try await service.deleteScan(copyUuid: "never-there") // deleting nothing is fine
    }

    func testAPhotoFromAnEarlierRunIsFoundAndATempFileIsNot() async throws {
        let directory = makeCacheTestDirectory().appendingPathComponent("scans")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: directory.appendingPathComponent("old.jpg"))
        try Data("half".utf8).write(to: directory.appendingPathComponent("broken.jpg.tmp"))

        let store = ScanImageStore(directory: directory)
        let uuids = await store.uuidsWithPhoto()
        XCTAssertEqual(uuids, ["old"])
        let photo = await store.data(copyUuid: "old")
        XCTAssertEqual(photo, Data("x".utf8))
        let tempFile = await store.data(copyUuid: "broken")
        XCTAssertNil(tempFile)
    }

    func testReplacingOrDeletingAPhotoBumpsItsVersionForTheDecodedImageCache() async throws {
        let (service, _) = makeService()
        XCTAssertEqual(service.photoVersions.version(of: "u1"), 0)
        try await service.saveScan(copyUuid: "u1", jpeg: Data([1]))
        XCTAssertEqual(service.photoVersions.version(of: "u1"), 1)
        try await service.deleteScan(copyUuid: "u1")
        XCTAssertEqual(service.photoVersions.version(of: "u1"), 2)
        XCTAssertEqual(service.photoVersions.version(of: "u2"), 0)
    }

    func testImageBytesRecognisesWebpJpegAndPngOnly() {
        XCTAssertTrue(ImageBytes.looksLikeImage(webp))
        XCTAssertTrue(ImageBytes.looksLikeImage(Data([0xFF, 0xD8, 0xFF, 0xE0] + [UInt8](repeating: 0, count: 12))))
        XCTAssertTrue(ImageBytes.looksLikeImage(Data([0x89, 0x50, 0x4E, 0x47] + [UInt8](repeating: 0, count: 12))))
        XCTAssertFalse(ImageBytes.looksLikeImage(Data()))
        XCTAssertFalse(ImageBytes.looksLikeImage(Data("<!doctype html><html>".utf8)))
        XCTAssertFalse(ImageBytes.looksLikeImage(Data("RIFF".utf8) + Data([0, 0, 0, 0]) + Data("WAVEfmt ".utf8)))
    }
}
