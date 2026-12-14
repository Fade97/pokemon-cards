// SPDX-License-Identifier: GPL-3.0-or-later
import CoreImage
import FoilarkCore
import Foundation

/// What moves a still-image source to its next frame.
enum StillImageTicking: Sendable {
    /// A timer on the source's queue (demo, screenshots, the simulator).
    case timer(milliseconds: Int)
    /// Only `tick()` (tests): frames come exactly when the test asks, not when a timer on a busy CI simulator fires.
    case manual
}

@MainActor
final class StillImageFrameSource: FrameSource {
    private let capture: StillImageCapture

    convenience init(imageURLs: [URL], intervalMilliseconds: Int = 250) {
        self.init(imageURLs: imageURLs, ticking: .timer(milliseconds: intervalMilliseconds))
    }

    init(imageURLs: [URL], ticking: StillImageTicking) {
        capture = StillImageCapture(imageURLs: imageURLs, ticking: ticking)
    }

    /// One tick now, as the timer would: offers the next image while the source is started, the scene active and not
    /// paused. True when a frame went to the handler; false when there was nothing to deliver or the handler still has
    /// the previous frame. Runs after every `start`, `stop`, `setPaused` and `setSceneActive` called before it.
    @discardableResult
    func tick() -> Bool { capture.tickNow() }

    /// Ticks until a frame goes to the handler (the previous one is released on the source's queue just after the
    /// handler returns). Throws after `attempts` refusals: a source that never delivers is a failure, not a wait.
    func tickUntilOffered(attempts: Int = 2_000) async throws {
        for _ in 0..<attempts {
            if tick() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw StillImageTickError()
    }

    deinit { capture.stop() }

    func start(deliver: @escaping ScanFrameHandler) { capture.start(deliver: deliver) }
    func stop() { capture.stop() }
    func setPaused(_ paused: Bool) { capture.setPaused(paused) }
    func setSceneActive(_ active: Bool) { capture.setSceneActive(active) }
    func setAnalysisMode(_ mode: FrameAnalysisMode) { capture.setAnalysisMode(mode) }
}

struct StillImageTickError: Error {}

/// Timer, decoded image cache and delivery are confined to queue.
private final class StillImageCapture: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.foilark.scan.stills", qos: .userInitiated)
    private lazy var delivery = FrameDelivery(ownerQueue: queue)
    private let imageURLs: [URL]
    private let interval: DispatchTimeInterval?
    private var images: [ScanPixelBuffer]?
    private var nextImage = 0
    private var timer: DispatchSourceTimer?
    private var sceneActive = true
    private var paused = false

    init(imageURLs: [URL], ticking: StillImageTicking) {
        self.imageURLs = imageURLs
        switch ticking {
        case let .timer(milliseconds): interval = .milliseconds(max(1, milliseconds))
        case .manual: interval = nil
        }
    }

    func tickNow() -> Bool {
        queue.sync {
            guard delivery.handler != nil, sceneActive, !paused else { return false }
            loadImagesIfNeeded()
            return offerNext()
        }
    }

    func start(deliver: @escaping ScanFrameHandler) {
        queue.async {
            if self.delivery.handler == nil { self.nextImage = 0 }
            self.delivery.handler = deliver
            self.updateTimer()
        }
    }

    func stop() {
        queue.async {
            self.delivery.handler = nil
            self.updateTimer()
        }
    }

    func setSceneActive(_ active: Bool) {
        queue.async {
            self.sceneActive = active
            self.updateTimer()
        }
    }

    func setPaused(_ paused: Bool) {
        queue.async {
            self.paused = paused
            self.updateTimer()
        }
    }

    func setAnalysisMode(_ mode: FrameAnalysisMode) {
        queue.async { self.delivery.throttle.analysisMode = mode }
    }

    private func updateTimer() {
        guard delivery.handler != nil, sceneActive, !paused else {
            timer?.cancel()
            timer = nil
            delivery.throttle.resetInterval()
            return
        }
        guard timer == nil, let interval else { return }
        loadImagesIfNeeded()
        guard let images, !images.isEmpty else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in self?.tick() }
        self.timer = timer
        timer.resume()
    }

    private func loadImagesIfNeeded() {
        guard images == nil else { return }
        let context = CIContext()
        images = imageURLs.compactMap { Self.loadImage(at: $0, context: context) }
    }

    private func tick() {
        guard sceneActive, !paused, timer != nil else { return }
        offerNext()
    }

    @discardableResult
    private func offerNext() -> Bool {
        guard let images, !images.isEmpty else { return false }
        let image = images[nextImage]
        let offered = delivery.offer({
            let width = CVPixelBufferGetWidth(image.value)
            let height = CVPixelBufferGetHeight(image.value)
            return (image, ScanGuide.forFrame(width: width, height: height).searchArea)
        })
        if offered { nextImage = (nextImage + 1) % images.count }
        return offered
    }

    private static func loadImage(at url: URL, context: CIContext) -> ScanPixelBuffer? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]),
              !image.extent.isEmpty, !image.extent.isInfinite,
              let buffer = ScanPixelBuffer.make(width: Int(image.extent.width),
                                                height: Int(image.extent.height)) else { return nil }
        let origin = image.extent.origin
        let upright = image.transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
        context.render(upright, to: buffer, bounds: upright.extent, colorSpace: CGColorSpaceCreateDeviceRGB())
        return ScanPixelBuffer(value: buffer)
    }
}
