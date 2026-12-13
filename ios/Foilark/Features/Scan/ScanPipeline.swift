// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

// The frame half of Android's `ScanViewModel`: every admitted camera frame goes through detect → gate → embed → kNN;
// cards that are not decided yet also get the number OCR and rerank. `LiveScanDecider` turns frames into one decision
// per card. Android runs this on its single `live-scan` worker thread; here it is the `ScanPipeline` actor, and the
// engine behind `ScanEngine` is never used concurrently because the frame source admits one frame at a time.

/// Where the embedder runs (Android `EmbedderBackend`).
enum ScanBackend: String, Equatable, Sendable {
    case cpu = "CPU"
    case gpu = "GPU"
}

/// The recognition engine's state on the Scan screen (Android `ScanEngineState`).
enum ScanEngineState: Equatable, Sendable {
    case loading
    case ready(cards: Int, backend: ScanBackend)
    /// No language pack is installed and usable; `broken` are the ones that failed their checks.
    case noLanguages(broken: Set<String>)
    case failed(message: String)

    var isLoading: Bool { self == .loading }
}

/// What the viewfinder tells the user about the current frame (Android `ScanHint`).
enum ScanHint: Equatable, Sendable {
    /// No card in the guide.
    case looking
    /// A card, but moving or only partly in the guide.
    case holdStill
    /// A card that matches nothing in the installed languages well enough.
    case unknown
    /// Identified; reading the number and waiting for a second agreeing frame.
    case reading
    /// This card was just added; take the next one.
    case done
    /// This card was unsure and went to the review queue; take the next one.
    case queued

    var identified: Bool { self == .reading || self == .done || self == .queued }
}

/// The current frame: outline and guide for the overlay, and the card it shows, if identified (Android `Viewfinder`).
struct Viewfinder: Equatable, Sendable {
    var frameWidth = 0
    var frameHeight = 0
    var outline: Quad? = nil
    var hint: ScanHint = .looking
    var card: RefCard? = nil
    /// The decision the hint belongs to; the screen shows a tray hit only when the hit carries the same one.
    var decision: Int64 = 0
}

/// One frame copied out of the capture buffer into the engine's own image type. `image` is opaque to the pipeline.
struct ScanFrame: Sendable {
    let width: Int
    let height: Int
    let image: any Sendable

    init(width: Int, height: Int, image: any Sendable = ()) {
        self.width = width
        self.height = height
        self.image = image
    }
}

/// One frame's identification (the part of Android's `RecognitionResult` the live scan needs).
struct ScanIdentification: Sendable {
    /// Top matches by embedding similarity, best first.
    var candidates: [Match]
    /// `candidates` after the collector-number rerank.
    var reranked: [Match]
    var reading: NumberReading?
    /// The card's corners in the frame, as recognized (after the 180° check).
    var quad: Quad
    /// The rectified card crop as a JPEG, made only for a decision (review queue, contribution).
    var cropJpeg: @Sendable () -> Data?
    /// The engine's own result, for `ScanEngine.readNumber`; opaque to the pipeline.
    var engineResult: any Sendable = ()

    var best: Match { reranked[0] }

    /// "6/165" as stored on a review item; nil when the OCR read nothing.
    var numberRead: String? {
        reading.map { reading in reading.total.map { "\(reading.number)/\($0)" } ?? reading.number }
    }
}

/// The recognition engine as the live scan uses it. The app's implementation wraps FoilarkVision's `RecognitionEngine`
/// (`VisionScanEngine`); tests and screenshots use fakes.
protocol ScanEngine: Sendable {
    /// Cards in the reference index.
    var cardCount: Int { get }
    /// The outline score a detection needs to count as a card: the learned corner model's or the classic detector's.
    var minOutlineScore: Double { get }
    /// Detects the card outline inside `area` (the guide's search area) only.
    func detect(_ frame: ScanFrame, area: PixelRect) async throws -> Detection?
    /// Embedding and kNN with the 180° check, without the number OCR.
    func identify(_ frame: ScanFrame, detection: Detection?) async throws -> ScanIdentification
    /// Adds the number OCR and the rerank to `base`.
    func readNumber(_ frame: ScanFrame, _ base: ScanIdentification) async -> ScanIdentification
    /// Starts the GPU (Metal) upgrade in the background; recognition keeps running on the CPU meanwhile.
    func startAcceleration() async
    /// The backend once the upgrade has finished, or the current one without an upgrade.
    func settledBackend() async -> ScanBackend
}

/// A decision of the decider, numbered: the viewfinder and the tray entry it produces carry the same number.
struct ScanDecisionEvent: Sendable {
    let event: ScanEvent<ScanIdentification>
    let decision: Int64

    var card: RefCard { event.payload.best.card }
    /// An unsure card, or one whose set needs a variant check, goes to review instead of All Cards.
    var goesToReview: Bool {
        if case .review = event { return true }
        return checkVariant
    }

    var checkVariant: Bool { scanNeedsVariantCheck(setId: card.setId, printings: card.printings) }

    /// Why it went to review: the decider's reason, or the variant check for a confident card of such a set.
    var reviewReason: ReviewReason {
        if case let .review(_, reason) = event { return ReviewReason(scanReason: reason) }
        return .checkVariant
    }
}

extension ReviewReason {
    /// The stored reason of a decider reason; the raw values are the same Kotlin names.
    init(scanReason: ScanReviewReason) {
        self = ReviewReason(rawValue: scanReason.rawValue) ?? .numberNotRead
    }
}

/// One analysed frame: what the viewfinder shows, and the decision it led to, if any.
struct ScanFrameOutput: Sendable {
    let viewfinder: Viewfinder
    let decision: ScanDecisionEvent?
}

/// The live-scan loop over one engine (Android `ScanViewModel.analyze`).
actor ScanPipeline {
    /// The embedding floor below which a frame is "not recognized" (`DEFAULT_MIN_SIMILARITY`).
    static let minSimilarity = defaultMinSimilarity

    private var engine: (any ScanEngine)?
    /// Bumped with every engine change or reset: a frame that started before it is dropped.
    private var generation = 0
    private let decider: LiveScanDecider<ScanIdentification>
    /// Cards the decider handled by queueing them for review; cleared with the decider.
    private var queuedKeys: Set<String> = []
    /// Per card key, the number of its latest decision: a second copy of a print must not show the first one's hit.
    private var decisions: [String: Int64] = [:]
    private var lastDecision: Int64 = 0
    private var previousDetection: Detection?
    private let clock: @Sendable () -> Int64

    /// `clock`: monotonic milliseconds (Android `SystemClock.elapsedRealtime`).
    init(config: DeciderConfig = DeciderConfig(), clock: @escaping @Sendable () -> Int64 = ScanPipeline.uptimeMilliseconds) {
        decider = LiveScanDecider(config: config)
        self.clock = clock
    }

    static func uptimeMilliseconds() -> Int64 { Int64(DispatchTime.now().uptimeNanoseconds / 1_000_000) }

    var hasEngine: Bool { engine != nil }

    func setEngine(_ engine: (any ScanEngine)?) {
        self.engine = engine
        reset()
    }

    /// After a pause or a new engine the card in view is a new situation; don't let an old track decide it.
    func reset() {
        generation += 1
        decider.reset()
        queuedKeys.removeAll()
        decisions.removeAll()
        previousDetection = nil
    }

    /// Nothing was saved for `key` (#126): the decider forgets the card, so holding it in view again retries.
    func forget(_ key: String) {
        decider.forget(key: key)
        queuedKeys.remove(key)
    }

    /// Analyses one frame; nil when there is no engine or the pipeline was reset while the frame ran.
    func analyze(_ frame: ScanFrame, area: PixelRect) async -> ScanFrameOutput? {
        guard let engine else { return nil }
        let started = generation
        let detection: Detection?
        do {
            detection = try await engine.detect(frame, area: area)
        } catch {
            detection = nil
        }
        guard generation == started else { return nil }
        let gate = outlineGate(current: detection, previous: previousDetection, minScore: engine.minOutlineScore)
        previousDetection = detection
        var card: RefCard? = nil
        let signal: FrameSignal<ScanIdentification>
        switch gate {
        case .noOutline, .lowScore, .badShape:
            signal = .empty
        case .moving:
            signal = .unreadable
        case .accepted:
            let result = await identify(engine, frame, detection: detection)
            guard generation == started else { return nil }
            if let result {
                card = result.best.card
                let key = result.best.card.key
                signal = .identified(
                    key: key,
                    related: Set(result.reranked.prefix(3).map(\.card.key)),
                    similarity: result.best.similarity,
                    // A card already decided skipped the OCR; the decider ignores its verdict anyway.
                    unsure: decider.isHandled(key: key)
                        ? .numberNotRead
                        : judgeMatch(reranked: result.reranked, reading: result.reading.map { (number: $0.number, total: $0.total) },
                                     minSimilarity: Self.minSimilarity),
                    payload: result
                )
            } else {
                signal = .unreadable
            }
        }
        let event = decider.onFrame(now: clock(), signal: signal)
        var identifiedKey: String? = nil
        if case let .identified(key, _, _, _, _) = signal { identifiedKey = key }
        var numbered: ScanDecisionEvent? = nil
        if let event {
            lastDecision += 1
            let decided = ScanDecisionEvent(event: event, decision: lastDecision)
            if decided.goesToReview { queuedKeys.insert(decided.card.key) }
            decisions[decided.card.key] = lastDecision
            numbered = decided
        }
        let handledKey = numbered?.card.key ?? identifiedKey.flatMap { decider.isHandled(key: $0) ? $0 : nil }
        let hint: ScanHint
        if let handledKey {
            hint = queuedKeys.contains(handledKey) ? .queued : .done
        } else if identifiedKey != nil {
            hint = .reading
        } else if gate == .accepted {
            hint = .unknown
        } else if gate == .moving {
            hint = .holdStill
        } else {
            hint = .looking
        }
        // Only an outline that passed the score and shape checks is a card; a rejected one (an empty room, a twisted
        // quad) must not be drawn while the hint says there is no card (#55).
        let outline = gate == .accepted || gate == .moving ? detection?.quad : nil
        let viewfinder = Viewfinder(
            frameWidth: frame.width, frameHeight: frame.height, outline: outline, hint: hint, card: card,
            decision: handledKey.flatMap { decisions[$0] } ?? 0
        )
        return ScanFrameOutput(viewfinder: viewfinder, decision: numbered)
    }

    /// Embedding and kNN; the number OCR only for a card that still has to be decided. Nil when nothing in the index
    /// is similar enough, or the engine failed on the frame.
    private func identify(_ engine: any ScanEngine, _ frame: ScanFrame, detection: Detection?) async -> ScanIdentification? {
        guard let base = try? await engine.identify(frame, detection: detection),
              let first = base.candidates.first, !base.reranked.isEmpty,
              first.similarity >= Self.minSimilarity else { return nil }
        if decider.isHandled(key: base.best.card.key) { return base }
        return await engine.readNumber(frame, base)
    }
}
