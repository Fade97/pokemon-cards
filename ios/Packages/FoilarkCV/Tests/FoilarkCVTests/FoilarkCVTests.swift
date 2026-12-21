// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation
import XCTest
import FoilarkCV

final class FoilarkCVTests: XCTestCase {
    func testDetectsAndRectifiesPerspectiveWarp() throws {
        let frame = Fixture()
        let guide = CGRect(x: 64, y: 48, width: 384, height: 394)
        let quad = try XCTUnwrap(FoilarkCV.detectCardQuad(
            frame.pixels, width: frame.width, height: frame.height, bytesPerRow: frame.stride, guideRect: guide
        ))
        XCTAssertEqual(quad.count, 4)
        for (detected, expected) in zip(quad, frame.corners) {
            XCTAssertLessThanOrEqual(hypot(detected.x - expected.x, detected.y - expected.y), 2)
        }

        let width = 252
        let height = 352
        let crop = try XCTUnwrap(FoilarkCV.rectify(
            frame.pixels, width: frame.width, height: frame.height, bytesPerRow: frame.stride,
            quad: quad, outWidth: width, outHeight: height
        ))
        XCTAssertEqual(crop.count, width * height * 4)
        let center = 4 * (width * (height / 2) + width / 2)
        XCTAssertGreaterThan(crop[center], 210)
        XCTAssertEqual(crop[center + 3], 255)
    }

    func testReturnsNilForBackgroundOnly() {
        let frame = Fixture(withCard: false)
        XCTAssertNil(FoilarkCV.detectCardQuad(
            frame.pixels, width: frame.width, height: frame.height, bytesPerRow: frame.stride
        ))
    }

    func testGuideExcludesCardOutsideItsBounds() {
        let frame = Fixture()
        XCTAssertNil(FoilarkCV.detectCardQuad(
            frame.pixels, width: frame.width, height: frame.height, bytesPerRow: frame.stride,
            guideRect: CGRect(x: 0, y: 0, width: 120, height: frame.height)
        ))
    }

    func testResizesPaddedStripToPackedBGRA() throws {
        let strip = Data([30, 80, 120, 255, 110, 80, 120, 255, 0, 0, 0, 0])
        let resized = try XCTUnwrap(FoilarkCV.resizeCubic(
            strip, width: 2, height: 1, bytesPerRow: 12, outWidth: 4, outHeight: 2
        ))
        XCTAssertEqual(resized.count, 4 * 2 * 4)
        // Cubic interpolation overshoots at the ends of the blue ramp.
        XCTAssertLessThan(resized[0], 30)
        XCTAssertGreaterThan(resized[12], 110)
        for offset in stride(from: 0, to: resized.count, by: 4) {
            XCTAssertEqual(Array(resized[(offset + 1)..<(offset + 4)]), [80, 120, 255])
        }
    }

    func testAreaResizesWholeImageAndRegion() throws {
        // 4 x 2 BGRA, padded rows: left half (30, 60, 90), right half (200, 100, 50).
        var pixels = Data(count: 2 * 20)
        for y in 0..<2 {
            for x in 0..<4 {
                let value: [UInt8] = x < 2 ? [30, 60, 90, 255] : [200, 100, 50, 255]
                pixels.replaceSubrange((y * 20 + x * 4)..<(y * 20 + x * 4 + 4), with: value)
            }
        }
        let whole = try XCTUnwrap(FoilarkCV.resizeArea(
            pixels, width: 4, height: 2, bytesPerRow: 20, outWidth: 2, outHeight: 1
        ))
        XCTAssertEqual(Array(whole), [30, 60, 90, 255, 200, 100, 50, 255])
        let right = try XCTUnwrap(FoilarkCV.resizeArea(
            pixels, width: 4, height: 2, bytesPerRow: 20, region: CGRect(x: 2, y: 0, width: 2, height: 2),
            outWidth: 1, outHeight: 1
        ))
        XCTAssertEqual(Array(right), [200, 100, 50, 255])
        XCTAssertNil(FoilarkCV.resizeArea(
            pixels, width: 4, height: 2, bytesPerRow: 20, region: CGRect(x: 3, y: 0, width: 2, height: 2),
            outWidth: 1, outHeight: 1
        ))
    }
}

private struct Fixture {
    let width = 512
    let height = 480
    let stride = 512 * 4 + 32
    let corners = [
        CGPoint(x: 143, y: 78), CGPoint(x: 368, y: 100),
        CGPoint(x: 350, y: 408), CGPoint(x: 130, y: 397)
    ]
    let pixels: Data

    init(withCard: Bool = true) {
        let width = self.width, height = self.height, stride = self.stride
        var noise: UInt32 = 234_876
        var data = Data(count: stride * height)
        let warp = PerspectiveWarp(corners)
        let sampleOffsets: [CGFloat] = [-0.25, 0.25]
        data.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            for y in 0..<height {
                for x in 0..<width {
                    noise = 1_664_525 &* noise &+ 1_013_904_223
                    let background = 20 + Int(noise >> 24) % 18
                    var covered = 0
                    if withCard {
                        for dy in sampleOffsets {
                            for dx in sampleOffsets {
                                if warp.covers(x: CGFloat(x) + dx, y: CGFloat(y) + dy) {
                                    covered += 1
                                }
                            }
                        }
                    }
                    let pixel = y * stride + x * 4
                    bytes[pixel] = UInt8((background * (4 - covered) + 225 * covered) / 4)
                    bytes[pixel + 1] = UInt8((background * (4 - covered) + 235 * covered) / 4)
                    bytes[pixel + 2] = UInt8((background * (4 - covered) + 245 * covered) / 4)
                    bytes[pixel + 3] = 255
                }
            }
        }
        pixels = data
    }
}

// Project a solid unit rectangle independently of OpenCV. Sample it by mapping frame pixels back to the unit square.
private struct PerspectiveWarp {
    let origin: CGPoint
    let horizontal: CGPoint
    let vertical: CGPoint
    let g: CGFloat
    let h: CGFloat

    init(_ corners: [CGPoint]) {
        let p0 = corners[0], p1 = corners[1], p2 = corners[2], p3 = corners[3]
        let dx1 = p1.x - p2.x, dx2 = p3.x - p2.x, dx3 = p0.x - p1.x + p2.x - p3.x
        let dy1 = p1.y - p2.y, dy2 = p3.y - p2.y, dy3 = p0.y - p1.y + p2.y - p3.y
        let determinant = dx1 * dy2 - dx2 * dy1
        g = (dx3 * dy2 - dx2 * dy3) / determinant
        h = (dx1 * dy3 - dx3 * dy1) / determinant
        origin = p0
        horizontal = CGPoint(x: (1 + g) * p1.x - p0.x, y: (1 + g) * p1.y - p0.y)
        vertical = CGPoint(x: (1 + h) * p3.x - p0.x, y: (1 + h) * p3.y - p0.y)
    }

    func covers(x: CGFloat, y: CGFloat) -> Bool {
        let a = horizontal.x - g * x
        let b = vertical.x - h * x
        let c = horizontal.y - g * y
        let d = vertical.y - h * y
        let determinant = a * d - b * c
        let rx = x - origin.x, ry = y - origin.y
        let u = (rx * d - b * ry) / determinant
        let v = (a * ry - rx * c) / determinant
        return (0...1).contains(u) && (0...1).contains(v)
    }
}
