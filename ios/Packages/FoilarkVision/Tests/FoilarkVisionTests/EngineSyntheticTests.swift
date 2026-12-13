// SPDX-License-Identifier: GPL-3.0-or-later
import CryptoKit
import FoilarkCore
import Foundation
import XCTest

@testable import FoilarkVision

/// The whole engine on synthetic images (``SyntheticScene``, no card art, no secrets): the current pack models from
/// the public catalog, a small index of synthetic card faces, detection, rectification, the 180° check, the fallback
/// box, the learned corner model, two-pass, Vision number OCR + rerank, the Metal upgrade and per-stage timings.
final class EngineSyntheticTests: XCTestCase {
    private static let api = URL(string: "https://cards-api.fdu.gg/v1/packs/")!

    private struct Catalog: Decodable {
        struct File: Decodable {
            let path: String
            let size: Int
            let sha256: String
        }

        struct Model: Decodable {
            let embedder: File
            let corners: File?
            let dim: Int
        }

        struct Pack: Decodable {
            let model: String?
        }

        let models: [String: Model]
        let packs: [String: Pack]
    }

    /// The English pack's model files (cached in the temp dir by SHA-256).
    private func installedModel() async throws -> InstalledModel {
        let (catalogData, _) = try await URLSession.shared.data(from: Self.api.appendingPathComponent("catalog.json"))
        let catalog = try JSONDecoder().decode(Catalog.self, from: catalogData)
        let id = try XCTUnwrap(catalog.packs["en"]?.model, "catalog has no en model")
        let model = try XCTUnwrap(catalog.models[id])
        let embedder = try await download(model.embedder)
        var corners: URL?
        if let file = model.corners { corners = try await download(file) }
        return InstalledModel(id: id, embedderFile: embedder, cornersFile: corners, embedderSha256: model.embedder.sha256,
                              cornersSha256: model.corners?.sha256)
    }

    private func download(_ file: Catalog.File) async throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("foilark-vision", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent((file.path as NSString).lastPathComponent)
        if (try? PackChecksums.sha256Hex(file: url)) != file.sha256 {
            let (data, _) = try await URLSession.shared.data(from: Self.api.appendingPathComponent(file.path))
            XCTAssertEqual(PackChecksums.sha256Hex(data), file.sha256, "\(file.path) differs from the catalog")
            try data.write(to: url, options: .atomic)
        }
        return url
    }

    /// Four synthetic cards; card 0 prints "056/165" and has that number in the index.
    private func makeEngine(numberReader: any NumberReader = VisionNumberReader()) async throws
        -> (engine: RecognitionEngine, cards: [BGRAImage])
    {
        let model = try await installedModel()
        let faces = (0..<4).map { SyntheticScene.card($0, number: $0 == 0 ? "056/165" : nil) }
        let embedder = try Embedder(modelURL: model.embedderFile)
        var vectors: [Float] = []
        for face in faces { vectors += try embedder.embed(image: face) }
        let cards = (0..<4).map { k in
            RefCard(key: "en/syn-\(k)", cardId: "syn-\(k)", lang: "en", setId: "syn", setName: "Synthetic",
                    localId: k == 0 ? "56" : "\(10 + k)", official: k == 0 ? 165 : 99, name: "Synthetic \(k)", imageUrl: "")
        }
        let index = try ReferenceIndex(cards: cards, vectors: vectors, dim: embedder.dim)
        let engine = try RecognitionEngine(packs: LoadedPacks(model: model, index: index), numberReader: numberReader)
        return (engine, faces)
    }

    func testEngineRecognizesSyntheticPhotos() async throws {
        let (engine, faces) = try await makeEngine()
        XCTAssertTrue(engine.hasLearnedDetector, "the en pack ships the learned corner model")
        let startBackend = await engine.info.backend
        XCTAssertEqual(startBackend, .cpu)
        report("synthetic: engine load \(fmt(engine.loadMs)) ms, \(startBackend.rawValue)")

        for k in 0..<4 {
            let scene = SyntheticScene.photo(of: faces[k], degrees: Double(4 * k - 6))
            // Upright photo: found, quad on the card, right card on top.
            let upright = try await engine.recognize(scene.image, readNumber: false)
            XCTAssertTrue(upright.found, "card \(k): found")
            XCTAssertFalse(upright.flipped, "card \(k): not flipped")
            XCTAssertLessThanOrEqual(upright.quad.maxAbsDiff(scene.quad), 3, "card \(k): quad")
            XCTAssertEqual(upright.best.card.cardId, "syn-\(k)", "card \(k): top-1")
            XCTAssertEqual(upright.crop.width, RecognitionEngine.cropWidth)
            XCTAssertEqual(upright.crop.height, RecognitionEngine.cropHeight)

            // The same photo turned by 180°: the 180° check flips it and rolls the quad by 2.
            let turned = try await engine.recognize(scene.image.rotated180(), readNumber: false)
            let w = Double(scene.image.width), h = Double(scene.image.height)
            let turnedTruth = Quad(points: scene.quad.points.map { Pt(w - 1 - $0.x, h - 1 - $0.y) })!
            XCTAssertTrue(turned.flipped, "card \(k): flipped")
            XCTAssertLessThanOrEqual(turned.quad.maxAbsDiff(turnedTruth), 3, "card \(k): flipped quad")
            XCTAssertEqual(turned.best.card.cardId, "syn-\(k)", "card \(k): flipped top-1")
            report(String(format: "synthetic card %d: quad Δ %.2f px, sim %.4f (margin %.4f); flipped Δ %.2f px, sim %.4f",
                          k, upright.quad.maxAbsDiff(scene.quad), upright.best.similarity, upright.margin,
                          turned.quad.maxAbsDiff(turnedTruth), turned.best.similarity))
        }

        // No card: the centred fallback box.
        let empty = SyntheticScene.photo(of: nil)
        let fallback = try await engine.recognize(empty.image, readNumber: false)
        XCTAssertFalse(fallback.found)
        XCTAssertEqual(fallback.quad.maxAbsDiff(ScanGuide.centerCropFallback(width: 720, height: 960)), 0, accuracy: 1e-9)
        XCTAssertEqual(fallback.detectionScore, 0)
    }

    func testLearnedDetectorTwoPassAndScan() async throws {
        let (engine, faces) = try await makeEngine()
        let scene = SyntheticScene.photo(of: faces[1], degrees: 3)
        let guide = ScanGuide.forFrame(width: scene.image.width, height: scene.image.height).searchArea

        let learnedOrNil = try await engine.detect(scene.image, area: guide, kind: .learned)
        let learned = try XCTUnwrap(learnedOrNil)
        report(String(format: "synthetic learned corners: score %.3f, Δ to the drawn card %.1f px, gate %@",
                      learned.score, learned.quad.maxAbsDiff(scene.quad), CornerDetector.passesGate(learned) ? "pass" : "fail"))
        XCTAssertTrue(learned.score.isFinite)
        for p in learned.quad.points {
            XCTAssertTrue(p.x.isFinite && p.y.isFinite)
            XCTAssertGreaterThanOrEqual(p.x, Double(guide.x) - 1)
            XCTAssertLessThanOrEqual(p.x, Double(guide.x + guide.width) + 1)
        }
        // Classic detection inside the guide: same quad as on the whole frame.
        let inGuideOrNil = try await engine.detect(scene.image, area: guide, kind: .classic)
        let inGuide = try XCTUnwrap(inGuideOrNil)
        XCTAssertLessThanOrEqual(inGuide.quad.maxAbsDiff(scene.quad), 3)

        let scan = try await engine.scan(scene.image, guide: guide, kind: .classic)
        XCTAssertEqual(scan.result.best.card.cardId, "syn-1")
        let detected = try XCTUnwrap(scan.detection)
        report(String(format: "synthetic classic detection score in the guide: %.3f", detected.score))
        XCTAssertEqual(outlineGate(current: detected, previous: detected),
                       detected.score >= defaultMinOutlineScore ? .accepted : .lowScore(detected.score))

        let first = try await engine.detect(scene.image)
        let two = try await engine.identifyTwoPass(scene.image, first: first, readNumber: false)
        XCTAssertEqual(two.best.card.cardId, "syn-1", "two-pass never loses the right card")
        let one = try await engine.identify(scene.image, detection: first, readNumber: false)
        XCTAssertGreaterThanOrEqual(two.best.similarity, one.best.similarity)
        report("synthetic two-pass: second pass \(two.secondPass ? "kept" : "dropped"), \(fmt(two.timings.total)) ms")
    }

    func testVisionReadsNumberAndEngineReranks() async throws {
        // The reader alone on a clean strip.
        let reader = VisionNumberReader()
        let started = DispatchTime.now()
        let lines = try reader.lines(in: SyntheticScene.strip("056/165"))
        report("Vision on a clean strip: \(lines) in \(fmt(RecognitionEngine.ms(since: started))) ms")
        XCTAssertEqual(parseCollectorNumber(lines), NumberReading(number: "56", total: "165"))

        // Through the engine: rectify 630 × 880, cut the strip, upscale, Vision, parse, rerank.
        let (engine, faces) = try await makeEngine(numberReader: reader)
        let scene = SyntheticScene.photo(of: faces[0], degrees: -4)
        var timings: [Timings] = []
        var result: RecognitionResult?
        for _ in 0..<5 {
            let r = try await engine.recognize(scene.image, readNumber: true)
            timings.append(r.timings)
            result = r
        }
        let r = try XCTUnwrap(result)
        XCTAssertEqual(r.reading, NumberReading(number: "56", total: "165"), "OCR text: \(r.ocrText ?? "nil")")
        XCTAssertEqual(r.reranked[0].card.cardId, "syn-0")
        XCTAssertGreaterThan(r.timings.ocr, 0)
        logTimings("synthetic 720x960, CPU, with Vision OCR", timings)
    }

    func testMetalUpgradeRunsInTheBackground() async throws {
        let (engine, faces) = try await makeEngine()
        let scene = SyntheticScene.photo(of: faces[2], degrees: 2)
        let cpu = try await engine.recognize(scene.image, readNumber: false)

        let started = DispatchTime.now()
        await engine.startMetalUpgrade()
        // Recognition keeps running on the CPU while Metal compiles.
        let during = try await engine.recognize(scene.image, readNumber: false)
        let duringMs = RecognitionEngine.ms(since: started)
        let backend = await engine.settledBackend()
        let settleMs = RecognitionEngine.ms(since: started)
        let reason = await engine.metalUnavailableReason
        report("Metal upgrade: \(backend.rawValue) after \(fmt(settleMs)) ms; a CPU recognition meanwhile returned after \(fmt(duringMs)) ms\(reason.map { ", reason: \($0)" } ?? "")")
        XCTAssertEqual(during.best.card.cardId, "syn-2")
        switch backend {
        case .metal:
            XCTAssertNil(reason)
            let metal = try await engine.recognize(scene.image, readNumber: false)
            XCTAssertEqual(metal.best.card.cardId, "syn-2")
            XCTAssertEqual(metal.best.similarity, cpu.best.similarity, accuracy: 0.01)
            var timings: [Timings] = []
            for _ in 0..<10 { timings.append(try await engine.recognize(scene.image, readNumber: false).timings) }
            logTimings("synthetic 720x960, Metal embedder, no OCR", timings)
        case .cpu:
            XCTAssertNotNil(reason, "a CPU fallback must say why")
        }
        let infoBackend = await engine.info.backend
        XCTAssertEqual(infoBackend, backend)
    }

    func testCpuStageTimings() async throws {
        let (engine, faces) = try await makeEngine()
        let scene = SyntheticScene.photo(of: faces[3], degrees: 6)
        _ = try await engine.recognize(scene.image, readNumber: false)
        var timings: [Timings] = []
        for _ in 0..<10 { timings.append(try await engine.recognize(scene.image, readNumber: false).timings) }
        logTimings("synthetic 720x960, CPU, no OCR", timings)
        let guide = ScanGuide.forFrame(width: scene.image.width, height: scene.image.height).searchArea
        var learned: [Double] = []
        for _ in 0..<10 {
            let t0 = DispatchTime.now()
            _ = try await engine.detect(scene.image, area: guide, kind: .learned)
            learned.append(RecognitionEngine.ms(since: t0))
        }
        report("learned corner detect (guide area of 720x960), median \(fmt(median(learned))) ms")
        // A camera-sized frame: 1080 × 1920.
        let big = SyntheticScene.photo(of: faces[3], degrees: 6, cardHeight: 1400, width: 1080, height: 1920)
        var bigTimings: [Timings] = []
        for _ in 0..<5 { bigTimings.append(try await engine.recognize(big.image, readNumber: false).timings) }
        logTimings("synthetic 1080x1920, CPU, no OCR", bigTimings)
    }

    func testBGRAImageHelpers() throws {
        let image = try XCTUnwrap(BGRAImage(data: Data((0..<24).map(UInt8.init)), width: 2, height: 2, bytesPerRow: 12))
        let turned = image.rotated180()
        XCTAssertEqual(Array(turned.data), [16, 17, 18, 19, 12, 13, 14, 15, 4, 5, 6, 7, 0, 1, 2, 3])
        XCTAssertEqual(Array(image.bgrBytes()), [0, 1, 2, 4, 5, 6, 12, 13, 14, 16, 17, 18])
        XCTAssertEqual(Array(try XCTUnwrap(image.cropped(x: 1, y: 1, width: 1, height: 1)).data), [16, 17, 18, 19])
        XCTAssertNil(image.cropped(x: 1, y: 1, width: 2, height: 1))
        XCTAssertNil(BGRAImage(data: Data(count: 10), width: 2, height: 2))
        let roundTrip = try XCTUnwrap(BGRAImage(cgImage: try XCTUnwrap(turned.cgImage())))
        XCTAssertEqual(roundTrip.bgrBytes(), turned.bgrBytes())
    }
}
