// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A decoded, downsampled card image. `CGImage` is immutable once made, which is why handing it between tasks is safe.
struct DecodedImage: @unchecked Sendable {
    let cgImage: CGImage

    /// Bytes the decoded bitmap holds, the cost the memory cache counts.
    var cost: Int { cgImage.bytesPerRow * cgImage.height }
}

/// ImageIO helpers: header sniffing, downsampling and JPEG encoding. Android decodes with Coil/`ImageDecoder`; on iOS
/// ImageIO reads WebP (iOS 14+), JPEG and PNG, and its thumbnail call decodes straight to the target size, so a 600 px
/// image shown in a 90 pt cell never exists at full size in memory.
enum ImageCodec {
    /// Width and height from the file header, without decoding the pixels.
    static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        return pixelSize(of: source)
    }

    private static func pixelSize(of source: CGImageSource) -> (width: Int, height: Int)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { return nil }
        return (width, height)
    }

    /// The image with its longer side at most `maxPixelSize`, never scaled up. The EXIF orientation is applied, so the
    /// result is upright. Decoded now (not on first draw), so the work happens on the caller's background task.
    static func downsample(_ data: Data, maxPixelSize: Int) -> CGImage? {
        guard maxPixelSize > 0,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let size = pixelSize(of: source) else { return nil }
        let target = min(maxPixelSize, max(size.width, size.height))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: target,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// A JPEG of `image` with only the pixels and the lossy-compression setting: no EXIF, GPS, TIFF or maker data is
    /// handed to the encoder (`quality` 0...1; Android `Bitmap.compress` takes 0...100).
    static func encodeJPEG(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}

/// Android `data/images/PhotoImport.kt`: turns a picked photo into the JPEG the `ScanImageStore` keeps, at most
/// `maxSide` px on the long side, so a 12 MP gallery photo doesn't cost 5 MB per copy. ImageIO applies the EXIF
/// rotation and the re-encode drops the metadata, so a photo's location never reaches the store.
enum ScanPhotoImport {
    static func jpeg(fromImageData data: Data, maxSide: Int = 1200, quality: Double = 0.88) throws -> Data {
        guard let image = ImageCodec.downsample(data, maxPixelSize: maxSide),
              let jpeg = ImageCodec.encodeJPEG(image, quality: quality) else { throw CardImageError.notAnImage }
        return jpeg
    }
}
