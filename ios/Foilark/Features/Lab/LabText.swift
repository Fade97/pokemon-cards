// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The Lab's built texts (Android `StatusLine`, `ocrLine` and `timingLine` in `LabScreen.kt` and `ResultPanel.kt`).
/// The strings are Android's, with `%@` for `%s` and `%lld` for `%d`.
enum LabText {
    static func tr(_ key: String) -> String { NSLocalizedString(key, comment: "") }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: tr(key), arguments: arguments)
    }

    private static func ms(_ value: Double) -> Int { Int(value.rounded()) }

    /// The pill over the camera: what the lab is doing or why it shows no card. Empty when there is nothing to say.
    static func status(
        engine: LabEngineState, live: LabLiveState, still: LabStillState?, paused: Bool, minSimilarity: Float,
        backend: LabBackend? = nil
    ) -> String {
        if case .loading = engine { return tr("scan_lab_loading") }
        if let still {
            return still.result == nil && still.error == nil ? tr("scan_lab_working") : tr("scan_lab_photo")
        }
        if paused { return tr("scan_lab_paused") }
        switch live.gate {
        case .noOutline: return tr("scan_lab_gate_none")
        case let .lowScore(score): return format("scan_lab_gate_low", score)
        case .badShape: return tr("scan_lab_gate_shape")
        case .moving: return tr("scan_lab_gate_moving")
        case .accepted: break
        }
        if let similarity = live.noMatchSimilarity {
            return format("scan_lab_no_match", Double(similarity), Double(minSimilarity))
        }
        if case let .ready(info) = engine {
            let line = format("scan_lab_status", info.cards, info.unseenCards, Double(live.framesPerSecond))
            return backend.map { "\(line) · \($0.rawValue)" } ?? line
        }
        return ""
    }

    /// "0.82 · lead 0.31 · stable".
    static func scores(_ result: LabResult, identified: Bool, stable: Bool) -> String {
        let state = !identified ? "scan_lab_below_min" : stable ? "scan_lab_stable" : "scan_lab_identified"
        return format("scan_lab_scores", Double(result.best.similarity), Double(result.margin), tr(state))
    }

    /// "Gym Heroes · DE", with "· set not trained" for a set the model has not seen.
    static func setLine(_ card: RefCard) -> String {
        format(card.unseen ? "scan_lab_set_unseen" : "scan_lab_set", card.setName, card.lang.uppercased())
    }

    /// What the number OCR read and whether it agrees with the embedding's best card.
    static func ocrLine(_ result: LabResult) -> String {
        guard let reading = result.reading else { return format("scan_lab_ocr_none", result.ocrText ?? "–") }
        let read = reading.total.map { "\(reading.number)/\($0)" } ?? reading.number
        let agrees = recognitionNumberKey(result.candidates[0].card.localId) == reading.number
        return format(agrees ? "scan_lab_ocr_agrees" : "scan_lab_ocr_differs", read)
    }

    /// Detect, embed, kNN, OCR and total in ms, the frame size and what the outline did.
    static func timingLine(_ result: LabResult) -> String {
        let t = result.timings
        let outline = result.found ? format("scan_lab_outline_found", result.detectionScore) : tr("scan_lab_outline_fallback")
        let flipped = result.flipped ? tr("scan_lab_flipped") : ""
        let second = result.secondPass ? tr("scan_lab_second_pass") : ""
        let times = format(
            "scan_lab_timings", ms(t.detect), ms(t.embed), ms(t.knn), ms(t.ocr), ms(t.total), result.frameWidth,
            result.frameHeight
        )
        return times + " · " + outline + flipped + second
    }

    /// "DE 006", the label under a candidate.
    static func candidateLabel(_ card: RefCard) -> String { "\(card.lang.uppercased()) \(card.localId)" }

    /// "0.823", the score under a candidate.
    static func candidateScore(_ match: Match) -> String { String(format: "%.3f", Double(match.similarity)) }

    /// Where the embedder runs: "Running on Metal", "Compiling Metal…", or why Metal was not used.
    static func backendLine(backend: LabBackend, preference: LabBackendPreference, pending: Bool, reason: String?) -> String {
        if preference == .gpu, pending { return tr("scan_lab_backend_compiling") }
        if preference == .gpu, backend == .cpu, let reason { return format("scan_lab_backend_fallback", reason) }
        return format("scan_lab_backend_active", backend.rawValue)
    }

    /// A summary line of the real-photo run for one configuration.
    static func evalSummary(config: String, _ summary: LabEvalSummary) -> String {
        format(
            "scan_lab_real_summary", config, summary.right, summary.evaluated, summary.top1Rate * 100, summary.top3,
            summary.evaluated, summary.top3Rate * 100
        )
    }

    static func evalTiming(_ summary: LabEvalSummary) -> String {
        format(
            "scan_lab_real_timing", summary.shown, summary.shownWrong, summary.medianDetectMs, summary.medianEmbedMs,
            summary.medianKnnMs, summary.medianTotalMs
        )
    }
}
