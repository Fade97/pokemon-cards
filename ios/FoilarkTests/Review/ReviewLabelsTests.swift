// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The sentences of the review footer and its notices (`ReviewScreen.kt`: `Footer`, `reasonExplanation`).
final class ReviewLabelsTests: XCTestCase {
    private let nbsp = "\u{00A0}"

    func testTheSummaryOfUntouchedDefaultsSaysTheyAreDefaults() {
        let summary = ReviewLabels.confirmSummary(draft: ReviewDraft(), card: nil)
        // Unlimited is the quiet default and left out.
        XCTAssertEqual(summary, "Confirm adds 1×\(nbsp)Normal, Near\(nbsp)mint (defaults).")
    }

    func testTheSummaryNamesTheChosenCard() {
        let summary = ReviewLabels.confirmSummary(draft: ReviewDraft(), card: "025/165 Pikachu")
        XCTAssertEqual(summary, "Confirm adds 025/165 Pikachu: 1×\(nbsp)Normal, Near\(nbsp)mint (defaults).")
    }

    func testOnceSomethingIsPickedEachUntouchedValueIsMarkedOnItsOwn() {
        let draft = ReviewDraft().withFinish(.holo).withQuantity(1)
        let summary = ReviewLabels.confirmSummary(draft: draft, card: "025/165 Pikachu")
        // The finish is the user's; the condition is still a default and says so. The edition stays out.
        XCTAssertEqual(summary, "Confirm adds 025/165 Pikachu: 2×\(nbsp)Holo, Near\(nbsp)mint (default).")
    }

    func testAPickedEditionIsPartOfTheCopy() {
        let draft = ReviewDraft().withEdition(.firstEdition).withFinish(.holo).withCondition(.lightlyPlayed)
        XCTAssertEqual(
            ReviewLabels.confirmSummary(draft: draft, card: nil),
            "Confirm adds 1×\(nbsp)1st edition Holo, Lightly\(nbsp)played."
        )
        // Picking Unlimited itself counts as the user's choice: it is part of the copy then.
        let unlimited = ReviewDraft().withEdition(.unlimited)
        XCTAssertEqual(
            ReviewLabels.confirmSummary(draft: unlimited, card: nil),
            "Confirm adds 1×\(nbsp)Unlimited Normal (default), Near\(nbsp)mint (default)."
        )
    }

    func testThereIsNoSummaryWhileTheVariantIsOpen() {
        XCTAssertNil(ReviewLabels.confirmSummary(draft: ReviewDraft.forItem(checkVariant: true), card: "4/102 Charizard"))
    }

    func testTheChosenCardNamesTheSetOrLanguageOnlyWhenThatTellsTheMatchesApart() {
        let set = CardSetEntity(id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international)
        let candidate = ReviewCandidate(
            rank: 0, similarity: 0.9, card: CardEntity(id: "sv03.5-025", setId: "sv03.5", localId: "025", name: "Pikachu", language: "de"), set: set
        )
        XCTAssertEqual(ReviewLabels.chosenCard(candidate, differences: .none), "025/165 Pikachu")
        XCTAssertEqual(
            ReviewLabels.chosenCard(candidate, differences: CandidateDifferences(number: false, set: false, language: true)),
            "025/165 Pikachu, German"
        )
        XCTAssertEqual(
            ReviewLabels.chosenCard(candidate, differences: CandidateDifferences(number: true, set: true, language: true)),
            "025/165 Pikachu, 151, German"
        )
    }

    func testSimilarCardsThatDifferOnlyInTheLanguageGetTheOneClue() {
        let languageOnly = CandidateDifferences(number: false, set: false, language: true)
        XCTAssertEqual(
            ReviewLabels.explanation(reason: .similarCards, differences: languageOnly),
            "Choose the language printed on your card."
        )
        XCTAssertEqual(
            ReviewLabels.explanation(reason: .similarCards, differences: CandidateDifferences(number: true, set: false, language: true)),
            "These cards look almost the same, often one card in two languages. Pick the right one."
        )
        // Another reason keeps its own text, whatever the matches differ in.
        XCTAssertEqual(
            ReviewLabels.explanation(reason: .numberNotRead, differences: languageOnly),
            "Scan number unreadable. Showing the selected match."
        )
    }

    func testEveryReasonHasItsExplanation() {
        let texts = Set(ReviewReason.allCases.map(ReviewLabels.reasonExplanation))
        XCTAssertEqual(texts.count, ReviewReason.allCases.count)
        XCTAssertFalse(texts.contains { $0.isEmpty || $0.hasPrefix("review_") })
    }

    func testTheChipsReadInFullWords() {
        XCTAssertEqual(Finish.allCases.map(ReviewLabels.finish), ["Normal", "Holo", "Reverse holo", "Other finish"])
        XCTAssertEqual(Edition.allCases.map(ReviewLabels.edition), ["Unlimited", "1st edition", "Shadowless"])
        XCTAssertEqual(
            Condition.allCases.map(ReviewLabels.condition),
            ["Near mint", "Lightly played", "Moderately played", "Heavily played", "Poor"]
        )
    }

    func testTheStateNextToAChoiceHeading() {
        XCTAssertEqual(ReviewLabels.choiceState(selected: false, chosen: false), "check this")
        XCTAssertEqual(ReviewLabels.choiceState(selected: true, chosen: false), "default")
        XCTAssertEqual(ReviewLabels.choiceState(selected: true, chosen: true), "your choice")
    }

    func testThePositionAndTheSummaryOfAFinishedPass() {
        XCTAssertEqual(ReviewLabels.position(1, of: 3), "1 of 3")
        XCTAssertEqual(ReviewLabels.doneSummary(confirmed: 2, skipped: 1), "2 added, 1 skipped.")
        XCTAssertEqual(ReviewLabels.doneSummary(confirmed: 0, skipped: 3), "0 added, 3 skipped.")
    }

    func testSetAndLanguageLine() {
        XCTAssertEqual(ReviewLabels.setAndLanguage(set: "151", language: "de"), "151, German")
    }
}
