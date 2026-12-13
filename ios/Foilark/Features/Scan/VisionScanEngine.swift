// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import FoilarkVision
import Foundation
import UIKit

// The one file of the Scan feature that sees FoilarkVision. The app target has its own `LoadedPacks` and
// `InstalledModel` (Platform/Packs); FoilarkVision's are named with their module here.

/// Copies a capture buffer into the engine's image type (Android `RecognitionEngine.toBgr`).
enum ScanFrameMaker {
    nonisolated static func make(_ buffer: ScanPixelBuffer) -> ScanFrame? {
        guard let image = BGRAImage(pixelBuffer: buffer.value) else { return nil }
        return ScanFrame(width: image.width, height: image.height, image: image)
    }
}

/// FoilarkVision's `RecognitionEngine` behind the Scan screen's `ScanEngine`: detection with the learned corner model
/// when the packs bring it (else the classic detector), identification without the OCR, then the OCR on demand.
final class VisionScanEngine: ScanEngine {
    private let engine: RecognitionEngine
    private let kind: DetectorKind
    let cardCount: Int
    let minOutlineScore: Double

    init(_ engine: RecognitionEngine) {
        self.engine = engine
        kind = engine.hasLearnedDetector ? .learned : .classic
        minOutlineScore = engine.hasLearnedDetector ? CornerDetector.defaultMinScore : defaultMinOutlineScore
        cardCount = engine.index.size
    }

    func detect(_ frame: ScanFrame, area: PixelRect) async throws -> Detection? {
        guard let image = frame.image as? BGRAImage else { return nil }
        return try await engine.detect(image, area: area, kind: kind)
    }

    func identify(_ frame: ScanFrame, detection: Detection?) async throws -> ScanIdentification {
        guard let image = frame.image as? BGRAImage else { throw RecognitionError.rectifyFailed(width: 0, height: 0) }
        return Self.identification(try await engine.identify(image, detection: detection, readNumber: false))
    }

    func readNumber(_ frame: ScanFrame, _ base: ScanIdentification) async -> ScanIdentification {
        guard let image = frame.image as? BGRAImage, let result = base.engineResult as? RecognitionResult else { return base }
        return Self.identification(await engine.readNumber(image, result: result))
    }

    func startAcceleration() async { await engine.startMetalUpgrade() }

    func settledBackend() async -> ScanBackend { await engine.settledBackend() == .metal ? .gpu : .cpu }

    private static func identification(_ result: RecognitionResult) -> ScanIdentification {
        let crop = result.crop
        return ScanIdentification(
            candidates: result.candidates, reranked: result.reranked, reading: result.reading, quad: result.quad,
            cropJpeg: {
                guard let image = crop.cgImage() else { return nil }
                return UIImage(cgImage: image).jpegData(compressionQuality: 0.9)
            },
            engineResult: result
        )
    }
}

extension PackManager: ScanPackSource {
    var pendingLanguages: Set<String> { wanted.subtracting(installed.packs.keys) }

    var syncState: PackSyncState { state }

    var installedKey: String {
        let model = installed.model?.dir.path ?? "-"
        let packs = installed.packs.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.dir.path)" }
        return ([model] + packs).joined(separator: "|")
    }

    /// Android `ScanViewModel.loadEngine`: checks and maps the installed packs, reports broken ones, then loads the
    /// models (off the main actor; the Metal upgrade is started by the screen once the CPU engine runs).
    func loadScanEngine() async -> ScanEngineLoad {
        let snapshot = installed
        let load = await Task.detached(priority: .userInitiated) { PackLoader.load(snapshot) }.value
        reportLoad(load)
        guard let loaded = load.loaded else { return .noLanguages(broken: installed.broken.union(load.broken)) }
        do {
            let engine = try await Task.detached(priority: .userInitiated) {
                // The pack loader verified the model files already: no checksums again here.
                let model = FoilarkVision.InstalledModel(
                    id: loaded.model.id, embedderFile: loaded.model.embedderFile, cornersFile: loaded.model.cornersFile
                )
                return try RecognitionEngine(packs: FoilarkVision.LoadedPacks(model: model, index: loaded.index),
                                             numberReader: VisionNumberReader())
            }.value
            return .loaded(VisionScanEngine(engine))
        } catch {
            return .failed(message: String(describing: error))
        }
    }
}
