// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@testable import Foilark

/// android `ContributionsTest.metadataSegmentsAreStrippedAndTheImageKept`, plus the malformed cases.
final class JpegMetadataTests: XCTestCase {
    func testMetadataSegmentsAreStrippedAndTheImageKept() throws {
        XCTAssertTrue(try JpegMetadata.hasMetadata(jpegWithMetadataFixture))
        let clean = try JpegMetadata.strip(jpegWithMetadataFixture)
        XCTAssertFalse(try JpegMetadata.hasMetadata(clean))
        XCTAssertFalse(String(decoding: clean, as: UTF8.self).contains("GPS"))
        XCTAssertEqual(clean, jpegWithoutMetadataFixture, "JFIF, quantization table and the image data stay, byte for byte")
    }

    func testAJpegWithoutMetadataComesBackUnchanged() throws {
        XCTAssertEqual(try JpegMetadata.strip(jpegWithoutMetadataFixture), jpegWithoutMetadataFixture)
    }

    func testEveryApp1ToApp15AndComSegmentGoes() throws {
        for marker in UInt8(0xE1)...UInt8(0xEF) {
            let jpeg = Data([0xFF, 0xD8, 0xFF, marker, 0x00, 0x04, 0x41, 0x42, 0xFF, 0xDA, 0x00, 0x02, 0x00, 0xFF, 0xD9])
            let clean = try JpegMetadata.strip(jpeg)
            XCTAssertEqual(clean, Data([0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x02, 0x00, 0xFF, 0xD9]), "marker \(String(marker, radix: 16))")
        }
        let comment = Data([0xFF, 0xD8, 0xFF, 0xFE, 0x00, 0x04, 0x41, 0x42, 0xFF, 0xDA, 0x00, 0x02, 0x00, 0xFF, 0xD9])
        XCTAssertEqual(try JpegMetadata.strip(comment), Data([0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x02, 0x00, 0xFF, 0xD9]))
    }

    func testFillBytesBeforeAMarkerAreTolerated() throws {
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xFF, 0xE1, 0x00, 0x04, 0x41, 0x42, 0xFF, 0xDA, 0x00, 0x02, 0x00, 0xFF, 0xD9])
        XCTAssertEqual(try JpegMetadata.strip(jpeg), Data([0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x02, 0x00, 0xFF, 0xD9]))
    }

    func testBytesThatAreNotAWellFormedJpegAreRefused() {
        XCTAssertThrowsError(try JpegMetadata.strip(Data([0x89, 0x50, 0x4E, 0x47]))) { XCTAssertEqual($0 as? JpegMetadata.Failure, .notAJpeg) }
        XCTAssertThrowsError(try JpegMetadata.strip(Data())) { XCTAssertEqual($0 as? JpegMetadata.Failure, .notAJpeg) }
        // A segment longer than the file.
        XCTAssertThrowsError(try JpegMetadata.strip(Data([0xFF, 0xD8, 0xFF, 0xE1, 0x00, 0xFF, 0x41, 0x42]))) {
            XCTAssertEqual($0 as? JpegMetadata.Failure, .truncated)
        }
        // A byte where a marker should start.
        XCTAssertThrowsError(try JpegMetadata.strip(Data([0xFF, 0xD8, 0x00, 0x01, 0x02, 0x03]))) {
            XCTAssertEqual($0 as? JpegMetadata.Failure, .brokenSegment(offset: 2))
        }
        // A length below 2 cannot be a segment.
        XCTAssertThrowsError(try JpegMetadata.strip(Data([0xFF, 0xD8, 0xFF, 0xE1, 0x00, 0x01, 0x41, 0x42]))) {
            XCTAssertEqual($0 as? JpegMetadata.Failure, .truncated)
        }
    }
}
