// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation
import ImageIO

/// The picture side of a contribution: only the rectified crop, as a JPEG that carries pixels and nothing else.
enum ContributionImage {
    enum Failure: Error, Equatable {
        case encodingFailed
        /// Not a JPEG ImageIO can read.
        case unreadable
        /// A metadata section survived; the upload must not go out.
        case metadataRemains(Set<String>)
    }

    /// The scan's rectified 252 × 352 crop as JPEG quality 90 (Android `ScanViewModel.jpeg`, `CardDetector.CARD_W/H`),
    /// about 20–60 KB, well under the backend's 256 KiB. Encoded without metadata and checked by `sanitized`.
    static func jpeg(fromCrop crop: CGImage, quality: Double = 0.9) throws -> Data {
        guard let encoded = ImageCodec.encodeJPEG(crop, quality: quality) else { throw Failure.encodingFailed }
        return try sanitized(encoded)
    }

    /// `jpeg` without any metadata segment, then read back with ImageIO to see that the picture still decodes and that
    /// no EXIF, GPS, TIFF, IPTC or maker dictionary is left. The strip itself is lossless: the pixels
    /// are not encoded a second time.
    static func sanitized(_ jpeg: Data) throws -> Data {
        let clean = try JpegMetadata.strip(jpeg)
        guard ImageCodec.pixelSize(of: clean) != nil else { throw Failure.unreadable }
        let left = metadataSections(in: clean)
        guard left.isEmpty else { throw Failure.metadataRemains(left) }
        return clean
    }

    /// The names of the metadata dictionaries ImageIO finds in `data` (`{Exif}`, `{GPS}`, `{TIFF}` …). The plain
    /// image properties (size, depth, color model, `{JFIF}`) don't count: they describe the pixels.
    static func metadataSections(in data: Data) -> Set<String> {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return [] }
        let sections: [CFString] = [
            kCGImagePropertyExifDictionary, kCGImagePropertyExifAuxDictionary, kCGImagePropertyGPSDictionary,
            kCGImagePropertyTIFFDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyMakerAppleDictionary,
            kCGImagePropertyMakerCanonDictionary, kCGImagePropertyMakerNikonDictionary, kCGImagePropertyMakerFujiDictionary,
            kCGImagePropertyMakerMinoltaDictionary, kCGImagePropertyMakerOlympusDictionary, kCGImagePropertyMakerPentaxDictionary,
            kCGImageProperty8BIMDictionary, kCGImagePropertyDNGDictionary,
        ]
        return Set(sections.filter { properties[$0] != nil }.map { $0 as String })
    }
}

/// What the queue runs on every crop it takes: the lossless strip, plus the ImageIO read-back on the device.
enum ContributionJPEG {
    static func sanitized(_ jpeg: Data) throws -> Data { try ContributionImage.sanitized(jpeg) }
}
