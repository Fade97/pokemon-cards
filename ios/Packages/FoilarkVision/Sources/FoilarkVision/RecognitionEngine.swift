// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import CryptoKit
import Dispatch
import FoilarkCore
import FoilarkCV
import Foundation
import os

/// How long each step took, in milliseconds (Android `Timings`; Double here, Android rounds to whole ms).
public struct Timings: Equatable, Sendable {
    public var detect: Double
    public var embed: Double
    public var knn: Double
    public var ocr: Double
    public var total: Double

    public init(detect: Double, embed: Double, knn: Double, ocr: Double, total: Double) {
        self.detect = detect
        self.embed = embed
        self.knn = knn
        self.ocr = ocr
        self.total = total
    }

    public static let zero = Timings(detect: 0, embed: 0, knn: 0, ocr: 0, total: 0)

    public static func + (a: Timings, b: Timings) -> Timings {
        Timings(detect: a.detect + b.detect, embed: a.embed + b.embed, knn: a.knn + b.knn, ocr: a.ocr + b.ocr,
                total: a.total + b.total)
    }
}

/// Which detector finds the card outline (Android `DetectorKind`).
public enum DetectorKind: String, Sendable {
    case learned
    case classic
}

/// The result of one frame or photo (Android `RecognitionResult`).
public struct RecognitionResult: Sendable {
    public let frameWidth: Int
    public let frameHeight: Int
    /// False when no card outline was found and the centred fallback box was used.
    public let found: Bool
    /// Card corners in frame pixels, TL, TR, BR, BL of the card as recognized (after the 180° check).
    public let quad: Quad
    public let detectionScore: Double
    /// The card was upside down in the frame.
    public let flipped: Bool
    /// Top 5 by embedding similarity.
    public let candidates: [Match]
    /// `candidates` after the collector-number rerank.
    public let reranked: [Match]
    public let reading: NumberReading?
    public let ocrText: String?
    /// The rectified, upright 252 × 352 card crop that was embedded.
    public let crop: BGRAImage
    /// For ``RecognitionEngine/identifyTwoPass(_:first:readNumber:detectMs:languages:)``: both passes added up.
    public let timings: Timings
    /// The crop of the second detector pass was kept (two-pass identification).
    public let secondPass: Bool

    public var best: Match { reranked[0] }

    /// Similarity gap between the best and the second-best candidate by embedding.
    public var margin: Float { candidates[0].similarity - candidates[1].similarity }

    func with(
        reranked: [Match]? = nil, reading: NumberReading?? = nil, ocrText: String?? = nil, timings: Timings? = nil,
        secondPass: Bool? = nil
    ) -> RecognitionResult {
        RecognitionResult(
            frameWidth: frameWidth, frameHeight: frameHeight, found: found, quad: quad, detectionScore: detectionScore,
            flipped: flipped, candidates: candidates, reranked: reranked ?? self.reranked,
            reading: reading ?? self.reading, ocrText: ocrText ?? self.ocrText, crop: crop,
            timings: timings ?? self.timings, secondPass: secondPass ?? self.secondPass
        )
    }
}

/// Model metadata. `backend` is where the embedder actually runs (Android `ModelInfo`).
public struct ModelInfo: Equatable, Sendable {
    public let model: String
    public let dim: Int
    public let cards: Int
    /// File name of the learned corner model, nil without one.
    public let corners: String?
    public let backend: EmbedderBackend
}

/// The pack model files on disk (Android `InstalledModel`).
public struct InstalledModel: Sendable {
    public let id: String
    public let embedderFile: URL
    /// The learned corner detector (`corners-<sha>.tflite`), nil when the pack has none.
    public let cornersFile: URL?
    /// When set, ``RecognitionEngine`` checks the file's SHA-256 before loading it (``PackChecksums``). The pack
    /// loader may leave them nil when it has verified the files already.
    public let embedderSha256: String?
    public let cornersSha256: String?

    public init(id: String, embedderFile: URL, cornersFile: URL?, embedderSha256: String? = nil, cornersSha256: String? = nil) {
        self.id = id
        self.embedderFile = embedderFile
        self.cornersFile = cornersFile
        self.embedderSha256 = embedderSha256
        self.cornersSha256 = cornersSha256
    }
}

/// The installed, already checked language packs the engine runs on (Android `LoadedPacks`): the shared model files
/// and the reference index (cards and embedding rows of every usable language, one after the other). Downloading and
/// storing packs is the pack store's job; this is only its output.
public struct LoadedPacks: Sendable {
    public let model: InstalledModel
    public let index: ReferenceIndex
    public let languages: Set<String>

    public var cards: [RefCard] { index.cards }
    public var dim: Int { index.dim }

    public init(model: InstalledModel, index: ReferenceIndex) {
        self.model = model
        self.index = index
        self.languages = Set(index.languages)
    }

    /// Builds the index from verified pack contents (FoilarkCore ``PackContent``, one per language).
    public init(model: InstalledModel, packs: [PackContent]) throws {
        self.init(model: model, index: try ReferenceIndex(packs: packs))
    }
}

public enum RecognitionError: Error, CustomStringConvertible, Sendable {
    case rectifyFailed(width: Int, height: Int)

    public var description: String {
        switch self {
        case let .rectifyFailed(width, height): "rectifying the card to \(width)×\(height) failed"
        }
    }
}

/// The on-device recognition pipeline, the iOS port of Android's `recognition/RecognitionEngine.kt` (mirroring
/// ml/pipeline.py): classic-CV detection (FoilarkCV) or the learned corner model → rectify to 63:88 → embedding
/// (LiteRT) for the crop and its 180° rotation → cosine kNN over the reference index with the 180° check
/// (FoilarkCore) → collector-number OCR (``NumberReader``, Apple Vision in the app) → rerank.
///
/// An actor on its own serial dispatch queue: the work is synchronous CPU work (and an OCR wait of up to
/// ``ocrTimeoutMs``) that must not block Swift's cooperative thread pool. Frames go in as ``BGRAImage``
/// (`BGRAImage(pixelBuffer:)` for a camera frame, `BGRAImage(cgImage:)` for an upright photo).
///
/// The embedder starts on the CPU, the parity reference. ``startMetalUpgrade()`` compiles the Metal embedder in the
/// background (≈ 31 s on the CI simulator) and switches to it only if it agrees with the CPU (``Embedder``).
public actor RecognitionEngine {
    /// Upper bound for one number OCR, so a stuck OCR task cannot block the recognition queue. While a timed-out read
    /// still runs, the next reads are skipped (``TimedNumberReader``).
    public static let ocrTimeoutMs = 5_000
    public static let cropWidth = 252
    public static let cropHeight = 352
    /// The number strip (`NUM_BOX` in ml/pipeline.py) is cut from a rectification of this size and upscaled 2×.
    public static let numberCardWidth = 630
    public static let numberCardHeight = 880

    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "RecognitionEngine")

    private let queue: DispatchSerialQueue
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    public nonisolated let index: ReferenceIndex
    /// Whether the packs bring the learned corner detector.
    public nonisolated let hasLearnedDetector: Bool
    /// Time to load the CPU embedder and the corner model, milliseconds.
    public nonisolated let loadMs: Double

    private var embedder: Embedder
    private let cornerDetector: CornerDetector?
    private let numberOcr: TimedNumberReader
    private let model: InstalledModel
    private let threads: Int
    private var metalUpgrade: Task<EmbedderBackend, Never>?

    /// Where the embedder runs right now.
    public private(set) var backend: EmbedderBackend = .cpu
    /// Why the Metal upgrade was not used; nil while it runs, when it succeeded or when it was never started.
    public private(set) var metalUnavailableReason: String?

    public var info: ModelInfo {
        ModelInfo(model: model.id, dim: index.dim, cards: index.size, corners: model.cornersFile?.lastPathComponent,
                  backend: backend)
    }

    /// Loads the installed packs (Android `RecognitionEngine.load(packs, …)`) with the CPU embedder.
    ///
    /// - Parameters:
    ///   - numberReader: the OCR; ``VisionNumberReader`` in the app.
    ///   - threads: CPU threads for both models (Android uses 4).
    public init(packs: LoadedPacks, numberReader: any NumberReader, threads: Int = 4) throws {
        queue = DispatchSerialQueue(label: "de.fabianduerkop.foilark.recognition", qos: .userInitiated)
        let started = DispatchTime.now()
        try Self.verify(packs.model.embedderFile, expected: packs.model.embedderSha256)
        if let corners = packs.model.cornersFile { try Self.verify(corners, expected: packs.model.cornersSha256) }
        let embedder = try Embedder(modelURL: packs.model.embedderFile, threads: threads)
        guard embedder.dim == packs.dim else {
            throw PackIntegrityException("model dim \(embedder.dim) != index dim \(packs.dim)")
        }
        self.embedder = embedder
        cornerDetector = try packs.model.cornersFile.map { try CornerDetector(modelURL: $0, threads: threads) }
        hasLearnedDetector = cornerDetector != nil
        numberOcr = TimedNumberReader(reader: numberReader, timeoutMs: Self.ocrTimeoutMs)
        index = packs.index
        model = packs.model
        self.threads = threads
        loadMs = Self.ms(since: started)
    }

    /// Android `verifyChecksum` on a model file. Hashes with CryptoKit (streamed): FoilarkCore's portable
    /// `PackChecksums.sha256Hex(file:)` gives the same hex but took ≈ 5 s per 9 MB model in a Debug simulator build.
    private static func verify(_ file: URL, expected: String?) throws {
        guard let expected else { return }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual == expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            throw PackIntegrityException(
                "\(file.lastPathComponent) is damaged or from another pack: SHA-256 \(actual), expected \(expected)"
            )
        }
    }

    // MARK: - Backend

    /// Compiles the Metal embedder in the background and switches to it when it loads, runs every op and agrees with
    /// the CPU on the probe image; recognition keeps running on the CPU meanwhile. Calling it again does nothing.
    public func startMetalUpgrade() {
        guard metalUpgrade == nil else { return }
        let url = model.embedderFile, threads = threads
        metalUpgrade = Task {
            let built = await Self.buildMetalEmbedder(url: url, threads: threads)
            return await self.adopt(built)
        }
    }

    /// The backend once a started Metal upgrade has finished (immediately the current one otherwise).
    public func settledBackend() async -> EmbedderBackend {
        if let metalUpgrade { return await metalUpgrade.value }
        return backend
    }

    /// Carries a freshly built, not yet shared embedder from the build queue to the actor.
    private final class EmbedderHandoff: @unchecked Sendable {
        let embedder: Embedder?
        let failure: String?

        init(embedder: Embedder?, failure: String?) {
            self.embedder = embedder
            self.failure = failure
        }
    }

    private static func buildMetalEmbedder(url: URL, threads: Int) async -> EmbedderHandoff {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let started = DispatchTime.now()
                do {
                    let embedder = try Embedder(modelURL: url, threads: threads, preferMetal: true)
                    RecognitionEngine.log.info(
                        "Metal upgrade: \(embedder.backend.rawValue, privacy: .public) after \(RecognitionEngine.ms(since: started), privacy: .public) ms"
                    )
                    if embedder.backend == .metal {
                        continuation.resume(returning: EmbedderHandoff(embedder: embedder, failure: nil))
                    } else {
                        continuation.resume(returning: EmbedderHandoff(
                            embedder: nil, failure: embedder.metalUnavailableReason ?? "Metal not used"
                        ))
                    }
                } catch {
                    continuation.resume(returning: EmbedderHandoff(embedder: nil, failure: "\(error)"))
                }
            }
        }
    }

    private func adopt(_ handoff: EmbedderHandoff) -> EmbedderBackend {
        if let metal = handoff.embedder, metal.dim == index.dim {
            embedder = metal
            backend = .metal
            metalUnavailableReason = nil
        } else {
            metalUnavailableReason = handoff.failure ?? "Metal embedder has another dim"
        }
        return backend
    }

    // MARK: - Pipeline

    /// Recognizes the card in an upright frame or photo: ``detect(_:area:kind:)`` on the whole image (classic), then
    /// ``identify(_:detection:readNumber:detectMs:languages:)``.
    public func recognize(_ frame: BGRAImage, readNumber: Bool = true, languages: Set<String>? = nil) throws -> RecognitionResult {
        let started = DispatchTime.now()
        let detection = try detect(frame)
        return try identify(frame, detection: detection, readNumber: readNumber, detectMs: Self.ms(since: started),
                            languages: languages)
    }

    /// One camera frame of the live scan: detect inside `guide` (the scan guide's search area; nil = whole frame)
    /// with `kind`, then identify. The caller gates the detection (``CornerDetector/defaultMinScore`` for the learned
    /// detector, FoilarkCore's `defaultMinOutlineScore` for the classic one) before trusting the result.
    public func scan(
        _ frame: BGRAImage, guide: PixelRect?, kind: DetectorKind, readNumber: Bool = false, languages: Set<String>? = nil
    ) throws -> (detection: Detection?, result: RecognitionResult) {
        let started = DispatchTime.now()
        let detection = try detect(frame, area: guide, kind: kind)
        let result = try identify(frame, detection: detection, readNumber: readNumber, detectMs: Self.ms(since: started),
                                  languages: languages)
        return (detection, result)
    }

    /// Finds the card outline only; cheap compared with ``identify(_:detection:readNumber:detectMs:languages:)``.
    /// With `area`, only that part of the frame is searched (the live-scan guide); the quad is in full-frame pixels.
    /// The learned detector was trained on the guide area only; without a guide the classic one is used.
    public func detect(_ frame: BGRAImage, area: PixelRect? = nil, kind: DetectorKind = .classic) throws -> Detection? {
        if kind == .learned, let cornerDetector, let area { return try cornerDetector.detect(frame, area: area) }
        let guide = area.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
        guard let found = FoilarkCV.detectCard(
            frame.data, width: frame.width, height: frame.height, bytesPerRow: frame.bytesPerRow, guideRect: guide
        ), let quad = Quad(points: found.quad.map { Pt(Double($0.x), Double($0.y)) }) else { return nil }
        return Detection(quad: quad, score: found.score)
    }

    /// Identifies the card inside `detection` (or the centred fallback box when nil): rectify, embed both
    /// orientations, kNN with the 180° check, number OCR, rerank. `detectMs` is reported as the detection time;
    /// `languages` limits the search (nil = all).
    public func identify(
        _ frame: BGRAImage, detection: Detection?, readNumber: Bool = true, detectMs: Double = 0,
        languages: Set<String>? = nil
    ) throws -> RecognitionResult {
        let t1 = DispatchTime.now()
        let quad = detection?.quad ?? ScanGuide.centerCropFallback(width: frame.width, height: frame.height)
        let crop = try Self.rectify(frame, quad: quad, width: Self.cropWidth, height: Self.cropHeight)
        let rotated = crop.rotated180()
        let e0 = try embedder.embed(image: crop)
        let e1 = try embedder.embed(image: rotated)
        let t2 = DispatchTime.now()
        // The detector cannot tell an upside-down card: keep the orientation with the better best match.
        let (candidates, recognizedQuad, flipped) = try index.identify(
            upright: e0, rotated: e1, quad: quad, languages: languages
        )
        let t3 = DispatchTime.now()
        let embedMs = Self.ms(t1, t2), knnMs = Self.ms(t2, t3)
        let result = RecognitionResult(
            frameWidth: frame.width, frameHeight: frame.height, found: detection != nil, quad: recognizedQuad,
            detectionScore: detection?.score ?? 0, flipped: flipped, candidates: candidates, reranked: candidates,
            reading: nil, ocrText: nil, crop: flipped ? rotated : crop,
            timings: Timings(detect: detectMs, embed: embedMs, knn: knnMs, ocr: 0, total: detectMs + embedMs + knnMs),
            secondPass: false
        )
        return readNumber ? self.readNumber(frame, result: result) : result
    }

    /// Two-pass identification for single photos (issue #78, FoilarkCore ``TwoPass``): identify `first` (or the
    /// centred fallback box), cut the guide box around that quad, run the learned corner detector on it, identify that
    /// crop too and keep it only with a strictly higher top-1 similarity. Without the learned detector, or when the
    /// guide box is under ``TwoPass/minRefineBox``, this is ``identify(_:detection:readNumber:detectMs:languages:)``.
    /// The number OCR runs once, on the kept crop. Live scan does not use this.
    public func identifyTwoPass(
        _ frame: BGRAImage, first: Detection?, readNumber: Bool = true, detectMs: Double = 0,
        languages: Set<String>? = nil
    ) throws -> RecognitionResult {
        let one = try identify(frame, detection: first, readNumber: false, detectMs: detectMs, languages: languages)
        var kept = one
        if let cornerDetector, let box = TwoPass.refineBox(quad: one.quad, width: frame.width, height: frame.height) {
            let started = DispatchTime.now()
            let second = try cornerDetector.detect(frame, area: box)
            let two = try identify(frame, detection: second, readNumber: false, detectMs: Self.ms(since: started),
                                   languages: languages)
            let (result, usedSecond) = TwoPass.keepHigherSim(
                first: (similarity: one.best.similarity, value: one), second: (similarity: two.best.similarity, value: two)
            )
            kept = result.with(timings: one.timings + two.timings, secondPass: usedSecond)
        }
        return readNumber ? self.readNumber(frame, result: kept) : kept
    }

    /// Adds the collector-number OCR and the rerank to a result of ``identify(_:detection:readNumber:detectMs:languages:)``
    /// without the number. OCR only reranks: if it fails, hangs or is still busy with a read that timed out, the
    /// embedding candidates still stand.
    public func readNumber(_ frame: BGRAImage, result: RecognitionResult) -> RecognitionResult {
        let started = DispatchTime.now()
        let lines: [String]
        do {
            lines = try readNumberStrip(frame, quad: result.quad)
        } catch let error as NumberReaderBusyError {
            Self.log.info("number OCR skipped: \(error.description, privacy: .public)")
            lines = []
        } catch {
            Self.log.error("number OCR failed: \(String(describing: error), privacy: .public)")
            lines = []
        }
        let reading = parseCollectorNumber(lines)
        let ocrMs = Self.ms(since: started)
        var timings = result.timings
        timings.ocr = ocrMs
        timings.total += ocrMs
        return result.with(
            reranked: rerank(candidates: result.candidates, reading: reading?.scanNumber), reading: .some(reading),
            ocrText: .some(lines.isEmpty ? nil : lines.joined(separator: " | ")), timings: timings
        )
    }

    /// OCR of the bottom-left number strip (`NUM_BOX` in ml/pipeline.py) of a 630 × 880 rectification, upscaled 2×.
    private func readNumberStrip(_ frame: BGRAImage, quad: Quad) throws -> [String] {
        try numberOcr.read(Self.numberStrip(frame, quad: quad))
    }

    /// The upscaled number strip the OCR reads (Android `readNumberStrip`, Python `number_strip`).
    public static func numberStrip(_ frame: BGRAImage, quad: Quad) throws -> BGRAImage {
        let w = numberCardWidth, h = numberCardHeight
        let big = try rectify(frame, quad: quad, width: w, height: h)
        let y0 = Int(0.905 * Double(h)), x1 = Int(0.50 * Double(w)), y1 = Int(0.99 * Double(h))
        guard let strip = big.cropped(x: 0, y: y0, width: x1, height: y1 - y0),
              let up = FoilarkCV.resizeCubic(strip.data, width: strip.width, height: strip.height,
                                             bytesPerRow: strip.bytesPerRow,
                                             outWidth: 2 * strip.width, outHeight: 2 * strip.height),
              let image = BGRAImage(data: up, width: 2 * strip.width, height: 2 * strip.height) else {
            throw RecognitionError.rectifyFailed(width: w, height: h)
        }
        return image
    }

    /// Perspective rectification (`CardDetector.rectify`: `INTER_AREA`, `BORDER_REPLICATE`).
    public static func rectify(_ frame: BGRAImage, quad: Quad, width: Int = RecognitionEngine.cropWidth,
                               height: Int = RecognitionEngine.cropHeight) throws -> BGRAImage {
        guard let data = FoilarkCV.rectify(
            frame.data, width: frame.width, height: frame.height, bytesPerRow: frame.bytesPerRow,
            quad: quad.points.map { CGPoint(x: $0.x, y: $0.y) }, outWidth: width, outHeight: height
        ), let image = BGRAImage(data: data, width: width, height: height) else {
            throw RecognitionError.rectifyFailed(width: width, height: height)
        }
        return image
    }

    // MARK: - Time

    static func ms(_ from: DispatchTime, _ to: DispatchTime) -> Double {
        Double(to.uptimeNanoseconds - from.uptimeNanoseconds) / 1_000_000
    }

    static func ms(since start: DispatchTime) -> Double { ms(start, .now()) }
}
