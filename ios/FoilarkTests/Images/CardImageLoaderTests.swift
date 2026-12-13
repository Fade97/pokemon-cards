// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// An `ImageCache` that serves canned bytes and counts the calls, so the loader's own caching can be seen.
final class CountingImageCache: ImageCache, @unchecked Sendable {
    private let lock = NSLock()
    private var cdn: [String: Data]
    private var photos: [String: Data]
    private var cdnCalls = 0
    var delay: UInt64 = 0

    init(cdn: [String: Data] = [:], photos: [String: Data] = [:]) {
        self.cdn = cdn
        self.photos = photos
    }

    var cdnCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return cdnCalls
    }

    func setPhoto(_ data: Data, for uuid: String) {
        lock.lock()
        photos[uuid] = data
        lock.unlock()
    }

    private func countCall(for url: String) -> Data? {
        lock.withLock {
            cdnCalls += 1
            return cdn[url]
        }
    }

    func cardImage(url: String) async throws -> Data {
        let data = countCall(for: url)
        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
        guard let data else { throw URLError(.notConnectedToInternet) }
        return data
    }

    func cachedCardImage(url: String) async -> Data? { cdn[url] }
    func observeCopiesWithPhoto() -> AsyncStream<Set<String>> { AsyncStream { $0.finish() } }

    private func photo(_ uuid: String) -> Data? { lock.withLock { photos[uuid] } }

    func scan(copyUuid: String) async -> Data? { photo(copyUuid) }

    func saveScan(copyUuid: String, jpeg: Data) async throws { setPhoto(jpeg, for: copyUuid) }
    func deleteScan(copyUuid: String) async throws {}
}

final class CardImageLoaderTests: XCTestCase {
    private let url = URL(string: "https://assets.tcgdex.net/en/sv/sv03.5/025/high.webp")!

    private func jpeg(_ width: Int, _ height: Int) throws -> Data {
        try XCTUnwrap(ImageCodec.encodeJPEG(TestImages.make(width: width, height: height), quality: 0.8))
    }

    func testDecodesToTheRequestedSizeAndTheSecondRequestComesFromMemory() async throws {
        let cache = CountingImageCache(cdn: [url.absoluteString: try jpeg(600, 840)])
        let loader = CardImageLoader(cache: cache)
        XCTAssertNil(loader.cachedImage(for: .cdn(url), maxPixelSize: 256))

        let image = await loader.image(for: .cdn(url), maxPixelSize: 256)
        XCTAssertEqual(try XCTUnwrap(image).cgImage.height, 256)
        XCTAssertNotNil(loader.cachedImage(for: .cdn(url), maxPixelSize: 256), "now in memory, no await needed")

        _ = await loader.image(for: .cdn(url), maxPixelSize: 256)
        XCTAssertEqual(cache.cdnCallCount, 1)
    }

    func testAnotherSizeIsAnotherMemoryEntry() async throws {
        let cache = CountingImageCache(cdn: [url.absoluteString: try jpeg(600, 840)])
        let loader = CardImageLoader(cache: cache)
        let small = await loader.image(for: .cdn(url), maxPixelSize: 128)
        let large = await loader.image(for: .cdn(url), maxPixelSize: 512)
        XCTAssertEqual(small?.cgImage.height, 128)
        XCTAssertEqual(large?.cgImage.height, 512)
        XCTAssertEqual(cache.cdnCallCount, 2)
    }

    func testConcurrentRequestsForOneImageDecodeOnce() async throws {
        let cache = CountingImageCache(cdn: [url.absoluteString: try jpeg(600, 840)])
        cache.delay = 200_000_000
        let loader = CardImageLoader(cache: cache)
        let source = CardImageSource.cdn(url)

        let results = await withTaskGroup(of: DecodedImage?.self) { group in
            for _ in 0..<6 { group.addTask { await loader.image(for: source, maxPixelSize: 256) } }
            var all: [DecodedImage?] = []
            for await image in group { all.append(image) }
            return all
        }

        XCTAssertEqual(results.compactMap { $0 }.count, 6)
        XCTAssertEqual(cache.cdnCallCount, 1)
    }

    func testNothingToShowGivesNil() async throws {
        let cache = CountingImageCache(cdn: [url.absoluteString: Data("<html>login</html>".utf8)])
        let loader = CardImageLoader(cache: cache)

        let placeholder = await loader.image(for: .placeholder, maxPixelSize: 256)
        let offline = await loader.image(for: .cdn(URL(string: "https://assets.tcgdex.net/en/other/low.webp")!), maxPixelSize: 256)
        let garbage = await loader.image(for: .cdn(url), maxPixelSize: 256)
        let noPhoto = await loader.image(for: .ownPhoto(copyUuid: "none"), maxPixelSize: 256)
        let noSize = await loader.image(for: .cdn(url), maxPixelSize: 0)

        XCTAssertNil(placeholder)
        XCTAssertNil(offline)
        XCTAssertNil(garbage)
        XCTAssertNil(noPhoto)
        XCTAssertNil(noSize)
    }

    func testAReplacedOwnPhotoIsNotServedFromMemory() async throws {
        let versions = PhotoVersions()
        let cache = CountingImageCache(photos: ["u1": try jpeg(300, 420)])
        let loader = CardImageLoader(cache: cache, photoVersions: versions)

        let first = await loader.image(for: .ownPhoto(copyUuid: "u1"), maxPixelSize: 1000)
        XCTAssertEqual(first?.cgImage.height, 420)

        cache.setPhoto(try jpeg(200, 280), for: "u1")
        versions.bump("u1") // what CardImageService.saveScan does
        XCTAssertNil(loader.cachedImage(for: .ownPhoto(copyUuid: "u1"), maxPixelSize: 1000))
        let second = await loader.image(for: .ownPhoto(copyUuid: "u1"), maxPixelSize: 1000)
        XCTAssertEqual(second?.cgImage.height, 280)
    }

    // Review d5a: a view showing an own photo learns of its replacement (its source stays the same).
    func testAPhotoRevisionIsObservedSoTheViewLoadsAgain() async throws {
        let versions = PhotoVersions()
        let loader = CardImageLoader(cache: CountingImageCache(photos: [:]), photoVersions: versions)
        var revisions = loader.revisions(for: .ownPhoto(copyUuid: "u1")).makeAsyncIterator()
        let initial = await revisions.next()
        XCTAssertEqual(initial, 0)

        versions.bump("u2") // another copy's photo: no news for this one
        versions.bump("u1")
        let replaced = await revisions.next()
        XCTAssertEqual(replaced, 1)

        var cdn = loader.revisions(for: .cdn(url)).makeAsyncIterator()
        let cdnFirst = await cdn.next()
        let cdnEnd = await cdn.next()
        XCTAssertEqual(cdnFirst, 0)
        XCTAssertNil(cdnEnd, "a CDN image never changes under its URL")
    }

    func testTheContainersLoaderSharesTheServicesPhotoVersions() throws {
        let directory = makeCacheTestDirectory()
        let service = CardImageService(
            disk: DiskImageCache(directory: directory.appendingPathComponent("card_images")),
            scans: ScanImageStore(directory: directory.appendingPathComponent("scans"))
        )
        let loader = CardImageLoader(service: service)
        let revisions = loader.revisions(for: .ownPhoto(copyUuid: "u1"))
        let expectation = expectation(description: "bumped")
        Task {
            for await revision in revisions where revision == 1 {
                expectation.fulfill()
                break
            }
        }
        service.photoVersions.bump("u1")
        wait(for: [expectation], timeout: 2)
    }
}
