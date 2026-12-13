// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import FoilarkCore
import ImageIO
import XCTest

@testable import Foilark

/// What reaches the backend as a picture: the rectified crop, a JPEG that carries pixels only. Verified by reading the
/// bytes back with ImageIO, which is what any viewer (and the backend's own parser) would see.
final class ContributionImageTests: XCTestCase {
    private let sensitive = ["secret-comment", "secret-lens", "secret-make", "secret-model", "secret-caption"]

    func testTheTestPhotoReallyCarriesCameraMetadata() throws {
        // A guard for the tests below: if ImageIO did not write the fixture's metadata, "clean" would prove nothing.
        let photo = TestImages.jpegWithCameraMetadata()
        let sections = ContributionImage.metadataSections(in: photo)
        XCTAssertTrue(sections.contains(kCGImagePropertyGPSDictionary as String), "\(sections)")
        XCTAssertTrue(sections.contains(kCGImagePropertyExifDictionary as String), "\(sections)")
        XCTAssertTrue(sections.contains(kCGImagePropertyTIFFDictionary as String), "\(sections)")
        XCTAssertTrue(try JpegMetadata.hasMetadata(photo))
    }

    func testSanitizedDropsEveryMetadataSectionAndKeepsThePicture() throws {
        let photo = TestImages.jpegWithCameraMetadata(width: 252, height: 352)

        let clean = try ContributionImage.sanitized(photo)

        XCTAssertEqual(ContributionImage.metadataSections(in: clean), [], "read back with ImageIO: no EXIF, GPS, TIFF or IPTC")
        XCTAssertFalse(try JpegMetadata.hasMetadata(clean))
        let text = String(decoding: clean, as: UTF8.self)
        for secret in sensitive { XCTAssertFalse(text.contains(secret), secret) }
        let size = try XCTUnwrap(ImageCodec.pixelSize(of: clean))
        XCTAssertEqual(size.width, 252)
        XCTAssertEqual(size.height, 352)
        XCTAssertNotNil(ImageCodec.downsample(clean, maxPixelSize: 252), "still decodes")
        XCTAssertLessThan(clean.count, photo.count)
    }

    func testAnEncodedCropIsCleanAndWithinTheBackendLimits() throws {
        // CardDetector.CARD_W × CARD_H: 252 × 352, quality 90.
        let crop = TestImages.make(width: 252, height: 352)

        let jpeg = try ContributionImage.jpeg(fromCrop: crop)

        XCTAssertEqual(ContributionImage.metadataSections(in: jpeg), [])
        XCTAssertFalse(try JpegMetadata.hasMetadata(jpeg))
        XCTAssertLessThanOrEqual(jpeg.count, 256 * 1024, "MAX_UPLOAD_BYTES of the backend")
        let size = try XCTUnwrap(ImageCodec.pixelSize(of: jpeg))
        XCTAssertEqual(Double(size.width) / Double(size.height), 63.0 / 88.0, accuracy: 0.01, "card-shaped: the backend's 0.66...0.78")
        XCTAssertEqual(Array(jpeg.prefix(3)), [0xFF, 0xD8, 0xFF])
    }

    func testSanitizedRefusesWhatIsNotAReadableJpeg() {
        XCTAssertThrowsError(try ContributionImage.sanitized(Data("GIF89a".utf8)))
        // Well-formed segments, but no picture ImageIO can decode.
        XCTAssertThrowsError(try ContributionImage.sanitized(jpegWithoutMetadataFixture)) {
            XCTAssertEqual($0 as? ContributionImage.Failure, .unreadable)
        }
    }

    func testTheQueueSendsACleanJpegWhenItRunsOnTheDeviceSanitizer() async throws {
        let directory = makeCacheTestDirectory()
        let api = FakeUploader()
        let repo = ContributionRepository(
            store: InMemoryContributionStore(), filesDir: directory, api: api, acceptedConsent: { ContributionConsent.version }
        ) // the default sanitizer: strip + ImageIO read-back
        _ = try await repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: TestImages.jpegWithCameraMetadata())

        let outcome = try await repo.processQueue()

        XCTAssertEqual(outcome, .done)
        let uploads = await api.uploads
        let sent = try XCTUnwrap(uploads.first?.jpeg)
        XCTAssertEqual(ContributionImage.metadataSections(in: sent), [])
        XCTAssertNotNil(ImageCodec.pixelSize(of: sent))
    }
}
