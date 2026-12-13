// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import FoilarkCore

final class ScanDecisionTests: XCTestCase {
    private func match(_ localId: String, _ similarity: Float, official: Int = 165, lang: String = "en") -> Match {
        Match(index: 0, card: refCard(localId, official: official, lang: lang), similarity: similarity)
    }

    func testNumberAndTotalRankAheadOfNumberOnlyKeepingOrderWithinTier() {
        let a = match("12", 0.9)
        let b = match("6", 0.8, official: 182)
        let c = match("006", 0.7)
        XCTAssertEqual(rerank(candidates: [a, b, c], reading: ("6", "165")), [c, b, a])
        XCTAssertEqual(rerank(candidates: [a, b, c], reading: ("6", nil)), [b, c, a])
        XCTAssertEqual(rerank(candidates: [a, b, c], reading: nil), [a, b, c])
    }

    func testOnlyNumericCollectorIdsDropLeadingZeros() {
        XCTAssertTrue(carriesNumber(card: refCard("006"), reading: ("6", nil)))
        XCTAssertTrue(carriesNumber(card: refCard("000"), reading: ("0", "165")))
        XCTAssertTrue(carriesNumber(card: refCard(" tg01 "), reading: ("TG01", nil)))
    }

    func testConfirmedNumberWithEnoughSimilarityIsConfident() {
        XCTAssertNil(judgeMatch(reranked: [match("006", 0.62), match("025", 0.50)], reading: ("6", "165")))
    }

    func testPictureAloneIsNotConfident() {
        XCTAssertEqual(judgeMatch(reranked: [match("006", 0.95), match("025", 0.30)], reading: nil), .numberNotRead)
    }

    func testWrongNumberWrongTotalAndWeakMatchAreUnsure() {
        XCTAssertEqual(judgeMatch(reranked: [match("006", 0.80)], reading: ("7", "165")), .numberDiffers)
        XCTAssertEqual(judgeMatch(reranked: [match("006", 0.80)], reading: ("6", "182")), .numberDiffers)
        XCTAssertEqual(judgeMatch(reranked: [match("006", 0.40)], reading: ("6", "165")), .numberDiffers)
    }

    func testRivalWithSameNumberAndCloseSimilarityIsUnsure() {
        let de = match("006", 0.70, lang: "de")
        XCTAssertEqual(judgeMatch(reranked: [de, match("006", 0.69)], reading: ("6", "165")), .similarCards)
        XCTAssertNil(judgeMatch(reranked: [de, match("006", 0.60)], reading: ("6", "165")))
    }

    func testFrameSignalAppliesOutlineAndEmbeddingGatesThenReranks() {
        let weak = match("006", 0.44)
        let strongest = match("025", 0.90)
        let checkNumber: ScanNumber = ("6", "165")
        for gate in [GateResult.noOutline, .lowScore(0.20), .badShape] {
            XCTAssertEqual(ScanDecision.frameSignal(gate: gate, candidates: [strongest], reading: checkNumber), .empty)
        }
        XCTAssertEqual(ScanDecision.frameSignal(gate: .moving, candidates: [strongest], reading: checkNumber), .unreadable)
        XCTAssertEqual(ScanDecision.frameSignal(gate: .accepted, candidates: [weak], reading: checkNumber), .unreadable)
        XCTAssertEqual(ScanDecision.frameSignal(gate: .accepted, candidates: [strongest, weak], reading: checkNumber),
                       .identified(key: weak.card.key, related: [strongest.card.key, weak.card.key], similarity: 0.44,
                                   unsure: .numberDiffers, payload: [weak, strongest]))
        XCTAssertEqual(ScanDecision.frameSignal(gate: .accepted, candidates: [strongest, weak], reading: checkNumber,
                                                isHandled: { $0 == strongest.card.key }),
                       .identified(key: strongest.card.key, related: [strongest.card.key, weak.card.key], similarity: 0.90,
                                   unsure: .numberNotRead, payload: [strongest, weak]))
    }

    func testOnlyFinishOverridesDefaultAndDoesNotInterpretPrintRunsAsFinishes() {
        let holo = Match(index: 0, card: refCard("1", printings: ["holo", "wPromo"]), similarity: 0.8)
        XCTAssertEqual(ScanDecision.resolve(.add([holo])), .add(holo, finish: "HOLO", edition: "UNLIMITED", condition: "NEAR_MINT"))
        XCTAssertEqual(CopyDefaults.finishFor(printings: ["reverse"]), "REVERSE_HOLO")
        XCTAssertEqual(CopyDefaults.finishFor(printings: ["holo", "normal"]), "NORMAL")
        XCTAssertEqual(CopyDefaults.finishFor(printings: nil), "NORMAL")
    }

    func testFirstEditionRoutesConfidentHitsToReviewWithThreeDistinctPicks() {
        let first = Match(index: 0, card: refCard("1", printings: ["holo", "firstEdition"]), similarity: 0.8)
        let picks = [first, match("2", 0.7), match("3", 0.65)]
        let candidates = [first] + picks + [match("4", 0.6)]
        XCTAssertEqual(ScanDecision.resolve(.add(candidates)), .review(picks, reason: .checkVariant, checkVariant: true))
        XCTAssertEqual(ScanDecision.resolve(.review(candidates, reason: .similarCards)),
                       .review(picks, reason: .similarCards, checkVariant: true))
        XCTAssertTrue(scanNeedsVariantCheck(setId: "BASE1", printings: nil))
        XCTAssertFalse(scanNeedsVariantCheck(setId: "base1", printings: ["holo"]))
        XCTAssertFalse(scanNeedsVariantCheck(setId: "base4", printings: nil))
    }
}
