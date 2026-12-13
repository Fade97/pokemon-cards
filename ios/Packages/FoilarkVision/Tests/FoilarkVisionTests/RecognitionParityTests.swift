// SPDX-License-Identifier: GPL-3.0-or-later
import CryptoKit
import FoilarkCore
import FoilarkCV
import Foundation
import XCTest

@testable import FoilarkVision

/// The parity gate of docs/ios/BUILD-PLAN.md §2 against the Python pipeline (`ml/ios_fixtures.py`), on the private
/// fixture bundle (MANIFEST.md). CPU backend, like the Python reference. Skips when the bundle is absent.
///
/// Per fixture: quad within `quadMaxPx` of `detection.quad` (same found / flipped); embedding of the crop rectified
/// from the EXPECTED quad at cosine ≥ `embeddingCosineMin`; end-to-end top-1 = `top5[0]`; `number` fixtures: Vision
/// reads the printed number (miss rate reported, target ≥ 2/3) and the rerank then puts `rerankedTop5[0]` first.
/// Lines starting with `[FoilarkVision]` are the report the CI job copies into its summary.
final class RecognitionParityTests: XCTestCase {
    func testPackChecksumsMatchKnownDigestOnSimulator() throws {
        let payload = Data(repeating: 97, count: 9 * 1024 * 1024)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try payload.write(to: url)
        let digest = "23ff721b5953999b01acf7b12c7e80f3ee453299b2f0b34b13b116977daef908"

        let fileStart = DispatchTime.now()
        let fileDigest = try PackChecksums.sha256Hex(file: url)
        let fileMs = RecognitionEngine.ms(since: fileStart)
        let bytesStart = DispatchTime.now()
        let bytesDigest = PackChecksums.sha256Hex(payload)
        let bytesMs = RecognitionEngine.ms(since: bytesStart)
        XCTAssertEqual(fileDigest, digest)
        XCTAssertEqual(bytesDigest, digest)
        report("SHA-256 (9 MiB): streamed file \(fmt(fileMs)) ms, in-memory \(fmt(bytesMs)) ms")
    }

    func testAcceleratedScoresMatchScalarDotProducts() throws {
        let dim = 257
        let cards = (0..<466).map { row in
            let lang = row.isMultiple(of: 3) ? "de" : "en"
            return RefCard(key: "\(lang)/\(row)", cardId: "\(row)", lang: lang, setId: "test", setName: "Test",
                           localId: "\(row)", official: 466, name: "Card", imageUrl: "")
        }
        let embeddings = cards.indices.map { row in
            ReferenceIndex.normalized((0..<dim).map { Float(($0 * 13 + row * 17 + $0 * row) % 103 - 51) })
        }
        let bits = embeddings.flatMap { $0.map { $0.bitPattern.littleEndian } }
        var storage = Data([0])
        bits.withUnsafeBytes { storage.append(contentsOf: $0) }
        let index = try ReferenceIndex(cards: cards, segments: [storage.dropFirst()], dim: dim)
        let query = ReferenceIndex.normalized((0..<dim).map { Float(($0 * 19) % 71 - 35) })
        let scores = try index.similarities(query: query, languages: ["en"])
        let expected = cards.indices.map { row -> Float in
            guard cards[row].lang == "en" else { return -2 }
            return query.indices.reduce(0) { $0 + embeddings[row][$1] * query[$1] }
        }
        for row in cards.indices {
            XCTAssertEqual(scores[row], expected[row], accuracy: 1e-6, "row \(row)")
        }
        XCTAssertEqual(try index.topK(sims: scores, k: 5).map(\.index), topKIndices(values: expected, k: 5))
    }

    private struct Tally {
        var n = 0
        var quad = 0
        var embedding = 0
        var top1 = 0
        var cropIdentical = 0
        var learnedQuad = 0
        var afterOcr = 0
    }

    func testParityAgainstPythonFixtures() async throws {
        guard let bundle = try FixtureBundle.load() else {
            throw XCTSkip("parity bundle absent at \(FixtureBundle.defaultDirectory().path) (run ios/scripts/ci/fetch-fixtures.sh)")
        }
        let expected = bundle.expected
        let pack = expected.pack

        // Pack checks (docs/packs.md "Checks"): index SHA-256, keys SHA-256, size = cards × dim × 4; the engine then
        // checks both model files' SHA-256 (PackChecksums) before loading them.
        let indexBytes = try ReferenceIndex.mapVectors(file: bundle.url(pack.indexFile))
        try PackChecksums.verify(file: pack.indexFile, bytes: indexBytes, expected: pack.indexSha256)
        let cardFile = try PackCards.parseJSON(Data(contentsOf: bundle.url(pack.cardsFile)))
        XCTAssertEqual(cardFile.keysSha256(), pack.keysSha256)
        XCTAssertEqual(cardFile.indexedIds.count, pack.cards)
        XCTAssertEqual(indexBytes.count, pack.cards * pack.dim * 4)
        let gzip = bundle.url(pack.cardsFile + ".gz")
        if FileManager.default.fileExists(atPath: gzip.path) {
            XCTAssertEqual(try PackCards.parse(cardsJsonGz: Data(contentsOf: gzip)), cardFile)
        }
        let content = try PackContent(cardFile: cardFile, index: indexBytes, dim: pack.dim)
        let model = InstalledModel(
            id: pack.model, embedderFile: bundle.url(pack.embedder.file), cornersFile: bundle.url(pack.corners.file),
            embedderSha256: pack.embedder.sha256, cornersSha256: pack.corners.sha256
        )
        let packs = try LoadedPacks(model: model, packs: [content])
        let engine = try RecognitionEngine(packs: packs, numberReader: VisionNumberReader())
        let info = await engine.info
        XCTAssertEqual(info.backend, .cpu)
        XCTAssertEqual(info.dim, pack.dim)
        report("engine load (CPU embedder + corner model, SHA-256 checks): \(fmt(engine.loadMs)) ms; \(info.cards) cards, model \(info.model)")
        let corners = try CornerDetector(modelURL: model.cornersFile!)
        let embedder = try Embedder(modelURL: model.embedderFile, threads: 4)

        var tallies: [String: Tally] = [:]
        var timings: [Timings] = []
        var learnedMs: [Double] = []
        var visionHits = 0, visionStrips = 0, numberFixtures = 0, numberRead = 0, numberRescued = 0
        var rows: [String] = []
        let categories = ["normal", "tilted", "rot180", "lowlight", "number", "fallback"]

        for fixture in expected.fixtures {
            let name = fixture.file
            let image = try TestImages.decodeExact(bundle.url(fixture.file))
            XCTAssertEqual(image.width, fixture.width, name)
            XCTAssertEqual(image.height, fixture.height, name)
            if let drawn = BGRAImage(cgImage: try XCTUnwrap(image.cgImage())), drawn.data != image.data {
                report("note: BGRAImage(cgImage:) re-encodes \(name) with different pixels")
            }
            var t = tallies[fixture.category] ?? Tally()
            t.n += 1

            // 1. Detection + 180° check + end-to-end, as the app runs a photo (classic detector on the whole image).
            let result = try await engine.recognize(image, readNumber: true)
            timings.append(result.timings)
            let det = fixture.detection
            let expectedQuad = quad(det.quad)
            let quadDiff = result.quad.maxAbsDiff(expectedQuad)
            let quadOK = result.found == det.found && result.flipped == (det.flipped ?? false)
                && quadDiff <= expected.tolerances.quadMaxPx
            XCTAssertEqual(result.found, det.found, "\(name): found")
            XCTAssertEqual(result.flipped, det.flipped ?? false, "\(name): flipped")
            XCTAssertLessThanOrEqual(quadDiff, expected.tolerances.quadMaxPx, "\(name): quad")
            if quadOK { t.quad += 1 }

            // 2. Embedding of the crop rectified from the EXPECTED quad (detection and embedding tested apart). As in
            // the pipeline, a flipped card is rectified with the detector's corner order and the crop then turned by
            // 180° (rectifying with the rolled quad samples half a pixel off: cosine ≈ 0.98–0.99).
            let flipped = det.flipped ?? false
            let crop = flipped
                ? try RecognitionEngine.rectify(image, quad: expectedQuad.roll(2)).rotated180()
                : try RecognitionEngine.rectify(image, quad: expectedQuad)
            let e = try embedder.embed(image: crop)
            let cosine = Embedder.dot(e, Embedder.normalized(fixture.embedding))
            XCTAssertGreaterThanOrEqual(cosine, expected.tolerances.embeddingCosineMin, "\(name): embedding cosine")
            if cosine >= expected.tolerances.embeddingCosineMin { t.embedding += 1 }
            let cropSha = SHA256.hash(data: crop.bgrBytes()).map { String(format: "%02x", $0) }.joined()
            if cropSha == fixture.crop.sha256 { t.cropIdentical += 1 }
            let thumbDiff = try thumbnailDiff(crop, fixture.crop.thumbnail16)

            // 3. Top-1 by embedding = Python's top5[0]; number fixtures also after the number rerank.
            let top1 = result.candidates[0].card.cardId
            var top1OK = top1 == fixture.top5[0].id
            XCTAssertEqual(top1, fixture.top5[0].id, "\(name): embedding top-1")
            let printed = fixture.number.printed
            let read = result.reading
            // The parser keeps the total as printed ("086"); the manifest strips leading zeros ("86").
            let readOK = printed.map { p in read?.number == p.number && read?.total.map(numberKey) == p.total } ?? false
            if printed != nil {
                visionStrips += 1
                if readOK { visionHits += 1 }
            }
            if fixture.category == "number", let printed {
                numberFixtures += 1
                if readOK {
                    numberRead += 1
                    let reranked = result.reranked[0].card.cardId
                    XCTAssertEqual(reranked, fixture.number.rerankedTop5[0], "\(name): top-1 after the number rerank")
                    if reranked == fixture.number.rerankedTop5[0] { numberRescued += 1 } else { top1OK = false }
                } else {
                    top1OK = false
                    report("\(name): Vision read \(read.map { "\($0.number)/\($0.total ?? "-")" } ?? "nothing") for \(printed.text), OCR text \"\(result.ocrText ?? "")\"")
                }
            }
            if top1OK { t.top1 += 1 }
            if result.reranked[0].card.cardId == fixture.truth { t.afterOcr += 1 }

            // 4. Learned corner model on the scan guide area (informational in the manifest; checked here).
            let area = ScanGuide.forFrame(width: image.width, height: image.height).searchArea
            let started = DispatchTime.now()
            let learned = try corners.detect(image, area: area)
            learnedMs.append(RecognitionEngine.ms(since: started))
            let learnedDiff = learned.quad.maxAbsDiff(quad(fixture.learnedDetection.quad))
            // The corners come from heatmaps on a 192 × 256 input (one input pixel ≈ 3 frame pixels here): ARM vs x86
            // CPU kernels move them by up to about one input pixel. The manifest sets no gate; this bound only catches
            // preprocessing errors (channel order, area, scaling), which move them by tens of pixels.
            XCTAssertLessThanOrEqual(learnedDiff, 8, "\(name): learned quad")
            XCTAssertEqual(CornerDetector.passesGate(learned), fixture.learnedDetection.found, "\(name): corner gate")
            XCTAssertEqual(learned.score, fixture.learnedDetection.score, accuracy: 0.01, "\(name): corner score")
            if learnedDiff <= 2 { t.learnedQuad += 1 }

            tallies[fixture.category] = t
            rows.append(String(
                format: "%@ | %@ | quad Δ %.2f px | cos %.5f | crop %@ thumb Δ %.2f | top-1 %@ (%@) sim %.4f | read %@ | learned Δ %.2f px score %.3f | %.0f ms",
                name, fixture.category, quadDiff, cosine, cropSha == fixture.crop.sha256 ? "=" : "≠", thumbDiff,
                top1, top1 == fixture.truth ? "truth" : "WRONG", result.candidates[0].similarity,
                read.map { "\($0.number)/\($0.total ?? "-")" } ?? "-", learnedDiff, learned.score, result.timings.total
            ))
        }

        report("| category | n | quad ≤ 2 px | cosine ≥ 0.995 | top-1 | top-1 after OCR = truth | crop bytes identical | learned quad ≤ 2 px |")
        report("|---|---|---|---|---|---|---|---|")
        var total = Tally()
        for category in categories {
            guard let t = tallies[category] else { continue }
            report("| \(category) | \(t.n) | \(t.quad) | \(t.embedding) | \(t.top1) | \(t.afterOcr) | \(t.cropIdentical) | \(t.learnedQuad) |")
            total.n += t.n; total.quad += t.quad; total.embedding += t.embedding; total.top1 += t.top1
            total.afterOcr += t.afterOcr
            total.cropIdentical += t.cropIdentical; total.learnedQuad += t.learnedQuad
        }
        report("| **all** | \(total.n) | \(total.quad) | \(total.embedding) | \(total.top1) | \(total.afterOcr) | \(total.cropIdentical) | \(total.learnedQuad) |")
        report("Vision number reads: \(numberRead)/\(numberFixtures) number fixtures, \(numberRescued) reranked to the expected card; all strips with a printed number: \(visionHits)/\(visionStrips)")
        for row in rows { report(row) }
        logTimings("fixtures 720x960, CPU, with Vision OCR", timings)
        report("learned corner model: median \(fmt(median(learnedMs))) ms (min \(fmt(learnedMs.min() ?? 0)))")

        // Vision vs tesseract may differ: the number check is a target (≥ 2/3), reported above.
        if numberFixtures > 0 && numberRead * 3 < numberFixtures * 2 {
            report("WARNING: Vision read only \(numberRead) of \(numberFixtures) number strips (target ≥ 2/3)")
        }

        // Two-pass on the tilted photos (photo path of the Lab): runs, and never loses the right card.
        for fixture in expected.fixtures where fixture.category == "tilted" {
            let image = try TestImages.decodeExact(bundle.url(fixture.file))
            let first = try await engine.detect(image)
            let two = try await engine.identifyTwoPass(image, first: first, readNumber: false)
            XCTAssertEqual(two.best.card.cardId, fixture.truth, "\(fixture.file): two-pass top-1")
            report("two-pass \(fixture.file): second pass \(two.secondPass ? "kept" : "dropped"), \(fmt(two.timings.total)) ms")
        }
    }

    // MARK: - Helpers

    private func quad(_ points: [[Double]]) -> Quad {
        Quad(points: points.map { Pt($0[0], $0[1]) })!
    }

    /// Mean |Δ| of the 16 × 16 grayscale thumbnail (`cvtColor BGR2GRAY`, `INTER_AREA`) against the Python one.
    private func thumbnailDiff(_ crop: BGRAImage, _ expected: [Int]) throws -> Double {
        let gray = TestImages.gray(crop)
        var bgra = Data(count: gray.count * 4)
        for (i, g) in gray.enumerated() {
            bgra[4 * i] = g; bgra[4 * i + 1] = g; bgra[4 * i + 2] = g; bgra[4 * i + 3] = 255
        }
        let small = try XCTUnwrap(FoilarkCV.resizeArea(bgra, width: crop.width, height: crop.height, outWidth: 16, outHeight: 16))
        var sum = 0
        for i in 0..<256 { sum += abs(Int(small[4 * i]) - expected[i]) }
        return Double(sum) / 256
    }
}

func median(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    return values.sorted()[values.count / 2]
}

func fmt(_ v: Double) -> String { String(format: "%.1f", v) }

func report(_ message: String) {
    print("[FoilarkVision] \(message)")
}

func logTimings(_ label: String, _ timings: [Timings]) {
    report("timings (\(label), \(timings.count) runs), median ms: detect \(fmt(median(timings.map(\.detect)))), "
        + "embed (2 crops) \(fmt(median(timings.map(\.embed)))), knn \(fmt(median(timings.map(\.knn)))), "
        + "ocr \(fmt(median(timings.map(\.ocr)))), total \(fmt(median(timings.map(\.total))))")
}
