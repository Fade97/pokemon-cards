// SPDX-License-Identifier: GPL-3.0-or-later
import CryptoKit
import Foundation
import Metal
import XCTest

@testable import FoilarkVision

/// Runs the current pack embedder from the public catalog on synthetic images (no card art) and checks it against
/// `Resources/reference-embeddings.json` (Python `ai-edge-litert`, CPU). Lines starting with `[FoilarkVision]` are the
/// measurements quoted in README.md.
final class EmbedderTests: XCTestCase {
    private static let api = URL(string: "https://cards-api.fdu.gg/v1/packs/")!
    private static let minReferenceCosine: Float = 0.999

    // MARK: - Model from the catalog

    private struct Catalog: Decodable {
        struct File: Decodable {
            let path: String
            let size: Int
            let sha256: String
        }

        struct Model: Decodable {
            let embedder: File
            let dim: Int
            let inputSize: Int
        }

        struct Pack: Decodable {
            let model: String?
            let dim: Int?
        }

        let models: [String: Model]
        let packs: [String: Pack]
    }

    private struct CurrentModel {
        let id: String
        let url: URL
        let dim: Int
        let inputSize: Int
        let packDims: [String: Int]
    }

    /// Downloads the catalog and the embedder the English pack uses (cached in the temp dir by SHA-256).
    private func currentModel() async throws -> CurrentModel {
        let (catalogData, _) = try await URLSession.shared.data(from: Self.api.appendingPathComponent("catalog.json"))
        let catalog = try JSONDecoder().decode(Catalog.self, from: catalogData)
        let id = try XCTUnwrap(catalog.packs["en"]?.model ?? catalog.models.keys.sorted().first, "catalog has no model")
        let model = try XCTUnwrap(catalog.models[id], "catalog lists no model \(id)")
        XCTAssertTrue(model.embedder.path.hasPrefix("models/"), model.embedder.path)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("foilark-vision", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent((model.embedder.path as NSString).lastPathComponent)
        if (try? sha256(of: Data(contentsOf: file))) != model.embedder.sha256 {
            let started = Date()
            let (data, _) = try await URLSession.shared.data(from: Self.api.appendingPathComponent(model.embedder.path))
            XCTAssertEqual(data.count, model.embedder.size, "model size")
            XCTAssertEqual(sha256(of: data), model.embedder.sha256, "model SHA-256 differs from the catalog")
            try data.write(to: file, options: .atomic)
            log("downloaded \(id) (\(data.count) bytes) in \(ms(since: started)) ms")
        }
        var packDims: [String: Int] = [:]
        for (lang, pack) in catalog.packs where pack.model == id {
            packDims[lang] = pack.dim
        }
        return CurrentModel(id: id, url: file, dim: model.dim, inputSize: model.inputSize, packDims: packDims)
    }

    // MARK: - Reference

    private struct Reference: Decodable {
        struct Case: Decodable {
            let name: String
            let width: Int
            let height: Int
            let embedding: [Float]
        }

        let model: String
        let modelSha256: String
        let dim: Int
        let cases: [Case]
    }

    private func reference() throws -> Reference {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "reference-embeddings", withExtension: "json"))
        return try JSONDecoder().decode(Reference.self, from: Data(contentsOf: url))
    }

    // MARK: - Tests

    func testCpuEmbeddingMatchesCatalogAndPythonReference() async throws {
        let current = try await currentModel()
        XCTAssertEqual(current.inputSize, Embedder.inputSize)
        let reference = try reference()
        let sameModel = reference.model == current.id
        if !sameModel {
            log("reference is for \(reference.model), catalog serves \(current.id): cosine check skipped, regenerate with scripts/make_reference.py")
        }

        let embedder = try Embedder(modelURL: current.url, threads: 4)
        XCTAssertEqual(embedder.backend, .cpu)
        XCTAssertNil(embedder.metalUnavailableReason)
        XCTAssertEqual(embedder.dim, current.dim, "output dim vs catalog model dim")
        for (lang, dim) in current.packDims {
            XCTAssertEqual(embedder.dim, dim, "output dim vs pack \(lang)")
        }

        for item in reference.cases {
            let pixels = SyntheticImage.rgb(width: item.width, height: item.height)
            let e = try embedder.embed(rgbPixels: pixels, width: item.width, height: item.height)
            assertUnitVector(e, dim: current.dim, item.name)
            if sameModel {
                XCTAssertEqual(reference.dim, e.count)
                let cosine = Embedder.dot(e, Embedder.normalized(item.embedding))
                log("cosine vs Python reference, \(item.name): \(String(format: "%.6f", cosine))")
                XCTAssertGreaterThanOrEqual(cosine, Self.minReferenceCosine, item.name)
            }
        }
    }

    func testCpuTiming() async throws {
        let current = try await currentModel()
        let input = Preprocess.modelInput(rgb: SyntheticImage.rgb(width: 224, height: 224), width: 224, height: 224, size: 224)
        for threads in [1, 2, 4] {
            let started = Date()
            let embedder = try Embedder(modelURL: current.url, threads: threads)
            let loadMs = ms(since: started)
            for _ in 0..<3 { _ = try embedder.embed(modelInput: input) }
            var times: [Double] = []
            for _ in 0..<20 {
                let t0 = Date()
                _ = try embedder.embed(modelInput: input)
                times.append(Date().timeIntervalSince(t0) * 1000)
            }
            times.sort()
            log(String(
                format: "CPU %d thread(s): load %.0f ms, embed median %.2f ms, min %.2f ms, max %.2f ms (20 runs)",
                threads, loadMs, times[times.count / 2], times[0], times[times.count - 1]
            ))
        }
        let pixels = SyntheticImage.rgb(width: 367, height: 512)
        let embedder = try Embedder(modelURL: current.url, threads: 4)
        _ = try embedder.embed(rgbPixels: pixels, width: 367, height: 512)
        let t0 = Date()
        for _ in 0..<10 { _ = try embedder.embed(rgbPixels: pixels, width: 367, height: 512) }
        log(String(format: "CPU 4 threads incl. 367x512 area resize: %.2f ms per embedding", Date().timeIntervalSince(t0) * 100))
    }

    func testMetalRequestFallsBackOrAgreesWithCpu() async throws {
        let current = try await currentModel()
        let device = MTLCreateSystemDefaultDevice()
        log("MTLCreateSystemDefaultDevice: \(device?.name ?? "nil")")
        log("LiteRtMetalAccelerator directory: \(Embedder.metalAcceleratorDirectory()?.path ?? "not found")")

        let started = Date()
        let embedder = try Embedder(modelURL: current.url, threads: 4, preferMetal: true)
        log(String(format: "preferMetal init (CPU + Metal compile + probe): %.0f ms", ms(since: started)))
        log("preferMetal -> backend \(embedder.backend.rawValue)\(embedder.metalUnavailableReason.map { ", reason: \($0)" } ?? "")")
        let pixels = SyntheticImage.rgb(width: 224, height: 224)
        let e = try embedder.embed(rgbPixels: pixels, width: 224, height: 224)
        assertUnitVector(e, dim: current.dim, "preferMetal")
        switch embedder.backend {
        case .metal:
            XCTAssertNil(embedder.metalUnavailableReason)
            let cpu = try Embedder(modelURL: current.url, threads: 4)
            let cosine = Embedder.dot(e, try cpu.embed(rgbPixels: pixels, width: 224, height: 224))
            log("Metal vs CPU cosine: \(cosine)")
            XCTAssertGreaterThanOrEqual(cosine, Embedder.minMetalAgreement)
            let input = Preprocess.modelInput(rgb: pixels, width: 224, height: 224, size: 224)
            for _ in 0..<3 { _ = try embedder.embed(modelInput: input) }
            var times: [Double] = []
            for _ in 0..<20 {
                let t0 = Date()
                _ = try embedder.embed(modelInput: input)
                times.append(Date().timeIntervalSince(t0) * 1000)
            }
            times.sort()
            log(String(format: "Metal: embed median %.2f ms, min %.2f ms, max %.2f ms (20 runs)", times[10], times[0], times[19]))
        case .cpu:
            XCTAssertNotNil(embedder.metalUnavailableReason, "a CPU fallback must say why")
        }
    }

    func testRejectsWrongPixelCount() async throws {
        let current = try await currentModel()
        let embedder = try Embedder(modelURL: current.url)
        XCTAssertThrowsError(try embedder.embed(rgbPixels: [0, 0, 0], width: 2, height: 2))
        XCTAssertThrowsError(try embedder.embed(modelInput: [0.5]))
    }

    func testPreprocessMatchesAndroid() {
        // Same size: no resize, bytes / 255 in RGB order.
        let pixels = SyntheticImage.rgb(width: 224, height: 224)
        let input = Preprocess.modelInput(rgb: pixels, width: 224, height: 224, size: 224)
        XCTAssertEqual(input.count, 224 * 224 * 3)
        XCTAssertEqual(input[0], Float(pixels[0]) / 255)
        XCTAssertEqual(input[input.count - 1], Float(pixels[pixels.count - 1]) / 255)

        // Area taps cover each output pixel exactly once, for downscaling and upscaling.
        for (source, destination) in [(367, 224), (512, 224), (448, 224), (224, 224), (100, 224)] {
            for taps in Preprocess.areaTable(source: source, destination: destination) {
                XCTAssertEqual(taps.reduce(0) { $0 + $1.weight }, 1, accuracy: 1e-9, "\(source)->\(destination)")
                XCTAssertTrue(taps.allSatisfy { (0..<source).contains($0.index) })
            }
        }

        // An exact 2x downscale is the mean of each 2x2 block.
        let big = SyntheticImage.rgb(width: 448, height: 448)
        let small = Preprocess.resizeArea(rgb: big, width: 448, height: 448, to: 224)
        let block = [0, 1, 448, 449].map { Double(big[$0 * 3]) }.reduce(0, +) / 4
        XCTAssertEqual(Double(small[0]), (block + 0.5).rounded(.down))
    }

    func testProbeMatchesAndroidFormula() {
        let probe = Embedder.probeInput()
        XCTAssertEqual(probe.count, 224 * 224 * 3)
        XCTAssertTrue(probe.allSatisfy { $0 >= 0 && $0 <= 1 })
        // First value by hand: seed 0x2545F491 after one xorshift round, gradient 0.
        var seed = UInt32(0x2545F491)
        seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
        XCTAssertEqual(probe[0], 0.4 * Float((seed >> 8) & 0xFF) / 255)
    }

    // MARK: - Helpers

    private func assertUnitVector(_ e: [Float], dim: Int, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(e.count, dim, "\(label): dim", file: file, line: line)
        XCTAssertTrue(e.allSatisfy(\.isFinite), "\(label): non-finite values", file: file, line: line)
        let norm = e.reduce(0) { $0 + Double($1) * Double($1) }.squareRoot()
        XCTAssertEqual(norm, 1, accuracy: 1e-4, "\(label): L2 norm", file: file, line: line)
        XCTAssertGreaterThan(e.reduce(0) { max($0, abs($1)) }, 0, "\(label): all zeros", file: file, line: line)
    }

    private func sha256(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func ms(since date: Date) -> Double { Date().timeIntervalSince(date) * 1000 }

    private func log(_ message: String) {
        print("[FoilarkVision] \(message)")
    }
}
