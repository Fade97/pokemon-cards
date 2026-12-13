// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import FoilarkCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import Foilark

/// Pictures made on the fly, so the tests carry no binary fixtures.
enum TestImages {
    /// A `width` × `height` RGB image with a gradient, so it is not a flat colour the encoder could shrink to nothing.
    static func make(width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        for x in stride(from: 0, to: width, by: 4) {
            context.setFillColor(red: CGFloat(x) / CGFloat(width), green: 0.4, blue: 1 - CGFloat(x) / CGFloat(width), alpha: 1)
            context.fill(CGRect(x: x, y: 0, width: 4, height: height))
        }
        return context.makeImage()!
    }

    /// A JPEG that carries what a phone camera writes: orientation, GPS position, EXIF and TIFF device fields.
    static func jpegWithCameraMetadata(width: Int = 252, height: Int = 352, orientation: Int = 1) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 52.5200, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 13.4050, kCGImagePropertyGPSLongitudeRef: "E",
            ],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "secret-comment", kCGImagePropertyExifLensModel: "secret-lens"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "secret-make", kCGImagePropertyTIFFModel: "secret-model"],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCaptionAbstract: "secret-caption"],
        ]
        CGImageDestinationAddImage(destination, make(width: width, height: height), properties as CFDictionary)
        precondition(CGImageDestinationFinalize(destination))
        return data as Data
    }
}

final class ImageCodecTests: XCTestCase {
    private func jpeg(width: Int, height: Int) throws -> Data {
        try XCTUnwrap(ImageCodec.encodeJPEG(TestImages.make(width: width, height: height), quality: 0.9))
    }

    func testDownsamplesToTheTargetSizeKeepingTheAspect() throws {
        let data = try jpeg(width: 600, height: 840) // a high.webp-sized card
        let image = try XCTUnwrap(ImageCodec.downsample(data, maxPixelSize: 210))
        XCTAssertEqual(max(image.width, image.height), 210)
        XCTAssertEqual(Double(image.width) / Double(image.height), 600.0 / 840.0, accuracy: 0.02)
    }

    func testNeverScalesUp() throws {
        let data = try jpeg(width: 245, height: 342)
        let image = try XCTUnwrap(ImageCodec.downsample(data, maxPixelSize: 1200))
        XCTAssertEqual(image.height, 342)
        XCTAssertEqual(image.width, 245)
    }

    func testTheExifOrientationIsApplied() throws {
        // Orientation 6: the pixels are stored sideways and shown rotated, so a 100 × 60 file is 60 × 100 upright.
        let data = TestImages.jpegWithCameraMetadata(width: 100, height: 60, orientation: 6)
        let image = try XCTUnwrap(ImageCodec.downsample(data, maxPixelSize: 1000))
        XCTAssertEqual(image.width, 60)
        XCTAssertEqual(image.height, 100)
    }

    func testReadsThePixelSizeWithoutDecoding() throws {
        let data = try jpeg(width: 120, height: 168)
        let size = try XCTUnwrap(ImageCodec.pixelSize(of: data))
        XCTAssertEqual(size.width, 120)
        XCTAssertEqual(size.height, 168)
        XCTAssertNil(ImageCodec.pixelSize(of: Data("not an image".utf8)))
    }

    func testBytesThatAreNotAnImageGiveNothing() {
        XCTAssertNil(ImageCodec.downsample(Data("<html></html>".utf8), maxPixelSize: 100))
        XCTAssertNil(ImageCodec.downsample(Data(), maxPixelSize: 100))
        XCTAssertNil(ImageCodec.downsample(Data([0xFF, 0xD8, 0xFF]), maxPixelSize: 0))
    }

    func testAnImportedPhotoIsAtMost1200PxAndCarriesNoLocation() throws {
        let photo = TestImages.jpegWithCameraMetadata(width: 3000, height: 2000, orientation: 1)
        XCTAssertTrue(ContributionImage.metadataSections(in: photo).contains(kCGImagePropertyGPSDictionary as String))

        let stored = try ScanPhotoImport.jpeg(fromImageData: photo)

        let size = try XCTUnwrap(ImageCodec.pixelSize(of: stored))
        XCTAssertEqual(max(size.width, size.height), 1200)
        XCTAssertFalse(ContributionImage.metadataSections(in: stored).contains(kCGImagePropertyGPSDictionary as String), "the re-encode drops the location")
        let text = String(decoding: stored, as: UTF8.self)
        for secret in ["secret-comment", "secret-lens", "secret-make", "secret-model", "secret-caption"] {
            XCTAssertFalse(text.contains(secret), secret)
        }
        XCTAssertThrowsError(try ScanPhotoImport.jpeg(fromImageData: Data("nope".utf8)))
    }

    func testMaxPixelSizeFollowsTheViewInStepsOf64() {
        XCTAssertEqual(CachedCardImage<EmptyView>.maxPixelSize(for: CGSize(width: 90, height: 126), scale: 3), 384) // 378 → 384
        XCTAssertEqual(CachedCardImage<EmptyView>.maxPixelSize(for: CGSize(width: 90, height: 126), scale: 2), 256) // 252 → 256
        XCTAssertEqual(CachedCardImage<EmptyView>.maxPixelSize(for: CGSize(width: 1, height: 1), scale: 1), 64)
        XCTAssertEqual(CachedCardImage<EmptyView>.maxPixelSize(for: CGSize(width: 600, height: 840), scale: 3), 1200, "capped")
        XCTAssertEqual(CachedCardImage<EmptyView>.maxPixelSize(for: .zero, scale: 3), 0, "not laid out yet")
    }
}
