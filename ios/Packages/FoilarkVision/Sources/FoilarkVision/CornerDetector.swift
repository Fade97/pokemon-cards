// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import FoilarkCore
import FoilarkCV
import Foundation

/// Learned card-corner detector on LiteRT, the iOS port of Android's `recognition/CornerDetector.kt` (`ml/` README,
/// "Learned corner detector: exact I/O"). It looks at the live-scan guide area only and finds the printed card edge,
/// not the sleeve, toploader or binder-pocket edge.
///
/// Input: the guide area stretched (no letterbox) to 192 × 256 with OpenCV `INTER_AREA`, float32 NHWC RGB in [0, 1];
/// normalisation is inside the model. Output `[1, 4, 3]`: per corner (TL, TR, BR, BL as seen in the image) x and y in
/// [0, 1] of the guide area, and the heatmap peak probability. The mean of the four peaks is the detection score
/// (no card ≈ < 0.08–0.10). Runs on the CPU (XNNPACK), like Android's interpreter.
///
/// Not thread-safe: one `detect` call at a time per instance.
public final class CornerDetector {
    public static let width = 192
    public static let height = 256
    /// Mean corner peak below which the frame counts as "no card" (synthetic: no card ≤ 0.08 at the 95th pct). The
    /// scanner's outline gate uses it as `minScore` with this detector (Android `ScanViewModel`).
    public static let defaultMinScore = 0.10

    private let runner: LiteRTRunner

    public init(modelURL: URL, threads: Int = 4) throws {
        runner = try LiteRTRunner(modelPath: modelURL.path, accelerator: .cpu(threads: threads))
        let inputCount = Self.width * Self.height * 3
        guard runner.inputCount == inputCount, runner.outputCount == 12 else {
            throw EmbedderError.invalidInput(
                "corner model has \(runner.inputCount) inputs / \(runner.outputCount) outputs, expected \(inputCount) / 12"
            )
        }
    }

    /// Corners of the card inside `area` of a frame, in frame pixels; score = mean corner peak.
    public func detect(_ frame: BGRAImage, area: PixelRect) throws -> Detection {
        let output = try runner.runOnce(Self.modelInput(frame, area: area))
        return Self.detection(output: output, area: area)
    }

    /// The model input: `area` resized to 192 × 256 (`INTER_AREA`), BGR → RGB, bytes / 255.
    static func modelInput(_ frame: BGRAImage, area: PixelRect) throws -> [Float] {
        let region = CGRect(x: area.x, y: area.y, width: area.width, height: area.height)
        guard let resized = FoilarkCV.resizeArea(
            frame.data, width: frame.width, height: frame.height, bytesPerRow: frame.bytesPerRow, region: region,
            outWidth: width, outHeight: height
        ), let image = BGRAImage(data: resized, width: width, height: height) else {
            throw EmbedderError.invalidInput("guide area \(area) does not fit the \(frame.width)×\(frame.height) frame")
        }
        return image.rgbFloats()
    }

    /// Android's post-processing: corner (x, y) in [0, 1] of the area → frame pixels, score = mean of the peaks.
    static func detection(output: [Float], area: PixelRect) -> Detection {
        let points = (0..<4).map { i in
            Pt(Double(area.x) + Double(output[3 * i]) * Double(area.width),
               Double(area.y) + Double(output[3 * i + 1]) * Double(area.height))
        }
        let score = (0..<4).reduce(0.0) { $0 + Double(output[3 * $1 + 2]) } / 4
        return Detection(quad: Quad(points[0], points[1], points[2], points[3]), score: score)
    }

    /// Whether a learned detection passes the app's corner gate (`detect_app` in ml/detect.py): score ≥
    /// ``defaultMinScore`` and a card-like shape. The live scanner applies the same rule through `outlineGate`.
    public static func passesGate(_ detection: Detection, minScore: Double = defaultMinScore) -> Bool {
        detection.score >= minScore && detection.quad.looksLikeCard()
    }
}

extension LiteRTRunner {
    func runOnce(_ input: [Float]) throws -> [Float] {
        try input.withUnsafeBufferPointer { try run($0) }
    }
}
