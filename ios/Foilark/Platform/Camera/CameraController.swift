// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import FoilarkCore
import Observation
import UIKit

enum CameraStatus: Equatable, Sendable {
    case idle, running, noBackCamera, interrupted, inUse, failed
}

@MainActor
@Observable
final class CameraController: FrameSource {
    let permission = CameraPermission()
    private(set) var status: CameraStatus = .idle
    private(set) var hasTorch = false
    private(set) var isTorchOn = false
    private(set) var zoomFactor: CGFloat = 1
    private(set) var sensorFrameSize = CameraCapture.targetSize
    private let capture = CameraCapture(appActive: UIApplication.shared.applicationState == .active)

    init() {
        capture.onUpdate = { [weak self] update in
            guard let self else { return }
            permission.refresh()
            status = update.status
            hasTorch = update.hasTorch
            isTorchOn = update.isTorchOn
            zoomFactor = update.zoomFactor
            sensorFrameSize = update.sensorFrameSize
        }
    }

    deinit { capture.stop() }

    func start(deliver: @escaping ScanFrameHandler) {
        permission.refresh()
        capture.start(deliver: deliver)
    }

    func stop() { capture.stop() }
    func setPaused(_ paused: Bool) { capture.setPaused(paused) }
    func setSceneActive(_ active: Bool) { capture.setSceneActive(active) }
    func setAnalysisMode(_ mode: FrameAnalysisMode) { capture.setAnalysisMode(mode) }
    func focusOnGuide() { capture.focusOnGuide() }
    func toggleTorch() { capture.toggleTorch() }

    func requestPermission() async {
        await permission.requestIfNeeded()
        capture.refresh()
    }

    func attachPreview(to layer: AVCaptureVideoPreviewLayer) {
        layer.session = capture.session
    }

    func updatePreview(orientation: CameraOrientation, geometry: CameraPreviewGeometry?,
                       guideInLayer: CGRect?, focusPoint: CGPoint) {
        capture.updatePreview(PreviewConfiguration(orientation: orientation, geometry: geometry,
                                                   guideInLayer: guideInLayer, focusPoint: focusPoint))
    }
}

private struct PreviewConfiguration: Equatable, Sendable {
    var orientation: CameraOrientation = .portrait
    var geometry: CameraPreviewGeometry?
    var guideInLayer: CGRect?
    var focusPoint = CGPoint(x: 0.5, y: 0.5)

    func searchArea(in size: CGSize) -> PixelRect? {
        let width = Int(size.width)
        let height = Int(size.height)
        guard let geometry else { return ScanGuide.forFrame(width: width, height: height).searchArea }
        if geometry.frameSize == size { return geometry.searchArea(for: guideInLayer) }
        return CameraPreviewGeometry(bounds: geometry.bounds, frameSize: size, scaling: .fill,
                                     projectedFrame: geometry.frameInLayer)?.searchArea(for: guideInLayer)
    }
}

private struct CameraUpdate: Sendable {
    let status: CameraStatus
    let hasTorch: Bool
    let isTorchOn: Bool
    let zoomFactor: CGFloat
    let sensorFrameSize: CGSize
}

/// Session configuration, device controls and data-output callbacks are confined to queue.
/// The main actor binds the session to a preview layer and receives value snapshots.
private final class CameraCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    static let targetSize = CGSize(width: 1280, height: 960)
    let session = AVCaptureSession()
    @MainActor var onUpdate: (@MainActor (CameraUpdate) -> Void)?

    private let queue = DispatchQueue(label: "app.foilark.scan.capture", qos: .userInitiated)
    private let output = AVCaptureVideoDataOutput()
    private lazy var delivery = FrameDelivery(ownerQueue: queue)
    private var device: AVCaptureDevice?
    private var torchObservation: NSKeyValueObservation?
    private var observers: [any NSObjectProtocol] = []
    private var focusReset: DispatchWorkItem?
    private var preview = PreviewConfiguration()
    private var sensorFrameSize = CameraCapture.targetSize
    private var status: CameraStatus = .idle
    private var interruption: CameraStatus?
    private var appActive: Bool
    private var sceneActive = true
    private var paused = false

    @MainActor
    init(appActive: Bool) {
        self.appActive = appActive
        super.init()
        observe(UIApplication.willResignActiveNotification) { [weak self] _ in self?.setAppActive(false) }
        observe(UIApplication.didBecomeActiveNotification) { [weak self] _ in self?.setAppActive(true) }
        observe(AVCaptureSession.wasInterruptedNotification, object: session) { [weak self] note in
            let raw = (note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?.intValue
            let reason = raw.flatMap(AVCaptureSession.InterruptionReason.init(rawValue:))
            self?.setInterruption(reason == .videoDeviceInUseByAnotherClient ? .inUse : .interrupted)
        }
        observe(AVCaptureSession.interruptionEndedNotification, object: session) { [weak self] _ in
            self?.setInterruption(nil)
        }
        observe(AVCaptureSession.runtimeErrorNotification, object: session) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
            self?.handleRuntimeError(mediaServicesReset: error?.code == .mediaServicesWereReset)
        }
        observe(ProcessInfo.thermalStateDidChangeNotification) { [weak self] _ in
            self?.refreshThermalState()
        }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    private func observe(_ name: Notification.Name, object: AnyObject? = nil,
                         _ action: @escaping @Sendable (Notification) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil, using: action))
    }

    func start(deliver: @escaping ScanFrameHandler) {
        queue.async {
            self.delivery.handler = deliver
            self.delivery.throttle.thermalState = ProcessInfo.processInfo.thermalState
            self.reconcile()
        }
    }

    func stop() {
        queue.async {
            self.delivery.handler = nil
            self.reconcile()
        }
    }

    func setPaused(_ paused: Bool) {
        queue.async {
            self.paused = paused
            self.delivery.throttle.resetInterval()
        }
    }

    func setSceneActive(_ active: Bool) {
        queue.async {
            self.sceneActive = active
            self.reconcile()
        }
    }

    func setAnalysisMode(_ mode: FrameAnalysisMode) {
        queue.async { self.delivery.throttle.analysisMode = mode }
    }

    func refresh() { queue.async { self.reconcile() } }

    private func setAppActive(_ active: Bool) {
        queue.async {
            self.appActive = active
            self.reconcile()
        }
    }

    private func refreshThermalState() {
        queue.async { self.delivery.throttle.thermalState = ProcessInfo.processInfo.thermalState }
    }

    private func setInterruption(_ value: CameraStatus?) {
        queue.async {
            let resumed = value == nil && self.interruption != nil
            self.interruption = value
            self.delivery.throttle.resetInterval()
            if resumed, self.appActive, self.sceneActive, self.session.isRunning {
                self.applyGuideOptics()
            }
            self.reconcile()
        }
    }

    private func handleRuntimeError(mediaServicesReset: Bool) {
        queue.async {
            if mediaServicesReset {
                self.interruption = nil
                self.delivery.throttle.resetInterval()
                self.reconcile()
            } else if self.delivery.handler != nil, self.appActive, self.sceneActive {
                self.stopSession()
                self.publish(.failed)
            }
        }
    }

    private func reconcile() {
        guard delivery.handler != nil, appActive, sceneActive,
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            stopSession()
            publish(.idle)
            return
        }
        if session.isInterrupted {
            publish(interruption ?? .interrupted)
            return
        }
        interruption = nil
        if device == nil, let problem = configure() {
            publish(problem)
            return
        }
        if !session.isRunning {
            applyGuideOptics()
            session.startRunning()
        }
        publish(session.isRunning ? .running : .failed)
    }

    private func stopSession() {
        focusReset?.cancel()
        focusReset = nil
        if let device, device.hasTorch, device.torchMode != .off {
            withDeviceLock { $0.torchMode = .off }
        }
        if session.isRunning { session.stopRunning() }
        delivery.throttle.resetInterval()
    }

    private func configure() -> CameraStatus? {
        // Select the physical wide lens so the guide's crop never changes to a telephoto or a macro lens.
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            return .noBackCamera
        }
        guard let input = try? AVCaptureDeviceInput(device: camera), let format = Self.preferredFormat(for: camera) else {
            return .failed
        }

        session.beginConfiguration()
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            return .failed
        }
        session.addInput(input)
        output.automaticallyConfiguresOutputBufferDimensions = false
        output.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(output) else {
            session.removeInput(input)
            session.commitConfiguration()
            return .failed
        }
        session.addOutput(output)
        session.sessionPreset = .inputPriority
        do {
            try camera.lockForConfiguration()
            camera.activeFormat = format
            camera.unlockForConfiguration()
        } catch {
            session.removeOutput(output)
            session.removeInput(input)
            session.commitConfiguration()
            return .failed
        }
        session.commitConfiguration()

        guard let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(0),
              output.availableVideoPixelFormatTypes.contains(kCVPixelFormatType_32BGRA) else {
            session.beginConfiguration()
            session.removeOutput(output)
            session.removeInput(input)
            session.commitConfiguration()
            return .failed
        }
        connection.videoRotationAngle = 0
        if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
        var settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        if size.width * 3 == size.height * 4, size.width >= 1280 {
            // Same-aspect scaling keeps the detector and preview on the same field of view.
            settings[kCVPixelBufferWidthKey as String] = 1280
            settings[kCVPixelBufferHeightKey as String] = 960
            sensorFrameSize = Self.targetSize
        } else {
            sensorFrameSize = CGSize(width: Int(size.width), height: Int(size.height))
        }
        output.videoSettings = settings
        output.setSampleBufferDelegate(self, queue: queue)
        device = camera
        torchObservation = camera.observe(\.isTorchActive) { [weak self] _, _ in
            guard let self else { return }
            queue.async { self.publish(self.status) }
        }
        return nil
    }

    private static func preferredFormat(for camera: AVCaptureDevice) -> AVCaptureDevice.Format? {
        let formats = camera.formats.filter { format in
            !format.unsupportedCaptureOutputClasses.contains { $0 == AVCaptureVideoDataOutput.self } &&
                format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 24 }
        }
        func priority(_ format: AVCaptureDevice.Format) -> (Int, Int32) {
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let pixels = size.width * size.height
            let target = Int32(1280 * 960)
            if size.width * 3 == size.height * 4 {
                // CameraX prefers the nearest higher 4:3 resolution before falling back to a lower one.
                return pixels >= target ? (0, pixels - target) : (1, target - pixels)
            }
            return (2, abs(target - pixels))
        }
        return formats.min { priority($0) < priority($1) } ?? camera.activeFormat
    }

    func updatePreview(_ configuration: PreviewConfiguration) {
        queue.async {
            let previous = self.preview
            guard previous != configuration else { return }
            self.preview = configuration
            if previous.focusPoint != configuration.focusPoint, self.focusReset == nil {
                self.applyMetering(singleShot: false)
            }
        }
    }

    func focusOnGuide() {
        queue.async {
            guard self.session.isRunning, !self.session.isInterrupted else { return }
            self.focusReset?.cancel()
            self.applyMetering(singleShot: true)
            let reset = DispatchWorkItem { [weak self] in
                self?.focusReset = nil
                self?.applyMetering(singleShot: false)
            }
            self.focusReset = reset
            self.queue.asyncAfter(deadline: .now() + .seconds(3), execute: reset)
        }
    }

    private func applyGuideOptics() {
        withDeviceLock { device in
            let fov = Double(device.activeFormat.videoFieldOfView)
            let ratio = fov > 0 && fov < 180 ? 2 * tan(fov * .pi / 360) : 0
            device.videoZoomFactor = GuideOptics.zoom(sensorToFocalRatio: ratio,
                                                     closestFocusMM: Double(device.minimumFocusDistance),
                                                     deviceMaxZoom: Double(device.maxAvailableVideoZoomFactor))
        }
        applyMetering(singleShot: false)
    }

    private func applyMetering(singleShot: Bool) {
        withDeviceLock { device in
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = preview.focusPoint }
            if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = preview.focusPoint }
            let focus: AVCaptureDevice.FocusMode = singleShot && device.isFocusModeSupported(.autoFocus)
                ? .autoFocus : .continuousAutoFocus
            let exposure: AVCaptureDevice.ExposureMode = singleShot && device.isExposureModeSupported(.autoExpose)
                ? .autoExpose : .continuousAutoExposure
            if device.isFocusModeSupported(focus) { device.focusMode = focus }
            if device.isExposureModeSupported(exposure) { device.exposureMode = exposure }
        }
    }

    func toggleTorch() {
        queue.async {
            guard self.session.isRunning, !self.session.isInterrupted, let device = self.device,
                  device.hasTorch, device.isTorchAvailable else { return }
            self.withDeviceLock { device in
                let mode: AVCaptureDevice.TorchMode = device.torchMode == .on ? .off : .on
                if device.isTorchModeSupported(mode) { device.torchMode = mode }
            }
            self.publish(self.status)
        }
    }

    private func withDeviceLock(_ configure: (AVCaptureDevice) -> Void) {
        guard let device else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            configure(device)
        } catch {
            // Torch and metering can become unavailable if the system interrupts capture.
        }
    }

    private func publish(_ status: CameraStatus) {
        self.status = status
        let running = status == .running
        let update = CameraUpdate(status: status, hasTorch: running && device?.hasTorch == true,
                                  isTorchOn: running && device?.isTorchActive == true,
                                  zoomFactor: device?.videoZoomFactor ?? 1, sensorFrameSize: sensorFrameSize)
        DispatchQueue.main.async { [weak self] in self?.onUpdate?(update) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard status == .running, !paused, !session.isInterrupted,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        if size != sensorFrameSize {
            sensorFrameSize = size
            publish(status)
        }
        let frame = ScanPixelBuffer(value: buffer)
        let preview = preview
        delivery.offer {
            let uprightSize = preview.orientation.uprightSize(size)
            guard let area = preview.searchArea(in: uprightSize),
                  let upright = frame.upright(preview.orientation) else { return nil }
            return (ScanPixelBuffer(value: upright), area)
        }
    }
}
