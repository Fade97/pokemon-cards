// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The Lab's built texts, and that every string it asks for is in `Localizable.xcstrings`.
final class LabTextTests: XCTestCase {
    private let info = LabFixtures.info(cards: 4_200, unseen: 31)

    private func status(
        engine: LabEngineState? = nil, live: LabLiveState = LabLiveState(), still: LabStillState? = nil,
        paused: Bool = false, backend: LabBackend? = nil
    ) -> String {
        LabText.status(
            engine: engine ?? .ready(info), live: live, still: still, paused: paused, minSimilarity: 0.45, backend: backend
        )
    }

    private func still(result: LabResult? = nil, error: String? = nil) -> LabStillState {
        LabStillState(photo: LabFixtures.image(width: 8, height: 6), result: result, savedTo: nil, error: error, usedGuide: false)
    }

    // MARK: Status pill

    func testStatusFollowsAndroidsOrder() {
        XCTAssertEqual(status(engine: .loading), "Loading model…")
        XCTAssertEqual(status(still: still()), "Recognizing photo…")
        XCTAssertEqual(status(still: still(result: LabFixtures.result())), "Photo")
        XCTAssertEqual(status(still: still(error: "boom")), "Photo")
        XCTAssertEqual(status(paused: true), "Paused")
        // Loading wins over a photo, a photo over the pause.
        XCTAssertEqual(status(engine: .loading, still: still()), "Loading model…")
        XCTAssertEqual(status(still: still(result: LabFixtures.result()), paused: true), "Photo")
    }

    func testStatusSaysWhyNoCardIsShown() {
        var live = LabLiveState()
        XCTAssertEqual(status(live: live), "Looking for a card")
        live.gate = .badShape
        XCTAssertEqual(status(live: live), "Outline is not card-shaped")
        live.gate = .moving
        XCTAssertEqual(status(live: live), "Hold still")
        live.gate = .lowScore(0.07)
        XCTAssertEqual(status(live: live), "Outline unsure (score 0.07): place one card in the frame, filling most of it")
        live.gate = .accepted
        live.noMatchSimilarity = 0.31
        XCTAssertEqual(status(live: live), "No match (best 0.31, needs 0.45)")
    }

    func testStatusShowsTheIndexSizeFrameRateAndBackend() {
        var live = LabLiveState()
        live.gate = .accepted
        live.framesPerSecond = 7.5
        XCTAssertEqual(status(live: live), "4200 cards (31 unseen) · 7.5 fps")
        XCTAssertEqual(status(live: live, backend: .metal), "4200 cards (31 unseen) · 7.5 fps · Metal")
        XCTAssertEqual(status(engine: .failed("x"), live: live), "")
    }

    // MARK: Result panel

    func testScoresLine() {
        let result = LabFixtures.result(similarity: 0.9)
        XCTAssertEqual(LabText.scores(result, identified: true, stable: false), "0.90 · lead 0.10 · identified")
        XCTAssertEqual(LabText.scores(result, identified: true, stable: true), "0.90 · lead 0.10 · stable")
        XCTAssertEqual(LabText.scores(result, identified: false, stable: true), "0.90 · lead 0.10 · no match")
    }

    func testSetLineMarksSetsTheModelHasNotSeen() {
        XCTAssertEqual(LabText.setLine(LabFixtures.card()), "30th Anniversary · DE")
        XCTAssertEqual(LabText.setLine(LabFixtures.card(unseen: true)), "30th Anniversary · DE · set not trained")
    }

    func testNumberReadingLineComparesWithTheEmbeddingsBestCard() {
        // Not read: the text Vision saw, or a dash.
        XCTAssertEqual(LabText.ocrLine(LabFixtures.result()), "Number not read (–)")
        XCTAssertEqual(LabText.ocrLine(LabFixtures.result(ocrText: "Illus. Foo | 8")), "Number not read (Illus. Foo | 8)")
        // The best card is "008": a read "8/165" matches ("008" and "8" are the same number) ...
        XCTAssertEqual(
            LabText.ocrLine(LabFixtures.result(reading: NumberReading(number: "8", total: "165"))), "Number read 8/165, matches"
        )
        XCTAssertEqual(LabText.ocrLine(LabFixtures.result(reading: NumberReading(number: "8", total: nil))), "Number read 8, matches")
        // ... another number does not.
        XCTAssertEqual(
            LabText.ocrLine(LabFixtures.result(reading: NumberReading(number: "9", total: "165"))),
            "Number read 9/165, differs from best match"
        )
    }

    func testTimingLineHasTheStagesTheFrameAndTheOutline() {
        XCTAssertEqual(
            LabText.timingLine(LabFixtures.result()),
            "Detect 12 · embed 34 · kNN 5 · OCR 0 · total 51 ms · 640×480 · outline score 0.87"
        )
        XCTAssertEqual(
            LabText.timingLine(LabFixtures.result(found: false, secondPass: true, flipped: true)),
            "Detect 12 · embed 34 · kNN 5 · OCR 0 · total 51 ms · 640×480 · no outline, centre box used · upside down · second pass kept"
        )
    }

    func testCandidateTexts() {
        let result = LabFixtures.result()
        XCTAssertEqual(LabText.candidateLabel(result.reranked[1].card), "DE 009")
        XCTAssertEqual(LabText.candidateScore(result.reranked[1]), "0.800")
    }

    func testRealPhotoSummaryLines() {
        let summary = LabEvalSummary(
            n: 73, evaluated: 73, right: 62, top3: 70, shown: 66, shownWrong: 2, medianDetectMs: 88, medianEmbedMs: 41,
            medianKnnMs: 6, medianOcrMs: 0, medianTotalMs: 140, secondPassKept: 9, top1Rate: 0.8493, top3Rate: 0.9589
        )
        XCTAssertEqual(
            LabText.evalSummary(config: "LEARNED+TWOPASS", summary),
            "LEARNED+TWOPASS: top-1 62/73 (84.9%) · top-3 70/73 (95.9%)"
        )
        XCTAssertEqual(
            LabText.evalTiming(summary), "shown 66 (wrong 2) · median detect 88 ms · embed 41 ms · kNN 6 ms · total 140 ms"
        )
    }

    // MARK: Strings

    /// A key missing from the catalog comes back as the key itself.
    func testEveryStringTheLabAsksForIsInTheCatalog() {
        let keys = """
        scan_camera_rationale scan_lab_loading scan_lab_working scan_lab_photo scan_lab_paused scan_lab_status scan_lab_hint \
        scan_lab_crop scan_lab_set scan_lab_set_unseen scan_lab_scores scan_lab_stable scan_lab_identified scan_lab_below_min \
        scan_lab_ocr_none scan_lab_ocr_agrees scan_lab_ocr_differs scan_lab_timings scan_lab_outline_found \
        scan_lab_outline_fallback scan_lab_flipped scan_lab_second_pass scan_lab_capture scan_lab_pause scan_lab_resume \
        scan_lab_back_to_live scan_lab_gallery scan_lab_ocr scan_lab_save scan_lab_two_pass scan_lab_burst \
        scan_lab_burst_record scan_lab_burst_cancel scan_lab_burst_hint scan_lab_burst_recording scan_lab_burst_saved \
        scan_lab_torch scan_lab_gate_none scan_lab_gate_low scan_lab_gate_shape scan_lab_gate_moving scan_lab_no_match \
        scan_lab_min_similarity scan_lab_details scan_lab_less scan_lab_torch_off scan_lab_languages scan_lab_detector \
        scan_lab_detector_learned scan_lab_detector_classic scan_lab_min_score scan_lab_saved scan_lab_title \
        scan_lab_packs_missing scan_lab_backend scan_lab_backend_gpu scan_lab_backend_cpu scan_lab_backend_active \
        scan_lab_backend_compiling scan_lab_backend_fallback scan_lab_burst_share scan_lab_real scan_lab_real_hint \
        scan_lab_real_choose scan_lab_real_run scan_lab_real_stop scan_lab_real_ocr scan_lab_real_folder \
        scan_lab_real_missing scan_lab_real_failed scan_lab_real_progress scan_lab_real_summary scan_lab_real_timing \
        scan_lab_real_skipped scan_lab_real_export
        """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        XCTAssertEqual(keys.count, Set(keys).count, "a key listed twice")
        for key in keys {
            XCTAssertNotEqual(LabText.tr(key), key, "\(key) is not in Localizable.xcstrings")
        }
    }

    func testAndroidsTextsAreKeptWordForWord() {
        XCTAssertEqual(LabText.tr("scan_lab_hint"), "Place one card inside the dashed frame, flat and filling most of it.")
        XCTAssertEqual(LabText.tr("scan_lab_burst"), "Finish burst (#144)")
        XCTAssertEqual(LabText.tr("scan_lab_two_pass"), "Two-pass (photos)")
        XCTAssertEqual(LabText.tr("scan_lab_torch_off"), "Light ✓")
        XCTAssertEqual(
            LabText.format("scan_lab_burst_recording", 3, 8, "de/30th-008"), "Tilt the card: 3 of 8 frames (de/30th-008)"
        )
        XCTAssertEqual(LabText.format("scan_lab_burst_saved", 2, "de/30th-008"), "2 bursts saved, last de/30th-008")
        XCTAssertEqual(LabText.format("scan_lab_min_similarity", 0.45), "Min. similarity 0.45")
        XCTAssertEqual(LabText.format("scan_lab_min_score", 0.1), "Min. outline score 0.10")
    }
}
