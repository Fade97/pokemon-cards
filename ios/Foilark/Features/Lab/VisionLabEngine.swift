// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import FoilarkCore
import FoilarkVision
import Foundation

// The one file of the Lab that sees FoilarkVision. The app target has its own `LoadedPacks` and `InstalledModel`
// (Platform/Packs); FoilarkVision's are named with their module here.

/// FoilarkVision's `RecognitionEngine` behind the Lab's `LabEngine`.
final class VisionLabEngine: LabEngine {
    private let engine: RecognitionEngine
    let info: LabEngineInfo

    private init(engine: RecognitionEngine, info: LabEngineInfo) {
        self.engine = engine
        self.info = info
    }

    static func make(_ engine: RecognitionEngine) async -> VisionLabEngine {
        let model = await engine.info.model
        let cards = engine.index.cards
        let info = LabEngineInfo(
            model: model, cards: engine.index.size, unseenCards: cards.filter(\.unseen).count,
            languages: engine.index.languages, hasLearnedDetector: engine.hasLearnedDetector,
            learnedMinScore: CornerDetector.defaultMinScore, loadMs: engine.loadMs
        )
        return VisionLabEngine(engine: engine, info: info)
    }

    func makeFrame(cgImage: CGImage) -> LabFrame? {
        BGRAImage(cgImage: cgImage).map(Self.frame)
    }

    func makeFrame(pixelBuffer: ScanPixelBuffer) -> LabFrame? {
        BGRAImage(pixelBuffer: pixelBuffer.value).map(Self.frame)
    }

    private static func frame(_ image: BGRAImage) -> LabFrame {
        LabFrame(width: image.width, height: image.height, payload: image, render: { image.cgImage() })
    }

    private static func image(_ frame: LabFrame) throws -> BGRAImage {
        guard let image = frame.payload as? BGRAImage else { throw RecognitionError.rectifyFailed(width: 0, height: 0) }
        return image
    }

    func detect(_ frame: LabFrame, area: PixelRect?, kind: LabDetector) async throws -> Detection? {
        try await engine.detect(Self.image(frame), area: area, kind: kind == .learned ? .learned : .classic)
    }

    func identify(
        _ frame: LabFrame, detection: Detection?, readNumber: Bool, detectMs: Double, languages: Set<String>?
    ) async throws -> LabResult {
        Self.result(try await engine.identify(
            Self.image(frame), detection: detection, readNumber: readNumber, detectMs: detectMs, languages: languages
        ))
    }

    func identifyTwoPass(
        _ frame: LabFrame, first: Detection?, readNumber: Bool, detectMs: Double, languages: Set<String>?
    ) async throws -> LabResult {
        Self.result(try await engine.identifyTwoPass(
            Self.image(frame), first: first, readNumber: readNumber, detectMs: detectMs, languages: languages
        ))
    }

    func rectifiedCrop(_ frame: LabFrame, quad: Quad, width: Int, height: Int) async -> CGImage? {
        guard let image = try? Self.image(frame) else { return nil }
        return (try? RecognitionEngine.rectify(image, quad: quad, width: width, height: height))?.cgImage()
    }

    func startMetalUpgrade() async { await engine.startMetalUpgrade() }

    func settledBackend() async -> LabBackend {
        await engine.settledBackend() == .metal ? .metal : .cpu
    }

    func metalUnavailableReason() async -> String? { await engine.metalUnavailableReason }

    private static func result(_ r: RecognitionResult) -> LabResult {
        LabResult(
            frameWidth: r.frameWidth, frameHeight: r.frameHeight, found: r.found, quad: r.quad,
            detectionScore: r.detectionScore, flipped: r.flipped, candidates: r.candidates, reranked: r.reranked,
            reading: r.reading, ocrText: r.ocrText, crop: r.crop.cgImage(),
            timings: LabTimings(
                detect: r.timings.detect, embed: r.timings.embed, knn: r.timings.knn, ocr: r.timings.ocr,
                total: r.timings.total
            ),
            secondPass: r.secondPass
        )
    }
}

extension PackManager {
    /// Android `LabViewModel.loadEngine` for the installed language packs (the lab has no bundled assets on iOS):
    /// checks and maps them, reports broken ones, then loads the models off the main actor with the CPU embedder.
    func loadLabEngine() async throws -> any LabEngine {
        let snapshot = installed
        let load = await Task.detached(priority: .userInitiated) { PackLoader.load(snapshot) }.value
        reportLoad(load)
        guard let loaded = load.loaded else { throw LabEngineError.noPacks }
        let engine = try await Task.detached(priority: .userInitiated) {
            // The pack loader verified the model files already: no checksums again here.
            let model = FoilarkVision.InstalledModel(
                id: loaded.model.id, embedderFile: loaded.model.embedderFile, cornersFile: loaded.model.cornersFile
            )
            return try RecognitionEngine(
                packs: FoilarkVision.LoadedPacks(model: model, index: loaded.index), numberReader: VisionNumberReader()
            )
        }.value
        return await VisionLabEngine.make(engine)
    }
}
