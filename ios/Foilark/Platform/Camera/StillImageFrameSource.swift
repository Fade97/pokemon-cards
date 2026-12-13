// SPDX-License-Identifier: GPL-3.0-or-later
import CoreImage
import FoilarkCore
import Foundation

@MainActor
final class StillImageFrameSource: FrameSource {
    private let capture: StillImageCapture

    init(imageURLs: [URL], intervalMilliseconds: Int = 250) {
        capture = StillImageCapture(imageURLs: imageURLs, intervalMilliseconds: intervalMilliseconds)
    }

    deinit { capture.stop() }

    func start(deliver: @escaping ScanFrameHandler) { capture.start(deliver: deliver) }
    func stop() { capture.stop() }
    func setPaused(_ paused: Bool) { capture.setPaused(paused) }
    func setSceneActive(_ active: Bool) { capture.setSceneActive(active) }
    func setAnalysisMode(_ mode: FrameAnalysisMode) { capture.setAnalysisMode(mode) }
}

/// Timer, decoded image cache and delivery are confined to queue.
private final class StillImageCapture: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.foilark.scan.stills", qos: .userInitiated)
    private lazy var delivery = FrameDelivery(ownerQueue: queue)
    private let imageURLs: [URL]
    private let interval: DispatchTimeInterval
    private var images: [ScanPixelBuffer]?
    private var nextImage = 0
    private var timer: DispatchSourceTimer?
    private var sceneActive = true
    private var paused = false

    init(imageURLs: [URL], intervalMilliseconds: Int) {
        self.imageURLs = imageURLs
        interval = .milliseconds(max(1, intervalMilliseconds))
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
        guard timer == nil else { return }
        if images == nil {
            let context = CIContext()
            images = imageURLs.compactMap { Self.loadImage(at: $0, context: context) }
        }
        guard let images, !images.isEmpty else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in self?.tick() }
        self.timer = timer
        timer.resume()
    }

    private func tick() {
        guard let images, !images.isEmpty, sceneActive, !paused, timer != nil else { return }
        let image = images[nextImage]
        if delivery.offer({
            let width = CVPixelBufferGetWidth(image.value)
            let height = CVPixelBufferGetHeight(image.value)
            return (image.value, ScanGuide.forFrame(width: width, height: height).searchArea)
        }) {
            nextImage = (nextImage + 1) % images.count
        }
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
