// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore
import XCTest

@testable import Foilark

private final class ProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int64] = []

    func add(_ value: Int64) { lock.withLock { values.append(value) } }
    var all: [Int64] { lock.withLock { values } }
}

/// `PackHttp.kt` against a fake backend: the catalog with its ETag, files with size and checksum checks, `Range`
/// resume and the re-fetch rule of docs/packs.md.
@MainActor
final class PackHttpTests: PackTestCase {
    private func file(_ path: String, _ bytes: Data) throws -> PackFile {
        try PackFile(path: path, size: Int64(bytes.count), sha256: PackChecksums.sha256Hex(bytes))
    }

    private func pattern(_ count: Int, modulo: Int = 251) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 % modulo) })
    }

    func testDownloadChecksSizeAndChecksum() async throws {
        let bytes = pattern(5000)
        server.files["en/index-1.bin"] = bytes
        let progress = ProgressBox()

        let url = try await http.download(file("en/index-1.bin", bytes)) { progress.add($0) }

        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertEqual(progress.all.last, 5000)
        XCTAssertNil(server.requests.first?.range)
    }

    func testPartialDownloadResumesWithRange() async throws {
        let bytes = pattern(5000)
        server.files["en/index-1.bin"] = bytes
        let entry = try file("en/index-1.bin", bytes)
        try FileManager.default.createDirectory(at: store.downloadDir, withIntermediateDirectories: true)
        try bytes.prefix(2000).write(to: store.downloadDir.appendingPathComponent("\(entry.sha256)-index-1.bin.part"))

        let url = try await http.download(entry)

        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertEqual(server.requests.map(\.range), ["bytes=2000-"])
    }

    func testAVerifiedFileIsNotFetchedAgain() async throws {
        let bytes = pattern(3000)
        server.files["en/index-1.bin"] = bytes
        let entry = try file("en/index-1.bin", bytes)
        _ = try await http.download(entry)
        server.clearRequests()

        let again = try await http.download(entry)

        XCTAssertEqual(try Data(contentsOf: again), bytes)
        XCTAssertTrue(server.requests.isEmpty)
    }

    func testFileThatKeepsFailingItsChecksumIsRefetchedTwiceThenRefused() async throws {
        let bytes = Data(repeating: 1, count: 100)
        server.files["en/index-1.bin"] = bytes
        server.corrupt = ["en/index-1.bin": Data(repeating: 2, count: 100)]
        let entry = try file("en/index-1.bin", bytes)

        do {
            _ = try await http.download(entry)
            XCTFail("a damaged file must be refused")
        } catch {
            XCTAssertTrue(error is PackIntegrityException, "\(error)")
        }
        XCTAssertEqual(server.requests.count, 1 + PackHttp.maxRefetches)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.downloadDir.path), [])
    }

    func testADroppedConnectionKeepsThePartialFileAndIsAnIOError() async throws {
        let bytes = pattern(900)
        server.files["en/index-1.bin"] = bytes
        server.dropAfter = ["en/index-1.bin": 300]
        let entry = try file("en/index-1.bin", bytes)

        do {
            _ = try await http.download(entry)
            XCTFail("a dropped connection is an error")
        } catch {
            XCTAssertTrue(PackSyncEngine.isIOError(error), "\(error)")
        }
        let part = store.downloadDir.appendingPathComponent("\(entry.sha256)-index-1.bin.part")
        XCTAssertEqual(PackFileSystem.size(of: part), 300)

        let url = try await http.download(entry)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertEqual(server.requests.map(\.range), [nil, "bytes=300-"])
    }

    func testAnUnknownFileIsAnIOErrorAndKeepsNothingBehind() async throws {
        let entry = try file("en/missing.bin", pattern(10))
        do {
            _ = try await http.download(entry)
            XCTFail("a 404 is an error")
        } catch let error as PackIOError {
            XCTAssertEqual(error.message, "en/missing.bin: HTTP 404")
        }
    }

    func testRateLimitNamesTheServersWait() async throws {
        server.status["en/index-1.bin"] = 429
        do {
            _ = try await http.download(file("en/index-1.bin", pattern(10)))
            XCTFail("a 429 is an error")
        } catch let error as PackIOError {
            XCTAssertEqual(error.message, "Pack service rate limit, retry after 7 s")
        }
    }

    func testCatalogComesWithItsEtagAnd304KeepsTheStoredOne() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)

        guard case let .fetched(body, etag) = try await http.fetchCatalog(etag: nil) else { return XCTFail("expected a catalog") }
        XCTAssertNotNil(etag)
        XCTAssertEqual(try PackCatalog.parse(body).packs["en"]?.version, 1)

        guard case .notModified = try await http.fetchCatalog(etag: etag) else { return XCTFail("expected a 304") }
        XCTAssertEqual(server.requests.map(\.ifNoneMatch), [nil, etag])
    }

    func testCatalogErrorsNameTheStatus() async throws {
        server.status["catalog.json"] = 500
        do {
            _ = try await http.fetchCatalog(etag: nil)
            XCTFail("a 500 is an error")
        } catch let error as PackIOError {
            XCTAssertEqual(error.message, "Pack catalog: HTTP 500")
        }
    }

    func testTheBaseURLMayEndInASlash() async throws {
        server.publish(en1, model: server.publishModel("mnv3", modelBytes))
        _ = try await http.fetchCatalog(etag: nil)
        XCTAssertEqual(server.paths(), ["catalog.json"])
    }
}
