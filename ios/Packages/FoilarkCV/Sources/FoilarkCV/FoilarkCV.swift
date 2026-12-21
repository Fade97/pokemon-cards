// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation
import FoilarkCVShim

/// Classic card detection and pixel transforms for row-major, 8-bit BGRA camera frames.
public enum FoilarkCV {
    public struct Detection: Sendable {
        /// Full-frame pixel coordinates in top-left, top-right, bottom-right, bottom-left portrait order.
        public let quad: [CGPoint]
        /// The classic detector's contour score, before side snapping.
        public let score: Double
    }

    /// Searches an optional integral guide rectangle and returns corners in full-frame coordinates.
    public static func detectCardQuad(
        _ bgraBuffer: Data, width: Int, height: Int, bytesPerRow: Int? = nil, guideRect: CGRect? = nil
    ) -> [CGPoint]? {
        detectCard(bgraBuffer, width: width, height: height, bytesPerRow: bytesPerRow, guideRect: guideRect)?.quad
    }

    /// Also returns the score used by the scanner's outline gate.
    public static func detectCard(
        _ bgraBuffer: Data, width: Int, height: Int, bytesPerRow: Int? = nil, guideRect: CGRect? = nil
    ) -> Detection? {
        guard let stride = inputStride(width: width, bytesPerRow: bytesPerRow) else { return nil }
        var result = FoilarkCVDetection()
        guard FoilarkCVDetect(bgraBuffer, width, height, stride, guideRect ?? .null, &result) else { return nil }
        let q = result.quad
        return Detection(quad: [q.topLeft, q.topRight, q.bottomRight, q.bottomLeft], score: result.score)
    }

    /// Warps four ordered full-frame corners into a tightly packed, opaque BGRA crop.
    public static func rectify(
        _ bgraBuffer: Data, width: Int, height: Int, bytesPerRow: Int? = nil,
        quad: [CGPoint], outWidth: Int = 252, outHeight: Int = 352
    ) -> Data? {
        guard quad.count == 4, let stride = inputStride(width: width, bytesPerRow: bytesPerRow) else { return nil }
        let q = FoilarkCVQuad(topLeft: quad[0], topRight: quad[1], bottomRight: quad[2], bottomLeft: quad[3])
        return FoilarkCVRectify(bgraBuffer, width, height, stride, q, outWidth, outHeight)
    }

    /// Resizes a BGRA image, such as a cropped collector-number strip, with OpenCV's bicubic interpolation.
    public static func resizeCubic(
        _ bgraBuffer: Data, width: Int, height: Int, bytesPerRow: Int? = nil, outWidth: Int, outHeight: Int
    ) -> Data? {
        guard let stride = inputStride(width: width, bytesPerRow: bytesPerRow) else { return nil }
        return FoilarkCVResizeCubic(bgraBuffer, width, height, stride, outWidth, outHeight)
    }

    /// Resizes a BGRA image, or only `region` of it (integral full-frame pixel bounds), with OpenCV's `INTER_AREA`:
    /// the embedder's 224 × 224 input and the learned corner detector's 192 × 256 guide-area input.
    public static func resizeArea(
        _ bgraBuffer: Data, width: Int, height: Int, bytesPerRow: Int? = nil, region: CGRect? = nil,
        outWidth: Int, outHeight: Int
    ) -> Data? {
        guard let stride = inputStride(width: width, bytesPerRow: bytesPerRow) else { return nil }
        return FoilarkCVResizeArea(bgraBuffer, width, height, stride, region ?? .null, outWidth, outHeight)
    }

    private static func inputStride(width: Int, bytesPerRow: Int?) -> Int? {
        guard width > 0, width <= Int(Int32.max) else { return nil }
        return bytesPerRow ?? 4 * width
    }
}
