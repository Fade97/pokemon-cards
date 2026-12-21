// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import CoreVideo
import Foundation

/// An 8-bit BGRA image in memory, top-down rows (`bytesPerRow` may include padding): the pixel format of the camera
/// (`kCVPixelFormatType_32BGRA`) and of everything FoilarkCV takes and returns. The counterpart of the BGR `Mat` /
/// ARGB `Bitmap` that Android's recognition code passes around; alpha is ignored by every CV operation.
public struct BGRAImage: Sendable, Equatable {
    public let data: Data
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int

    /// Wraps `data`; returns nil when it is too short for `height` rows of `bytesPerRow` bytes.
    public init?(data: Data, width: Int, height: Int, bytesPerRow: Int? = nil) {
        let stride = bytesPerRow ?? 4 * width
        guard width > 0, height > 0, stride >= 4 * width, data.count >= stride * height else { return nil }
        self.data = data
        self.width = width
        self.height = height
        self.bytesPerRow = stride
    }

    /// Copies a `kCVPixelFormatType_32BGRA` camera frame (one plane). Returns nil for other pixel formats.
    public init?(pixelBuffer: CVPixelBuffer) {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA,
              !CVPixelBufferIsPlanar(pixelBuffer) else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
        self.init(data: Data(bytes: base, count: stride * height), width: width, height: height, bytesPerRow: stride)
    }

    /// Draws an (already upright) image into BGRA. An sRGB or uncalibrated RGB image keeps its pixel values exactly
    /// (no colour conversion, as Android's `BitmapFactory` → `Mat` path); other colour spaces are converted to sRGB.
    public init?(cgImage: CGImage) {
        let width = cgImage.width, height = cgImage.height
        guard width > 0, height > 0 else { return nil }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let keep = cgImage.colorSpace.map { space in
            space.model == .rgb && (space.name == nil || space.name == CGColorSpace.sRGB)
        } ?? false
        let space = keep ? cgImage.colorSpace! : srgb
        let stride = width * 4
        var data = Data(count: stride * height)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: stride,
                space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { return false }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.init(data: data, width: width, height: height, bytesPerRow: stride)
    }

    /// The image as a `CGImage` (sRGB, alpha ignored), for Vision and for display.
    public func cgImage() -> CGImage? {
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }

    /// Turned by 180°, tightly packed (OpenCV `Core.rotate(…, ROTATE_180)`: pixel (x, y) → (w − 1 − x, h − 1 − y)).
    public func rotated180() -> BGRAImage {
        var out = Data(count: width * height * 4)
        let w = width, h = height, stride = bytesPerRow
        data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                for y in 0..<h {
                    for x in 0..<w {
                        let pixel = src.loadUnaligned(fromByteOffset: y * stride + x * 4, as: UInt32.self)
                        dst.storeBytes(of: pixel, toByteOffset: ((h - 1 - y) * w + (w - 1 - x)) * 4, as: UInt32.self)
                    }
                }
            }
        }
        return BGRAImage(data: out, width: w, height: h)!
    }

    /// A rectangle of the image as a new tightly packed image (no resampling); nil outside the bounds.
    public func cropped(x: Int, y: Int, width cw: Int, height ch: Int) -> BGRAImage? {
        guard x >= 0, y >= 0, cw > 0, ch > 0, x + cw <= width, y + ch <= height else { return nil }
        var out = Data(count: cw * ch * 4)
        out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
            data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                for row in 0..<ch {
                    let from = (y + row) * bytesPerRow + x * 4
                    dst.baseAddress!.advanced(by: row * cw * 4)
                        .copyMemory(from: src.baseAddress!.advanced(by: from), byteCount: cw * 4)
                }
            }
        }
        return BGRAImage(data: out, width: cw, height: ch)
    }

    /// BGR bytes without padding (`cv::Mat.data` of a `CV_8UC3` image), for checksums against the Python pipeline.
    public func bgrBytes() -> Data {
        var out = Data(count: width * height * 3)
        out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
            data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                var o = 0
                for y in 0..<height {
                    var p = y * bytesPerRow
                    for _ in 0..<width {
                        dst[o] = src[p]
                        dst[o + 1] = src[p + 1]
                        dst[o + 2] = src[p + 2]
                        o += 3
                        p += 4
                    }
                }
            }
        }
        return out
    }

    /// Model input: RGB floats in [0, 1], row-major, 3 per pixel (`(byte & 0xFF) / 255f` after `COLOR_BGR2RGB`).
    func rgbFloats() -> [Float] {
        var out = [Float](repeating: 0, count: width * height * 3)
        data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            var o = 0
            for y in 0..<height {
                var p = y * bytesPerRow
                for _ in 0..<width {
                    out[o] = Float(src[p + 2]) / 255
                    out[o + 1] = Float(src[p + 1]) / 255
                    out[o + 2] = Float(src[p]) / 255
                    o += 3
                    p += 4
                }
            }
        }
        return out
    }
}
