// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

// Port of `ui/lab/FinishBurst.kt`. Finish bursts (#144): a few live frames of one card while it is tilted, labelled
// with its finish, holder and light, for measuring finish detection offline (#146). Recorded in the Lab, saved to the
// app's Documents folder (`finish-bursts/<id>/`), shared from the Lab to the data dir and read by ml/finish_set.py. The
// format is documented there and in ml/README.md; keep both in step.

/// The finish the user says the card has.
enum BurstFinish: String, CaseIterable, Sendable {
    case normal, holo, reverse

    var key: String { rawValue }
}

/// What the card sits in; sleeve glare is the main source of a false reverse holo.
enum BurstHolder: CaseIterable, Sendable {
    case bare, pennySleeve, doubleSleeve, toploader, binder

    var key: String {
        switch self {
        case .bare: "bare"
        case .pennySleeve: "penny"
        case .doubleSleeve: "double"
        case .toploader: "toploader"
        case .binder: "binder"
        }
    }
}

enum BurstLight: String, CaseIterable, Sendable {
    case room, daylight, torch

    var key: String { rawValue }
}

struct BurstLabels: Equatable, Sendable {
    var finish: BurstFinish = .normal
    var holder: BurstHolder = .bare
    var light: BurstLight = .room
}

/// One saved frame of a burst: the analysed frame, its rectified crop, and the card corners in frame pixels.
struct BurstFrame: Equatable, Sendable {
    let frame: String
    let crop: String
    let quad: Quad
    let width: Int
    let height: Int
    let similarity: Float
    /// Milliseconds since the burst's first frame.
    let atMs: Int64
}

/// Collects the frames of one burst. It takes a frame only when it shows `cardKey` and at least `minGapMs` after the
/// previous one, so the frames span the tilt instead of showing the same angle; frames of another card are skipped.
/// Pure, so the rules are unit-tested; the Lab view model saves what `accept` lets through.
struct BurstRecorder: Sendable {
    static let defaultFrames = 8
    static let defaultGapMs: Int64 = 200
    static let format = 1

    let cardKey: String
    let labels: BurstLabels
    let frames: Int
    private let minGapMs: Int64
    private var firstAt: Int64?
    private var lastAt: Int64?
    private(set) var saved: [BurstFrame] = []

    init(cardKey: String, labels: BurstLabels, frames: Int = defaultFrames, minGapMs: Int64 = defaultGapMs) {
        self.cardKey = cardKey
        self.labels = labels
        self.frames = frames
        self.minGapMs = minGapMs
    }

    var done: Bool { saved.count >= frames }

    /// Whether the frame at `nowMs` showing `key` should be saved; if so, its index is `saved.count`.
    func accept(key: String, nowMs: Int64) -> Bool {
        guard !done, key == cardKey else { return false }
        guard let lastAt else { return true }
        return nowMs - lastAt >= minGapMs
    }

    /// Records a saved frame; `nowMs` is the same clock as in `accept`.
    mutating func add(nowMs: Int64, frame: (_ atMs: Int64, _ index: Int) throws -> BurstFrame) rethrows {
        let first = firstAt ?? nowMs
        firstAt = first
        lastAt = nowMs
        saved.append(try frame(nowMs - first, saved.count))
    }

    static func frameName(_ index: Int) -> String { String(format: "frame-%02d.jpg", index) }
    static func cropName(_ index: Int) -> String { String(format: "crop-%02d.jpg", index) }
}

/// `burst.json` of a finished burst (format `BurstRecorder.format`, read by ml/finish_set.py). The keys are Android's.
struct BurstJson: Encodable, Equatable {
    struct Frame: Encodable, Equatable {
        let frame: String
        let crop: String
        /// TL, TR, BR, BL as `[x, y]`, one decimal.
        let quad: [[Double]]
        let width: Int
        let height: Int
        /// Three decimals.
        let similarity: Double
        let atMs: Int64
    }

    let format: Int
    let id: String
    let cardId: String
    let lang: String
    let finish: String
    let holder: String
    let light: String
    let torch: Bool
    let createdAt: String
    let device: String
    let app: String
    let frames: [Frame]

    /// Indented with sorted keys, like the Android file (`toString(1)`) a reader parses by key.
    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

func burstJson(
    id: String, cardId: String, lang: String, labels: BurstLabels, torch: Bool, frames: [BurstFrame],
    createdAt: String, device: String, app: String
) -> BurstJson {
    BurstJson(
        format: BurstRecorder.format, id: id, cardId: cardId, lang: lang, finish: labels.finish.key,
        holder: labels.holder.key, light: labels.light.key, torch: torch, createdAt: createdAt, device: device, app: app,
        frames: frames.map { f in
            BurstJson.Frame(
                frame: f.frame, crop: f.crop, quad: f.quad.points.map { [round1($0.x), round1($0.y)] },
                width: f.width, height: f.height, similarity: round3(Double(f.similarity)), atMs: f.atMs
            )
        }
    )
}

private func round1(_ value: Double) -> Double { (value * 10).rounded() / 10 }

private func round3(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }
