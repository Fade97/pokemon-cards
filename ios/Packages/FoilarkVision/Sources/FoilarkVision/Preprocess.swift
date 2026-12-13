// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Embedder input preparation, matching Android's `Embedder.embed`: resize the card crop to 224 × 224 with OpenCV's
/// `INTER_AREA`, RGB channel order, bytes scaled to [0, 1]. ImageNet normalisation is inside the model.
enum Preprocess {
    /// One source index and its weight in an output pixel.
    struct Tap {
        let index: Int
        let weight: Double
    }

    /// RGB bytes (row-major, 3 per pixel, no padding) to the model input, resizing when the size differs.
    static func modelInput(rgb: [UInt8], width: Int, height: Int, size: Int) -> [Float] {
        let pixels = (width == size && height == size) ? rgb : resizeArea(rgb: rgb, width: width, height: height, to: size)
        return pixels.map { Float($0) / 255 }
    }

    /// Port of OpenCV's `resize(..., INTER_AREA)` for 8-bit, 3-channel images (`computeResizeAreaTab` + `resizeArea`):
    /// every output pixel is the coverage-weighted mean of the source pixels under it, rounded to the nearest byte.
    /// For downscaling it matches OpenCV to within 1 (float32 vs. double accumulation); cards are always downscaled.
    /// OpenCV upscales differently (bilinear); this keeps the area formula, which is close to nearest neighbour.
    static func resizeArea(rgb: [UInt8], width: Int, height: Int, to size: Int) -> [UInt8] {
        let xTaps = areaTable(source: width, destination: size)
        let yTaps = areaTable(source: height, destination: size)
        var out = [UInt8](repeating: 0, count: size * size * 3)
        rgb.withUnsafeBufferPointer { src in
            for dy in 0..<size {
                for dx in 0..<size {
                    var r = 0.0, g = 0.0, b = 0.0
                    for ty in yTaps[dy] {
                        let row = ty.index * width
                        for tx in xTaps[dx] {
                            let w = ty.weight * tx.weight
                            let i = (row + tx.index) * 3
                            r += Double(src[i]) * w
                            g += Double(src[i + 1]) * w
                            b += Double(src[i + 2]) * w
                        }
                    }
                    let o = (dy * size + dx) * 3
                    out[o] = byte(r)
                    out[o + 1] = byte(g)
                    out[o + 2] = byte(b)
                }
            }
        }
        return out
    }

    /// OpenCV `computeResizeAreaTab`: the source taps of each destination index along one axis.
    static func areaTable(source: Int, destination: Int) -> [[Tap]] {
        let scale = Double(source) / Double(destination)
        return (0..<destination).map { d in
            let f1 = Double(d) * scale
            let f2 = f1 + scale
            let s2 = min(Int(f2.rounded(.down)), source)
            let s1 = min(Int(f1.rounded(.up)), s2)
            let cell = min(scale, Double(source) - f1)
            var taps: [Tap] = []
            if Double(s1) - f1 > 1e-3 { taps.append(Tap(index: s1 - 1, weight: (Double(s1) - f1) / cell)) }
            for s in s1..<s2 { taps.append(Tap(index: s, weight: 1 / cell)) }
            if f2 - Double(s2) > 1e-3, s2 < source {
                taps.append(Tap(index: s2, weight: min(min(f2 - Double(s2), 1), cell) / cell))
            }
            return taps
        }
    }

    private static func byte(_ v: Double) -> UInt8 {
        UInt8(max(0, min(255, (v + 0.5).rounded(.down))))
    }
}
