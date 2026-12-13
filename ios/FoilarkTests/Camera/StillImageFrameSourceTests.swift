// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import CoreVideo
import FoilarkCore
import ImageIO
import UniformTypeIdentifiers
import XCTest
import os
@testable import Foilark

@MainActor
final class StillImageFrameSourceTests: XCTestCase {
    func testCyclesFixturesOnTimerAndDeliversBGRAGuideCrops() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let portrait = directory.appending(path: "portrait.png")
        let landscape = directory.appending(path: "landscape.png")
        try writeImage(to: portrait, width: 120, height: 160)
        try writeImage(to: landscape, width: 160, height: 120)

        let source = StillImageFrameSource(imageURLs: [portrait, directory.appending(path: "missing.png"), landscape],
                                           intervalMilliseconds: 30)
        defer { source.stop() }
        let received = OSAllocatedUnfairLock(initialState: [Int]())
        let looped = expectation(description: "The images cycle on the timer")
        source.start { buffer, area in
            let width = CVPixelBufferGetWidth(buffer)
            let height = CVPixelBufferGetHeight(buffer)
            XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), kCVPixelFormatType_32BGRA)
            XCTAssertEqual(area, ScanGuide.forFrame(width: width, height: height).searchArea)
            let count = received.withLock { frames in
                frames.append(width)
                return frames.count
            }
            if count == 3 { looped.fulfill() }
        }
        wait(for: [looped], timeout: 20) // CI simulators share the runner; 5 s timed out once on iPad
        XCTAssertEqual(received.withLock { Array($0.prefix(3)) }, [120, 160, 120])
    }

    func testFactoryUsesBundledStillAndWaitsForActiveScene() {
        let source = FrameSourceFactory.make(mode: .screenshots)
        XCTAssertTrue(source is StillImageFrameSource)
        defer { source.stop() }
        source.setSceneActive(false)
        let active = OSAllocatedUnfairLock(initialState: false)
        let first = OSAllocatedUnfairLock(initialState: true)
        let early = expectation(description: "No frame while the scene is inactive")
        early.isInverted = true
        let resumed = expectation(description: "The bundled frame arrives when the scene becomes active")
        source.start { buffer, _ in
            if !active.withLock({ $0 }) {
                early.fulfill()
            } else if first.withLock({ value in
                let wasFirst = value
                value = false
                return wasFirst
            }) {
                XCTAssertEqual(CVPixelBufferGetWidth(buffer), 480)
                XCTAssertEqual(CVPixelBufferGetHeight(buffer), 640)
                resumed.fulfill()
            }
        }
        wait(for: [early], timeout: 0.1)
        active.withLock { $0 = true }
        source.setSceneActive(true)
        wait(for: [resumed], timeout: 5)
    }

    func testTimerDropsFramesUntilAsyncAnalysisReturns() {
        let source = FrameSourceFactory.make(mode: .demo)
        let (gate, continuation) = AsyncStream<Void>.makeStream()
        defer {
            continuation.finish()
            source.stop()
        }
        let frames = OSAllocatedUnfairLock(initialState: 0)
        let analyzing = expectation(description: "First frame begins analysis")
        let unexpected = expectation(description: "No further frames while analysis is suspended")
        unexpected.isInverted = true
        let resumed = expectation(description: "Next frame begins once analysis returns")
        let released = OSAllocatedUnfairLock(initialState: false)
        source.start { _, _ in
            let count = frames.withLock { value in
                value += 1
                return value
            }
            if count == 1 {
                analyzing.fulfill()
                for await _ in gate { break }
            } else if !released.withLock({ $0 }) {
                unexpected.fulfill()
            } else if count == 2 {
                resumed.fulfill()
            }
        }
        wait(for: [analyzing], timeout: 5)
        wait(for: [unexpected], timeout: 0.6)
        released.withLock { $0 = true }
        continuation.yield(())
        wait(for: [resumed], timeout: 5)
    }

    #if targetEnvironment(simulator)
    func testSimulatorLiveModeUsesStillSource() {
        XCTAssertTrue(FrameSourceFactory.make() is StillImageFrameSource)
    }
    #endif

    private func writeImage(to url: URL, width: Int, height: Int) throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.6, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
