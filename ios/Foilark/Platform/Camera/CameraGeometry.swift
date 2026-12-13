// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import FoilarkCore

enum CameraOrientation: Int, Sendable {
    case landscapeRight = 0
    case portrait = 90
    case landscapeLeft = 180
    case portraitUpsideDown = 270

    func uprightSize(_ sensorSize: CGSize) -> CGSize {
        switch self {
        case .portrait, .portraitUpsideDown:
            CGSize(width: sensorSize.height, height: sensorSize.width)
        case .landscapeLeft, .landscapeRight:
            sensorSize
        }
    }
}

enum CameraPreviewScaling: Sendable {
    case fill, fit
}

/// Maps points in the preview layer's local coordinate space to upright, top-left-origin image pixels.
struct CameraPreviewGeometry: Equatable, Sendable {
    let bounds: CGRect
    let frameSize: CGSize
    let frameInLayer: CGRect

    init?(bounds: CGRect, frameSize: CGSize, scaling: CameraPreviewScaling, projectedFrame: CGRect? = nil) {
        guard bounds.width > 0, bounds.height > 0, frameSize.width > 0, frameSize.height > 0 else { return nil }
        self.bounds = bounds
        self.frameSize = frameSize
        if let projectedFrame, projectedFrame.width > 0, projectedFrame.height > 0, !projectedFrame.isInfinite {
            frameInLayer = projectedFrame
        } else {
            let xScale = bounds.width / frameSize.width
            let yScale = bounds.height / frameSize.height
            let scale = scaling == .fill ? max(xScale, yScale) : min(xScale, yScale)
            let width = frameSize.width * scale
            let height = frameSize.height * scale
            frameInLayer = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
        }
    }

    var layerToPixelTransform: CGAffineTransform {
        let xScale = frameSize.width / frameInLayer.width
        let yScale = frameSize.height / frameInLayer.height
        return CGAffineTransform(a: xScale, b: 0, c: 0, d: yScale,
                                 tx: -frameInLayer.minX * xScale, ty: -frameInLayer.minY * yScale)
    }

    var pixelToLayerTransform: CGAffineTransform { layerToPixelTransform.inverted() }

    var guideInLayer: CGRect {
        defaultGuideInPixels.applying(pixelToLayerTransform)
    }

    /// The detector searches the visible guide plus Android's 7% margin, with edges truncated and clamped.
    func searchArea(for guideInLayer: CGRect? = nil) -> PixelRect? {
        let guide = guideInLayer?.applying(layerToPixelTransform) ?? defaultGuideInPixels
        guard !guide.isEmpty, guide.intersects(CGRect(origin: .zero, size: frameSize)),
              [guide.minX, guide.minY, guide.maxX, guide.maxY].allSatisfy(\.isFinite) else { return nil }
        if guideInLayer == nil, guide == Self.box(in: frameSize) {
            return ScanGuide.forFrame(width: Int(frameSize.width), height: Int(frameSize.height)).searchArea
        }
        let xMargin = ScanGuide.margin * guide.width
        let yMargin = ScanGuide.margin * guide.height
        let left = Int(max(0, guide.minX - xMargin))
        let top = Int(max(0, guide.minY - yMargin))
        let right = Int(min(frameSize.width, guide.maxX + xMargin))
        let bottom = Int(min(frameSize.height, guide.maxY + yMargin))
        guard right > left, bottom > top else { return nil }
        return PixelRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    private var defaultGuideInPixels: CGRect {
        let wholeFrameGuide = Self.box(in: frameSize)
        if bounds.insetBy(dx: -0.001, dy: -0.001).contains(wholeFrameGuide.applying(pixelToLayerTransform)) {
            return wholeFrameGuide
        }
        // Aspect fill can hide part of the full-frame guide. Apply the same guide proportions to the area
        // the user can see, then keep the detector's margin in the full image.
        let visible = bounds.applying(layerToPixelTransform).intersection(CGRect(origin: .zero, size: frameSize))
        let box = Self.box(in: visible.size)
        return box.offsetBy(dx: visible.midX - box.midX, dy: visible.midY - box.midY)
    }

    private static func box(in size: CGSize) -> CGRect {
        let box = ScanGuide.forFrame(width: Int(size.width), height: Int(size.height)).box
        return CGRect(x: box[0].x, y: box[0].y, width: box[2].x - box[0].x, height: box[2].y - box[0].y)
    }
}

enum GuideOptics {
    static let cardHeightMM = 88.0
    static let focusMargin = 1.3
    static let maxZoom = 1.9

    /// iOS reports field of view instead of the sensor width and focal length. Their ratio is 2*tan(FOV/2).
    static func zoom(sensorToFocalRatio: Double, closestFocusMM: Double, deviceMaxZoom: Double) -> Double {
        guard sensorToFocalRatio > 0, closestFocusMM > 0 else { return 1 }
        let wanted = focusMargin * closestFocusMM * ScanGuide.height * sensorToFocalRatio / cardHeightMM
        return min(max(1, wanted), max(1, min(deviceMaxZoom, maxZoom)))
    }
}
