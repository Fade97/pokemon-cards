// SPDX-License-Identifier: GPL-3.0-or-later
import CoreVideo
import FoilarkCore
import Foundation

/// The buffer is upright, 32BGRA, and read-only. The rectangle includes the guide's search margin.
/// Await recognition in this handler so the next capture is admitted only after the engine returns.
/// Copy the buffer into the engine's image type before crossing into its actor. An admitted frame can
/// finish after a pause or stop.
typealias ScanFrameHandler = @Sendable (CVPixelBuffer, PixelRect) async -> Void

enum FrameAnalysisMode: Sendable {
    case gpu
    case cpu

    var intervalMilliseconds: UInt64 { self == .cpu ? 250 : 0 }
}

@MainActor
protocol FrameSource: AnyObject {
    func start(deliver: @escaping ScanFrameHandler)
    func stop()
    func setPaused(_ paused: Bool)
    func setSceneActive(_ active: Bool)
    func setAnalysisMode(_ mode: FrameAnalysisMode)
}

@MainActor
enum FrameSourceFactory {
    enum Mode {
        case live, demo, lab, screenshots
    }

    /// Lab can supply photos picked from Files. The simulator always uses stills, including in live mode.
    static func make(mode: Mode = .live, stillImageURLs: [URL] = []) -> any FrameSource {
        #if !targetEnvironment(simulator)
        if mode == .live { return CameraController() }
        #endif
        let bundled = Bundle.main.url(forResource: "CameraDemoFrame", withExtension: "png")
        let urls = stillImageURLs.isEmpty ? bundled.map { [$0] } ?? [] : stillImageURLs
        return StillImageFrameSource(imageURLs: urls)
    }
}

/// The owner's serial queue is the only caller. Frame preparation runs on the analysis queue.
/// The slot stays occupied across awaits in the handler, with no pending frame backlog.
final class FrameDelivery: @unchecked Sendable {
    private let ownerQueue: DispatchQueue
    private let analysisQueue = DispatchQueue(label: "app.foilark.scan.analysis", qos: .userInitiated)
    var throttle = FrameThrottle()
    var handler: ScanFrameHandler?

    init(ownerQueue: DispatchQueue) {
        self.ownerQueue = ownerQueue
    }

    @discardableResult
    func offer(_ makeFrame: @escaping @Sendable () -> (ScanPixelBuffer, PixelRect)?) -> Bool {
        dispatchPrecondition(condition: .onQueue(ownerQueue))
        let milliseconds = DispatchTime.now().uptimeNanoseconds / 1_000_000
        guard let handler, throttle.begin(at: milliseconds) else { return false }
        analysisQueue.async {
            guard let (buffer, rect) = makeFrame() else {
                self.releaseFrame()
                return
            }
            Task.detached(priority: .userInitiated) {
                await handler(buffer.value, rect)
                self.releaseFrame()
            }
        }
        return true
    }

    private func releaseFrame() {
        ownerQueue.async { self.throttle.finish() }
    }
}

struct FrameThrottle {
    var analysisMode: FrameAnalysisMode
    var thermalState: ProcessInfo.ThermalState
    private var lastFrameAt: UInt64?
    private var busy = false

    init(analysisMode: FrameAnalysisMode = .gpu, thermalState: ProcessInfo.ThermalState = .nominal) {
        self.analysisMode = analysisMode
        self.thermalState = thermalState
    }

    var intervalMilliseconds: UInt64 {
        let thermalInterval: UInt64
        switch thermalState {
        case .nominal, .fair: thermalInterval = 0
        case .serious: thermalInterval = 500
        case .critical: thermalInterval = 1_000
        @unknown default: thermalInterval = 500
        }
        return max(analysisMode.intervalMilliseconds, thermalInterval)
    }

    mutating func begin(at milliseconds: UInt64) -> Bool {
        guard !busy else { return false }
        if let lastFrameAt, milliseconds - lastFrameAt < intervalMilliseconds { return false }
        busy = true
        lastFrameAt = milliseconds
        return true
    }

    mutating func finish() { busy = false }

    /// Resume can admit a fresh frame immediately once any previous analysis has returned.
    mutating func resetInterval() { lastFrameAt = nil }
}
