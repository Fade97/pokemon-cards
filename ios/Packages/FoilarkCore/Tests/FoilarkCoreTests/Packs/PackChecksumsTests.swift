// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import XCTest
@testable import FoilarkCore

final class PackChecksumsTests: XCTestCase {
    private let bytes = Data("abc".utf8)
    private let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

    func testKnownSHA256VectorsAndPaddingBoundary() {
        XCTAssertEqual(PackChecksums.sha256Hex(bytes), abc)
        XCTAssertEqual(PackChecksums.sha256Hex(Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(PackChecksums.sha256Hex(Data(repeating: 97, count: 56)),
                       "b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a")
    }

    func testMatchingChecksumPassesCaseInsensitively() throws {
        try PackChecksums.verify(file: "index.bin", bytes: bytes, expected: abc)
        try PackChecksums.verify(file: "index.bin", bytes: bytes, expected: " " + abc.uppercased())
    }

    func testMismatchNamesTheFile() {
        XCTAssertThrowsError(try PackChecksums.verify(file: "index.bin", bytes: bytes, expected: "bad")) {
            XCTAssertTrue(($0 as? PackIntegrityException)?.message.contains("index.bin") == true)
        }
    }

    func testMissingChecksumFails() {
        for expected in [nil, "", "  "] as [String?] {
            XCTAssertThrowsError(try PackChecksums.verify(file: "index.bin", bytes: bytes, expected: expected))
        }
    }

    func testStreamedChecksumMatchesKnownVector() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(repeating: 97, count: 100_000).write(to: url)
        XCTAssertEqual(try PackChecksums.sha256Hex(file: url),
                       "6d1cf22d7cc09b085dfc25ee1a1f3ae0265804c607bc2074ad253bcc82fd81ee")
    }

    func testMemoryAndFileHashesAgreeAcrossSeveralChunks() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var payload = Data((0..<131_072).map { UInt8(truncatingIfNeeded: $0) })
        payload.append(contentsOf: "foilark".utf8)
        try payload.write(to: url)
        let digest = "0c07acea8ca9cc948fba9e150beb1bc7befedfee01dd0233e408821cb2cf4e25"
        XCTAssertEqual(PackChecksums.sha256Hex(payload), digest)
        XCTAssertEqual(try PackChecksums.sha256Hex(file: url), digest)
    }

    func testGzipReadsFixedDynamicAndStoredBlocks() throws {
        let fixed = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAACA3PLz8xJLMpWKEhMzuYCAE/37dUNAAAA"))
        let dynamic = try XCTUnwrap(Data(base64Encoded:
            "H4sIAAAAAAACA+3LwQmAMAwF0LtT/AWEXL27SKihFG0ISXF+95D/7i+03WiaV6HeYxcRpD2mZacug+s0jKndEDl8De+1BQ8PDw8PD8+vzwcYRW4VIAgAAA=="))
        let expanded = Data(String(repeating: "pack cards sv9-000 releaseDate name image printings\n", count: 40).utf8)
        XCTAssertEqual(try Gzip.decode(fixed), Data("Foilark pack\n".utf8))
        XCTAssertEqual(try Gzip.decode(dynamic), expanded)
        XCTAssertEqual(try Gzip.decode(fixed + dynamic), Data("Foilark pack\n".utf8) + expanded)
        let stored = Data(repeating: 255, count: 100_000)
        XCTAssertEqual(try Gzip.decode(Gzip.encodeStored(stored)), stored)
        XCTAssertEqual(try Gzip.decode(Gzip.encodeStored(Data())), Data())
    }

    func testTruncatedMembersAndBadTrailersAreRefused() {
        let valid = Gzip.encodeStored(bytes)
        XCTAssertThrowsError(try Gzip.decode(valid.dropLast()))
        var bad = valid
        bad[bad.count - 8] ^= 1
        XCTAssertThrowsError(try Gzip.decode(bad))
        XCTAssertThrowsError(try Gzip.decode(Data()))
    }
}
