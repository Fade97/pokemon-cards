// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import SwiftUI
import UIKit

struct CameraPreviewView: UIViewRepresentable {
    let controller: CameraController
    var scaling: CameraPreviewScaling
    /// Optional overlay guide in local view points. With no override, draw geometry.guideInLayer.
    var guideInLayer: CGRect?
    var onGeometryChange: (CameraPreviewGeometry?) -> Void

    private let sensorFrameSize: CGSize
    private let status: CameraStatus

    init(controller: CameraController, scaling: CameraPreviewScaling = .fill, guideInLayer: CGRect? = nil,
         onGeometryChange: @escaping (CameraPreviewGeometry?) -> Void = { _ in }) {
        self.controller = controller
        self.scaling = scaling
        self.guideInLayer = guideInLayer
        self.onGeometryChange = onGeometryChange
        sensorFrameSize = controller.sensorFrameSize
        status = controller.status
    }

    func makeUIView(context: Context) -> CameraPreviewSurface { CameraPreviewSurface() }

    func updateUIView(_ view: CameraPreviewSurface, context: Context) {
        view.configure(controller: controller, sensorFrameSize: sensorFrameSize, scaling: scaling,
                       guideInLayer: guideInLayer, running: status == .running, onGeometryChange: onGeometryChange)
    }

    static func dismantleUIView(_ view: CameraPreviewSurface, coordinator: ()) {
        view.disconnect()
    }
}

@MainActor
final class CameraPreviewSurface: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    private var videoLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    private weak var controller: CameraController?
    private var sensorFrameSize: CGSize = .zero
    private var scaling: CameraPreviewScaling = .fill
    private var guideInLayer: CGRect?
    private var onGeometryChange: ((CameraPreviewGeometry?) -> Void)?
    private var geometry: CameraPreviewGeometry?
    private var awaitingGeometryCallback = false
    private var orientation: CameraOrientation = .portrait
    private var observingOrientation = false
    private var running = false

    func configure(controller: CameraController, sensorFrameSize: CGSize, scaling: CameraPreviewScaling,
                   guideInLayer: CGRect?, running: Bool, onGeometryChange: @escaping (CameraPreviewGeometry?) -> Void) {
        if self.controller !== controller {
            self.controller = controller
            controller.attachPreview(to: videoLayer)
            clipsToBounds = true
        }
        videoLayer.videoGravity = scaling == .fill ? .resizeAspectFill : .resizeAspect
        self.sensorFrameSize = sensorFrameSize
        self.scaling = scaling
        self.guideInLayer = guideInLayer
        self.running = running
        self.onGeometryChange = onGeometryChange
        setNeedsLayout()
    }

    func disconnect() {
        observeDeviceOrientation(false)
        videoLayer.session = nil
        controller = nil
        onGeometryChange = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        observeDeviceOrientation(window != nil)
        setNeedsLayout()
    }

    private func observeDeviceOrientation(_ observe: Bool) {
        guard observe != observingOrientation else { return }
        observingOrientation = observe
        let name = UIDevice.orientationDidChangeNotification
        if observe {
            NotificationCenter.default.addObserver(self, selector: #selector(orientationDidChange), name: name, object: nil)
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        } else {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
        }
    }

    @objc private func orientationDidChange() {
        // Consult the interface at layout time. A face-up device or a rotation-locked scene keeps its interface orientation.
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let controller, let scene = window?.windowScene else { return }
        switch scene.effectiveGeometry.interfaceOrientation {
        case .portrait: orientation = .portrait
        case .portraitUpsideDown: orientation = .portraitUpsideDown
        case .landscapeLeft: orientation = .landscapeLeft
        case .landscapeRight: orientation = .landscapeRight
        default: break
        }
        if let connection = videoLayer.connection {
            let angle = CGFloat(orientation.rawValue)
            if connection.videoRotationAngle != angle, connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }

        let hasVideo = running && videoLayer.connection != nil
        let imageRect = hasVideo ? videoLayer.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1)) : nil
        let newGeometry = CameraPreviewGeometry(bounds: videoLayer.bounds, frameSize: orientation.uprightSize(sensorFrameSize),
                                                scaling: scaling, projectedFrame: imageRect)
        let guide = guideInLayer ?? newGeometry?.guideInLayer
        var focusPoint = CGPoint(x: 0.5, y: 0.5)
        if let guide, hasVideo {
            let point = videoLayer.captureDevicePointConverted(fromLayerPoint: CGPoint(x: guide.midX, y: guide.midY))
            if point.x.isFinite, point.y.isFinite {
                focusPoint = CGPoint(x: min(1, max(0, point.x)), y: min(1, max(0, point.y)))
            }
        }
        controller.updatePreview(orientation: orientation, geometry: newGeometry, guideInLayer: guideInLayer, focusPoint: focusPoint)
        guard geometry != newGeometry else { return }
        geometry = newGeometry
        guard !awaitingGeometryCallback else { return }
        awaitingGeometryCallback = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            awaitingGeometryCallback = false
            onGeometryChange?(geometry)
        }
    }
}
