// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@testable import Foilark

/// A clock the tests move by hand, so "least recently used" does not depend on file system time stamps' resolution.
final class CacheTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: TimeInterval

    init(start: TimeInterval = 1_000_000) { seconds = start }

    /// Each call is one second later than the one before.
    func tick() -> Date {
        lock.lock()
        defer { lock.unlock() }
        seconds += 1
        return Date(timeIntervalSince1970: seconds)
    }
}

extension XCTestCase {
    /// An empty directory of its own, removed when the test ends.
    func makeCacheTestDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FoilarkTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}

final class DiskImageCacheTests: XCTestCase {
    private func bytes(_ count: Int, _ value: UInt8 = 7) -> Data { Data(repeating: value, count: count) }

    private func makeCache(max: Int, directory: URL? = nil, clock: CacheTestClock = CacheTestClock()) -> (DiskImageCache, URL, CacheTestClock) {
        let directory = directory ?? makeCacheTestDirectory().appendingPathComponent("card_images")
        return (DiskImageCache(directory: directory, maxBytes: max, clock: { clock.tick() }), directory, clock)
    }

    func testAMissIsNilAndAHitReturnsTheBytes() async {
        let (cache, _, _) = makeCache(max: 1000)
        let missed = await cache.data(forKey: "https://x/a/low.webp")
        XCTAssertNil(missed)
        await cache.store(bytes(10, 1), forKey: "https://x/a/low.webp")
        let hit = await cache.data(forKey: "https://x/a/low.webp")
        XCTAssertEqual(hit, bytes(10, 1))
        let other = await cache.data(forKey: "https://x/a/high.webp")
        XCTAssertNil(other, "the key is the whole URL: the other quality is another image")
    }

    func testTheLeastRecentlyUsedEntryGoesFirst() async {
        let (cache, _, _) = makeCache(max: 100)
        await cache.store(bytes(40, 1), forKey: "a")
        await cache.store(bytes(40, 2), forKey: "b")
        _ = await cache.data(forKey: "a") // reading a makes b the oldest
        await cache.store(bytes(40, 3), forKey: "c") // 120 > 100

        let a = await cache.data(forKey: "a")
        let b = await cache.data(forKey: "b")
        let c = await cache.data(forKey: "c")
        XCTAssertNotNil(a)
        XCTAssertNil(b, "b was the least recently used")
        XCTAssertNotNil(c)
        let size = await cache.sizeInBytes
        XCTAssertEqual(size, 80)
    }

    func testEvictsUntilTheCacheFitsAndKeepsTheNewestEntry() async {
        let (cache, _, _) = makeCache(max: 100)
        for key in ["a", "b", "c", "d"] { await cache.store(bytes(30), forKey: key) }
        // 4 × 30 = 120 > 100 after d: a goes, 90 left.
        let count = await cache.entryCount
        XCTAssertEqual(count, 3)
        let a = await cache.data(forKey: "a")
        let d = await cache.data(forKey: "d")
        XCTAssertNil(a)
        XCTAssertNotNil(d)

        await cache.store(bytes(95), forKey: "big") // everything else has to make room
        let remaining = await cache.entryCount
        XCTAssertEqual(remaining, 1)
        let big = await cache.data(forKey: "big")
        XCTAssertNotNil(big)
    }

    func testAnEntryLargerThanTheWholeCacheIsNotStored() async {
        let (cache, directory, _) = makeCache(max: 50)
        await cache.store(bytes(10), forKey: "small")
        await cache.store(bytes(51), forKey: "huge")
        let huge = await cache.data(forKey: "huge")
        let small = await cache.data(forKey: "small")
        XCTAssertNil(huge)
        XCTAssertNotNil(small, "a refused entry does not push the others out")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        XCTAssertEqual(files.count, 1)
    }

    func testStoringAKeyAgainReplacesItAndCountsItsSizeOnce() async {
        let (cache, _, _) = makeCache(max: 1000)
        await cache.store(bytes(30, 1), forKey: "a")
        await cache.store(bytes(50, 2), forKey: "a")
        let size = await cache.sizeInBytes
        let hit = await cache.data(forKey: "a")
        XCTAssertEqual(size, 50)
        XCTAssertEqual(hit, bytes(50, 2))
    }

    func testTheOrderAndTheEntriesSurviveARestart() async {
        let (first, directory, clock) = makeCache(max: 1000)
        await first.store(bytes(40, 1), forKey: "old")
        await first.store(bytes(40, 2), forKey: "new")
        _ = await first.data(forKey: "old") // old is now the newer of the two

        // A new process: same directory, smaller limit. The index is read from the directory.
        let second = DiskImageCache(directory: directory, maxBytes: 50, clock: { clock.tick() })
        let size = await second.sizeInBytes
        XCTAssertEqual(size, 40, "trimmed to the limit when the index is read")
        let old = await second.data(forKey: "old")
        let new = await second.data(forKey: "new")
        XCTAssertNotNil(old, "read last, so kept")
        XCTAssertNil(new)
    }

    func testAFileTheSystemRemovedIsAMissAndForgotten() async throws {
        let (cache, directory, _) = makeCache(max: 1000)
        await cache.store(bytes(10), forKey: "a")
        let name = DiskImageCache.fileName(for: "a")
        try FileManager.default.removeItem(at: directory.appendingPathComponent(name))

        let hit = await cache.data(forKey: "a")
        XCTAssertNil(hit)
        let size = await cache.sizeInBytes
        XCTAssertEqual(size, 0)
        let contains = await cache.contains(key: "a")
        XCTAssertFalse(contains)
    }

    func testRemoveAndRemoveAll() async {
        let (cache, directory, _) = makeCache(max: 1000)
        await cache.store(bytes(10), forKey: "a")
        await cache.store(bytes(10), forKey: "b")
        await cache.remove(key: "a")
        let a = await cache.data(forKey: "a")
        let b = await cache.data(forKey: "b")
        XCTAssertNil(a)
        XCTAssertNotNil(b)
        await cache.removeAll()
        let count = await cache.entryCount
        XCTAssertEqual(count, 0)
        XCTAssertEqual(((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).count, 0)
    }

    func testFileNamesAreFlatAndStable() {
        let name = DiskImageCache.fileName(for: "https://assets.tcgdex.net/en/sv/sv03.5/025/low.webp")
        XCTAssertEqual(name, DiskImageCache.fileName(for: "https://assets.tcgdex.net/en/sv/sv03.5/025/low.webp"))
        XCTAssertNotEqual(name, DiskImageCache.fileName(for: "https://assets.tcgdex.net/en/sv/sv03.5/025/high.webp"))
        XCTAssertFalse(name.contains("/"))
        XCTAssertTrue(name.hasSuffix(".img"))
        XCTAssertEqual(name.count, 64 + 4)
    }

    func testTheDefaultDirectoryIsBelowCachesAndTheLimitIsAndroids250MB() {
        XCTAssertEqual(DiskImageCache.defaultMaxBytes, 250 * 1024 * 1024)
        XCTAssertEqual(DiskImageCache.defaultDirectory().lastPathComponent, "card_images")
    }
}
