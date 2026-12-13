// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import FoilarkCore
import Foundation

// The Lab talks to the recognition engine through this small surface, so the view model, the real-photo evaluation and
// the tests never need FoilarkVision (LiteRT, OpenCV): `VisionLabEngine` is the one adapter that does.

/// Which detector finds the card outline (Android `DetectorKind`, in this order: `entries`).
enum LabDetector: String, CaseIterable, Sendable {
    case learned, classic

    /// The name in the results file (`kind.name` on Android).
    var configName: String { rawValue.uppercased() }
}

/// Where the embedder runs. The raw values are the names the engine reports.
enum LabBackend: String, Sendable {
    case cpu = "CPU"
    case metal = "Metal"
}

/// What the Lab shows of a loaded engine (Android `EngineState.Ready` and `ModelInfo`).
struct LabEngineInfo: Equatable, Sendable {
    var model: String
    var cards: Int
    var unseenCards: Int
    /// Languages in the index, sorted.
    var languages: [String]
    var hasLearnedDetector: Bool
    /// The learned detector's default minimum outline score (`CornerDetector.defaultMinScore`).
    var learnedMinScore: Double
    var loadMs: Double

    func defaultMinScore(for detector: LabDetector) -> Double {
        detector == .learned ? learnedMinScore : defaultMinOutlineScore
    }
}

/// How long each step took, in milliseconds (Android `Timings`).
struct LabTimings: Equatable, Sendable {
    var detect: Double
    var embed: Double
    var knn: Double
    var ocr: Double
    var total: Double

    static let zero = LabTimings(detect: 0, embed: 0, knn: 0, ocr: 0, total: 0)
}

/// An image the engine can work on: its size, the engine's own pixel type, and a way to show it. Created by the engine
/// (`LabEngine.makeFrame`), so the Lab never touches the engine's image type.
final class LabFrame: @unchecked Sendable {
    let width: Int
    let height: Int
    /// The engine's image; only the engine that made the frame reads it. Immutable, so it is safe to share.
    let payload: any Sendable
    private let renderer: @Sendable () -> CGImage?

    init(width: Int, height: Int, payload: any Sendable = 0, render: @escaping @Sendable () -> CGImage? = { nil }) {
        self.width = width
        self.height = height
        self.payload = payload
        renderer = render
    }

    func render() -> CGImage? { renderer() }
}

/// The result of one frame or photo (Android `RecognitionResult`).
struct LabResult: @unchecked Sendable {
    let frameWidth: Int
    let frameHeight: Int
    /// False when no card outline was found and the centred fallback box was used.
    let found: Bool
    /// Card corners in frame pixels, TL, TR, BR, BL of the card as recognized (after the 180° check).
    let quad: Quad
    let detectionScore: Double
    /// The card was upside down in the frame.
    let flipped: Bool
    /// Top 5 by embedding similarity.
    let candidates: [Match]
    /// `candidates` after the collector-number rerank.
    let reranked: [Match]
    let reading: NumberReading?
    /// The text Vision read from the number strip, lines joined by " | ".
    let ocrText: String?
    /// The rectified, upright crop that was embedded (an immutable image).
    let crop: CGImage?
    let timings: LabTimings
    /// The crop of the second detector pass was kept (two-pass identification).
    let secondPass: Bool

    var best: Match { reranked[0] }

    /// Similarity gap between the best and the second-best candidate by embedding.
    var margin: Float { candidates.count > 1 ? candidates[0].similarity - candidates[1].similarity : candidates[0].similarity }
}

/// The recognition engine as the Lab uses it (Android `RecognitionEngine`).
protocol LabEngine: AnyObject, Sendable {
    var info: LabEngineInfo { get }

    /// An upright photo as an engine frame (Android `RecognitionEngine.toBgr(bitmap)`).
    func makeFrame(cgImage: CGImage) -> LabFrame?
    /// A copy of an upright camera frame; nil for another pixel format.
    func makeFrame(pixelBuffer: ScanPixelBuffer) -> LabFrame?

    /// The card outline inside `area` (nil = the whole frame), or nil when there is none.
    func detect(_ frame: LabFrame, area: PixelRect?, kind: LabDetector) async throws -> Detection?
    func identify(
        _ frame: LabFrame, detection: Detection?, readNumber: Bool, detectMs: Double, languages: Set<String>?
    ) async throws -> LabResult
    /// Two-pass identification for single photos (issue #78); the learned outline only.
    func identifyTwoPass(
        _ frame: LabFrame, first: Detection?, readNumber: Bool, detectMs: Double, languages: Set<String>?
    ) async throws -> LabResult
    /// The card in `frame` warped to an upright `width` × `height` crop; `quad` is TL, TR, BR, BL.
    func rectifiedCrop(_ frame: LabFrame, quad: Quad, width: Int, height: Int) async -> CGImage?

    /// Starts compiling the Metal embedder in the background; recognition keeps running on the CPU meanwhile.
    func startMetalUpgrade() async
    /// The backend once a started Metal upgrade has finished (immediately the current one otherwise).
    func settledBackend() async -> LabBackend
    /// Why the Metal upgrade was not used; nil while it runs, after success or when it was never started.
    func metalUnavailableReason() async -> String?
}

/// Loads the engine from the installed language packs (Android `LabViewModel.loadEngine`).
typealias LabEngineLoader = @MainActor @Sendable () async throws -> any LabEngine

enum LabEngineError: Error, CustomStringConvertible {
    case noPacks

    var description: String {
        switch self {
        case .noPacks: "no usable language pack"
        }
    }
}
