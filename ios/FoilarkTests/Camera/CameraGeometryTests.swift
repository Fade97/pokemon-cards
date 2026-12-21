// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import CoreVideo
import FoilarkCore
import XCTest
@testable import Foilark

final class CameraGeometryTests: XCTestCase {
    private let sensorSize = CGSize(width: 1280, height: 960)

    func testPortraitGuideWithMatchingPreviewAspect() throws {
        let geometry = try makeGeometry(.portrait, width: 300, height: 400, scaling: .fill)
        // 300/960 scale. The displayed guide maps to (192, 256, 576, 768) before the 7% margin.
        XCTAssertEqual(geometry.searchArea(for: CGRect(x: 60, y: 80, width: 180, height: 240)),
                       PixelRect(x: 151, y: 202, width: 657, height: 875))
        XCTAssertEqual(geometry.searchArea(), ScanGuide.forFrame(width: 960, height: 1280).searchArea)
    }

    func testTallAspectFillAccountsForCroppingAndClampsTheMargin() throws {
        let geometry = try makeGeometry(.portrait, width: 300, height: 600, scaling: .fill)
        XCTAssertEqual(geometry.frameInLayer, CGRect(x: -75, y: 0, width: 450, height: 600))
        // The visible x-range is 160...800 pixels. The guide's y-range is 64...1216 before margin.
        XCTAssertEqual(geometry.searchArea(for: CGRect(x: 0, y: 30, width: 300, height: 540)),
                       PixelRect(x: 115, y: 0, width: 729, height: 1280))
        XCTAssertTrue(geometry.bounds.contains(geometry.guideInLayer))
    }

    func testAndroidAspectFitAccountsForLetterboxInUpsideDownPortrait() throws {
        let geometry = try makeGeometry(.portraitUpsideDown, width: 300, height: 600, scaling: .fit)
        XCTAssertEqual(geometry.frameInLayer, CGRect(x: 0, y: 100, width: 300, height: 400))
        // Subtracting the 100-point top band puts the guide at (240, 320, 480, 640) pixels.
        XCTAssertEqual(geometry.searchArea(for: CGRect(x: 75, y: 200, width: 150, height: 200)),
                       PixelRect(x: 206, y: 275, width: 547, height: 729))
        XCTAssertNil(geometry.searchArea(for: CGRect(x: 75, y: 20, width: 150, height: 40)))
    }

    func testLandscapeGuideHasSameCoordinatesInBothUprightOutputs() throws {
        for orientation: CameraOrientation in [.landscapeLeft, .landscapeRight] {
            let geometry = try makeGeometry(orientation, width: 1024, height: 768, scaling: .fill)
            // 1024/1280 scale puts the guide at (320, 240, 640, 480) pixels.
            XCTAssertEqual(geometry.searchArea(for: CGRect(x: 256, y: 192, width: 512, height: 384)),
                           PixelRect(x: 275, y: 206, width: 729, height: 547))
            XCTAssertEqual(geometry.searchArea(), ScanGuide.forFrame(width: 1280, height: 960).searchArea)
        }
    }

    func testLayerProjectionTakesPrecedenceOverComputedGravity() throws {
        let geometry = try XCTUnwrap(CameraPreviewGeometry(
            bounds: CGRect(x: 10, y: 20, width: 600, height: 500),
            frameSize: CGSize(width: 1000, height: 800), scaling: .fill,
            projectedFrame: CGRect(x: 20, y: 30, width: 500, height: 400)
        ))
        let point = CGPoint(x: 120, y: 80)
        let pixels = point.applying(geometry.layerToPixelTransform)
        XCTAssertEqual(pixels, CGPoint(x: 200, y: 100))
        XCTAssertEqual(pixels.applying(geometry.pixelToLayerTransform), point)
    }

    func testEngineReceivesUprightPixelsForAllFourOrientations() throws {
        let buffer = try XCTUnwrap(ScanPixelBuffer.make(width: 2, height: 3))
        withPixels(buffer) { pixels, rowPixels in
            for y in 0..<3 {
                for x in 0..<2 { pixels[y * rowPixels + x] = UInt32(1 + y * 2 + x) }
            }
        }
        let input = ScanPixelBuffer(value: buffer)
        let cases: [(CameraOrientation, [[UInt32]])] = [
            (.landscapeRight, [[1, 2], [3, 4], [5, 6]]),
            (.portrait, [[5, 3, 1], [6, 4, 2]]),
            (.landscapeLeft, [[6, 5], [4, 3], [2, 1]]),
            (.portraitUpsideDown, [[2, 4, 6], [1, 3, 5]])
        ]
        for (orientation, expected) in cases {
            let upright = try XCTUnwrap(input.upright(orientation))
            let width = CVPixelBufferGetWidth(upright)
            let height = CVPixelBufferGetHeight(upright)
            XCTAssertEqual(width, expected[0].count)
            XCTAssertEqual(height, expected.count)
            let actual = withPixels(upright) { pixels, rowPixels in
                (0..<height).map { y in (0..<width).map { x in pixels[y * rowPixels + x] } }
            }
            XCTAssertEqual(actual, expected)
        }
    }

    private func makeGeometry(_ orientation: CameraOrientation, width: Int, height: Int,
                              scaling: CameraPreviewScaling) throws -> CameraPreviewGeometry {
        try XCTUnwrap(CameraPreviewGeometry(bounds: CGRect(x: 0, y: 0, width: width, height: height),
                                             frameSize: orientation.uprightSize(sensorSize), scaling: scaling))
    }

    private func withPixels<T>(_ buffer: CVPixelBuffer, _ action: (UnsafeMutablePointer<UInt32>, Int) -> T) -> T {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let pixels = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt32.self)
        return action(pixels, CVPixelBufferGetBytesPerRow(buffer) / MemoryLayout<UInt32>.stride)
    }
}
