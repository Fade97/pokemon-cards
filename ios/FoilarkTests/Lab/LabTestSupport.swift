// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import CoreVideo
import FoilarkCore
import Foundation
import XCTest

@testable import Foilark

/// Cards, results and images for the Lab tests.
enum LabFixtures {
    static func card(
        lang: String = "de", setId: String = "30th", localId: String = "008", name: String = "Pikachu", unseen: Bool = false
    ) -> RefCard {
        RefCard(
            key: "\(lang)/\(setId)-\(localId)", cardId: "\(setId)-\(localId)", lang: lang, setId: setId,
            setName: "30th Anniversary", localId: localId, official: 165, name: name, imageUrl: "", unseen: unseen
        )
    }

    /// A card-shaped outline in a 640 × 480 frame.
    static let quad = Quad(Pt(200, 60), Pt(420, 60), Pt(420, 360), Pt(200, 360))

    static func detection(score: Double = 0.9, quad: Quad = LabFixtures.quad) -> Detection {
        Detection(quad: quad, score: score)
    }

    /// Five candidates, `best` first with `similarity`, then four others a little lower.
    static func result(
        best: RefCard = LabFixtures.card(), similarity: Float = 0.9, others: [RefCard]? = nil, width: Int = 640,
        height: Int = 480, found: Bool = true, secondPass: Bool = false, reading: NumberReading? = nil,
        ocrText: String? = nil, flipped: Bool = false, crop: CGImage? = nil, quad: Quad = LabFixtures.quad
    ) -> LabResult {
        let rest = others ?? (1...4).map { card(localId: String(format: "%03d", 8 + $0), name: "Other \($0)") }
        let candidates = ([best] + rest).enumerated().map { index, card in
            Match(index: index, card: card, similarity: similarity - Float(index) * 0.1)
        }
        return LabResult(
            frameWidth: width, frameHeight: height, found: found, quad: quad, detectionScore: found ? 0.87 : 0,
            flipped: flipped, candidates: candidates, reranked: candidates, reading: reading, ocrText: ocrText, crop: crop,
            timings: LabTimings(detect: 12.4, embed: 33.6, knn: 4.5, ocr: 0, total: 50.5), secondPass: secondPass
        )
    }

    static func info(
        languages: [String] = ["de", "en"], learned: Bool = true, cards: Int = 4_200, unseen: Int = 31
    ) -> LabEngineInfo {
        LabEngineInfo(
            model: "mnv3_256_prod_f16-test", cards: cards, unseenCards: unseen, languages: languages,
            hasLearnedDetector: learned, learnedMinScore: 0.10, loadMs: 120
        )
    }

    /// A photo-like image: a gradient with a bright card-shaped rectangle, `width` × `height`.
    static func image(width: Int, height: Int) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let colors = [CGColor(red: 0.12, green: 0.25, blue: 0.3, alpha: 1), CGColor(red: 0.55, green: 0.7, blue: 0.62, alpha: 1)]
        let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 1])!
        context.drawLinearGradient(
            gradient, start: .zero, end: CGPoint(x: width, y: height), options: []
        )
        let cardHeight = CGFloat(height) * 0.78
        let cardWidth = cardHeight * 63 / 88
        context.setFillColor(CGColor(red: 0.96, green: 0.9, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: (CGFloat(width) - cardWidth) / 2, y: (CGFloat(height) - cardHeight) / 2, width: cardWidth, height: cardHeight))
        return context.makeImage()!
    }
}

/// An image the closure of a frame can hand out (`CGImage` is immutable).
struct ImageBox: @unchecked Sendable {
    let image: CGImage
}

/// A `LabEngine` that answers from closures and records what it was asked.
final class FakeLabEngine: LabEngine, @unchecked Sendable {
    struct Detect: Equatable {
        let width: Int
        let area: PixelRect?
        let kind: LabDetector
    }

    struct Identify: Equatable {
        let width: Int
        let twoPass: Bool
        let readNumber: Bool
        let languages: Set<String>?
        let detectMs: Double
    }

    private let lock = NSLock()
    private var detects: [Detect] = []
    private var identifies: [Identify] = []
    var info: LabEngineInfo
    /// The outline for a detect call; nil = none found.
    var detection: @Sendable (_ frame: LabFrame, _ kind: LabDetector) -> Detection? = { _, _ in LabFixtures.detection() }
    /// The result of an identify call (`twoPass` says which one was asked).
    var resolve: @Sendable (_ frame: LabFrame, _ twoPass: Bool) -> LabResult = { frame, twoPass in
        LabFixtures.result(width: frame.width, height: frame.height, secondPass: twoPass)
    }
    var backend: LabBackend = .metal
    var metalReason: String?
    private(set) var upgradeStarted = 0
    var failIdentify = false

    init(info: LabEngineInfo = LabFixtures.info()) {
        self.info = info
    }

    var detectCalls: [Detect] { lock.withLock { detects } }
    var identifyCalls: [Identify] { lock.withLock { identifies } }

    func makeFrame(cgImage: CGImage) -> LabFrame? {
        let box = ImageBox(image: cgImage)
        return LabFrame(width: cgImage.width, height: cgImage.height, render: { box.image })
    }

    func makeFrame(pixelBuffer: ScanPixelBuffer) -> LabFrame? {
        let width = CVPixelBufferGetWidth(pixelBuffer.value), height = CVPixelBufferGetHeight(pixelBuffer.value)
        let box = ImageBox(image: LabFixtures.image(width: 64, height: 48))
        return LabFrame(width: width, height: height, render: { box.image })
    }

    func detect(_ frame: LabFrame, area: PixelRect?, kind: LabDetector) async throws -> Detection? {
        lock.withLock { detects.append(Detect(width: frame.width, area: area, kind: kind)) }
        return detection(frame, kind)
    }

    func identify(
        _ frame: LabFrame, detection: Detection?, readNumber: Bool, detectMs: Double, languages: Set<String>?
    ) async throws -> LabResult {
        try record(frame, twoPass: false, readNumber: readNumber, languages: languages, detectMs: detectMs)
    }

    func identifyTwoPass(
        _ frame: LabFrame, first: Detection?, readNumber: Bool, detectMs: Double, languages: Set<String>?
    ) async throws -> LabResult {
        try record(frame, twoPass: true, readNumber: readNumber, languages: languages, detectMs: detectMs)
    }

    private func record(
        _ frame: LabFrame, twoPass: Bool, readNumber: Bool, languages: Set<String>?, detectMs: Double
    ) throws -> LabResult {
        lock.withLock {
            identifies.append(Identify(width: frame.width, twoPass: twoPass, readNumber: readNumber, languages: languages, detectMs: detectMs))
        }
        if failIdentify { throw LabFakeError.failed }
        return resolve(frame, twoPass)
    }

    func rectifiedCrop(_ frame: LabFrame, quad: Quad, width: Int, height: Int) async -> CGImage? {
        LabFixtures.image(width: 63, height: 88)
    }

    func startMetalUpgrade() async { lock.withLock { upgradeStarted += 1 } }
    func settledBackend() async -> LabBackend { backend }
    func metalUnavailableReason() async -> String? { metalReason }
}

enum LabFakeError: Error {
    case failed
}

/// A clock the tests move by hand.
@MainActor
final class LabTestClock {
    var now: Int64 = 10_000
    let step: Int64

    init(step: Int64 = 100) {
        self.step = step
    }

    func tick() -> Int64 {
        now += step
        return now
    }
}

/// A temporary folder removed with the test.
func labTemporaryDirectory(_ test: XCTestCase) throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lab-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    test.addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    return directory
}

/// Writes JPEGs of the given sizes and a `labels.json` (name → accepted keys) into `directory`.
@discardableResult
func labWritePhotos(
    _ photos: [(name: String, width: Int, height: Int, accepted: [String])], into directory: URL
) throws -> LabPhotoFolder {
    var labels: [String: [String]] = [:]
    for photo in photos {
        let data = try XCTUnwrap(LabJPEG.data(LabFixtures.image(width: photo.width, height: photo.height), quality: 0.9))
        try data.write(to: directory.appendingPathComponent(photo.name))
        labels[photo.name] = photo.accepted
    }
    try JSONSerialization.data(withJSONObject: labels).write(to: directory.appendingPathComponent("labels.json"))
    return try LabPhotoFolder.load(url: directory)
}

/// Waits (on the main actor) until `condition` holds.
@MainActor
func labEventually(
    _ message: String = "the condition did not hold", timeout: Duration = .seconds(10), _ condition: () -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        if ContinuousClock.now > deadline {
            XCTFail(message)
            return
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}
