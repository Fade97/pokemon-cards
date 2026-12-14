// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import CoreVideo
import FoilarkCore
import ImageIO
import UniformTypeIdentifiers
import XCTest
import os
@testable import Foilark

/// Frames the handler received, awaitable one by one (in the order they arrived).
private final class FrameInbox: @unchecked Sendable {
    typealias Frame = (width: Int, height: Int)
    private let lock = NSLock()
    private var buffered: [Frame] = []
    private var waiter: CheckedContinuation<Frame, Never>?

    func receive(_ buffer: CVPixelBuffer) {
        let frame: Frame = (CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer))
        let waiting: CheckedContinuation<Frame, Never>? = lock.withLock {
            if let waiter {
                self.waiter = nil
                return waiter
            }
            buffered.append(frame)
            return nil
        }
        waiting?.resume(returning: frame)
    }

    /// The next frame; waits for it when none has arrived yet.
    func next() async -> Frame {
        await withCheckedContinuation { continuation in
            let ready: Frame? = lock.withLock {
                if !buffered.isEmpty { return buffered.removeFirst() }
                waiter = continuation
                return nil
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }
}

/// The still-image source driven by hand (`StillImageTicking.manual`): what the timer does on each tick, without the
/// timer, so the tests don't depend on how busy the CI simulator is (they flaked with 5 s and 20 s timeouts).
@MainActor
final class StillImageFrameSourceTests: XCTestCase {
    func testCyclesFixturesAndDeliversBGRAGuideCrops() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let portrait = directory.appending(path: "portrait.png")
        let landscape = directory.appending(path: "landscape.png")
        try writeImage(to: portrait, width: 120, height: 160)
        try writeImage(to: landscape, width: 160, height: 120)

        let source = StillImageFrameSource(imageURLs: [portrait, directory.appending(path: "missing.png"), landscape],
                                           ticking: .manual)
        defer { source.stop() }
        let inbox = FrameInbox()
        source.start { buffer, area in
            let width = CVPixelBufferGetWidth(buffer)
            let height = CVPixelBufferGetHeight(buffer)
            XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), kCVPixelFormatType_32BGRA)
            XCTAssertEqual(area, ScanGuide.forFrame(width: width, height: height).searchArea)
            inbox.receive(buffer)
        }
        var received: [Int] = []
        for _ in 0..<3 {
            try await source.tickUntilOffered()
            let frame = await inbox.next()
            received.append(frame.width)
        }
        // The missing file is left out; the two images take turns.
        XCTAssertEqual(received, [120, 160, 120])
    }

    func testFactoryUsesBundledStill() throws {
        let source = FrameSourceFactory.make(mode: .screenshots)
        defer { source.stop() }
        XCTAssertTrue(source is StillImageFrameSource)
        XCTAssertNotNil(Bundle.main.url(forResource: "CameraDemoFrame", withExtension: "png"))
    }

    func testNoFrameWhileTheSceneIsInactiveOrPaused() async throws {
        let bundled = try XCTUnwrap(Bundle.main.url(forResource: "CameraDemoFrame", withExtension: "png"))
        let source = StillImageFrameSource(imageURLs: [bundled], ticking: .manual)
        defer { source.stop() }
        let inbox = FrameInbox()
        XCTAssertFalse(source.tick(), "a frame before start")
        source.setSceneActive(false)
        source.start { buffer, _ in inbox.receive(buffer) }
        XCTAssertFalse(source.tick(), "a frame while the scene is inactive")
        source.setSceneActive(true)
        source.setPaused(true)
        XCTAssertFalse(source.tick(), "a frame while paused")
        source.setPaused(false)
        XCTAssertTrue(source.tick())
        let frame = await inbox.next()
        XCTAssertEqual(frame.width, 480)
        XCTAssertEqual(frame.height, 640)
        source.stop()
        XCTAssertFalse(source.tick(), "a frame after stop")
    }

    func testTicksAreDroppedUntilAsyncAnalysisReturns() async throws {
        let bundled = try XCTUnwrap(Bundle.main.url(forResource: "CameraDemoFrame", withExtension: "png"))
        let source = StillImageFrameSource(imageURLs: [bundled], ticking: .manual)
        let (gate, release) = AsyncStream<Void>.makeStream()
        let inbox = FrameInbox()
        defer {
            release.finish()
            source.stop()
        }
        let count = OSAllocatedUnfairLock(initialState: 0)
        source.start { buffer, _ in
            let number = count.withLock { value in
                value += 1
                return value
            }
            inbox.receive(buffer)
            if number == 1 { for await _ in gate { break } }
        }
        XCTAssertTrue(source.tick())
        _ = await inbox.next()
        // The first frame's analysis is suspended: every tick now is refused, however many come.
        for _ in 0..<20 { XCTAssertFalse(source.tick()) }
        XCTAssertEqual(count.withLock { $0 }, 1)
        release.yield(())
        try await source.tickUntilOffered()
        _ = await inbox.next()
        XCTAssertEqual(count.withLock { $0 }, 2)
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
