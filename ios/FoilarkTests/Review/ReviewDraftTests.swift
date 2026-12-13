// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of `ui/review/ReviewDraftTest.kt`.
final class ReviewDraftTests: XCTestCase {
    private func item(checkVariant: Bool) -> ReviewItemEntity {
        ReviewItemEntity(
            cropPath: "review/x.jpg", numberRead: nil, reason: .numberNotRead, checkVariant: checkVariant, createdAt: .epoch
        )
    }

    func testOrdinaryItemStartsWithDefaultVariantAndCanBeConfirmed() {
        let d = ReviewDraft.forItem(checkVariant: false)
        XCTAssertEqual(d.finish, .normal)
        XCTAssertEqual(d.edition, .unlimited)
        XCTAssertTrue(d.canConfirm)
    }

    func testTheFinishFollowsTheChosenCardUntilTheUserPicksOne() {
        let holoOnly = Printings.ofKeys(["holo"])
        let several = Printings.ofKeys(["normal", "reverse"])
        let d = ReviewDraft.forItem(checkVariant: false)
        XCTAssertEqual(d.forCard(holoOnly).finish, .holo)
        XCTAssertFalse(d.forCard(holoOnly).finishChosen)
        // Switching to a card with several printings, or unknown ones, goes back to the default.
        XCTAssertEqual(d.forCard(holoOnly).forCard(several).finish, .normal)
        XCTAssertEqual(d.forCard(holoOnly).forCard(nil).finish, .normal)
        // The user's pick stays.
        XCTAssertEqual(d.withFinish(.reverseHolo).forCard(holoOnly).finish, .reverseHolo)
        // Only a picked finish is stored, so the card's finish is not taken for the user's.
        XCTAssertNil(d.forCard(holoOnly).stored().finish)
    }

    /// #219: the variant check follows the chosen candidate, not the item's first match.
    func testTheVariantCheckFollowsTheChosenCard() {
        let firstEdition = Printings.ofKeys(["holo", "firstEdition"])
        let unlimited = Printings.ofKeys(["normal", "reverse"])
        // An item whose best match had no 1st edition: switching to a card with one asks again.
        let switched = ReviewDraft.forItem(checkVariant: false).withRank(1).forCard(firstEdition)
        XCTAssertNil(switched.finish)
        XCTAssertNil(switched.edition)
        XCTAssertFalse(switched.canConfirm)
        // An item that asked: switching to a card without a 1st edition goes back to the defaults.
        let back = ReviewDraft.forItem(checkVariant: true).forCard(unlimited, checkVariant: false)
        XCTAssertEqual(back.finish, .normal)
        XCTAssertEqual(back.edition, .unlimited)
        XCTAssertTrue(back.canConfirm)
        // What the user picked stays; only the open field blocks Confirm.
        let picked = ReviewDraft.forItem(checkVariant: false).withFinish(.holo).forCard(firstEdition)
        XCTAssertEqual(picked.finish, .holo)
        XCTAssertNil(picked.edition)
        XCTAssertTrue(picked.withEdition(.firstEdition).forCard(firstEdition).canConfirm)
    }

    func testCheckThisBlocksConfirmUntilFinishAndEditionArePicked() {
        let d = ReviewDraft.forItem(checkVariant: true)
        XCTAssertFalse(d.canConfirm)
        var finishOnly = d
        finishOnly.finish = .holo
        XCTAssertFalse(finishOnly.canConfirm)
        var editionOnly = d
        editionOnly.edition = .firstEdition
        XCTAssertFalse(editionOnly.canConfirm)
        var both = d
        both.finish = .holo
        both.edition = .firstEdition
        XCTAssertTrue(both.canConfirm)
    }

    func testDefaultsStayMarkedAsDefaultsUntilTheUserPicks() {
        let d = ReviewDraft.forItem(checkVariant: false)
        XCTAssertFalse(d.finishChosen || d.editionChosen || d.conditionChosen)
        // Picking the value it already has still counts as the user's choice.
        let picked = d.withFinish(.normal).withCondition(.poor)
        XCTAssertTrue(picked.finishChosen)
        XCTAssertFalse(picked.editionChosen)
        XCTAssertTrue(picked.conditionChosen)
        XCTAssertEqual(picked.condition, .poor)
    }

    func testQuantityStaysAtLeastOne() {
        let d = ReviewDraft()
        XCTAssertEqual(d.withQuantity(-1).quantity, 1)
        XCTAssertEqual(d.withQuantity(1).withQuantity(1).quantity, 3)
        XCTAssertEqual(d.withQuantity(5000).quantity, ReviewDraft.maxQuantity)
    }

    /// #141: what is stored comes back as it was; defaults stay marked as defaults.
    func testAStoredDraftComesBackAsItWas() {
        let draft = ReviewDraft.forItem(checkVariant: true)
            .withRank(2).withFinish(.holo).withCondition(.poor).withQuantity(2)
        let stored = draft.stored()
        XCTAssertEqual(stored, StoredDraft(rank: 2, finish: .holo, edition: nil, condition: .poor, quantity: 3))

        var entity = item(checkVariant: true)
        entity.draftRank = stored.rank
        entity.draftFinish = stored.finish
        entity.draftEdition = stored.edition
        entity.draftCondition = stored.condition
        entity.draftQuantity = stored.quantity
        XCTAssertEqual(ReviewDraft.restore(entity, ranks: [0, 1, 2], pickedRank: nil), draft)
    }

    func testNothingStoredIsTheNewItemDraftOrTheCardFoundInSearch() {
        let entity = item(checkVariant: false)
        XCTAssertEqual(ReviewDraft.restore(entity, ranks: [0, 1], pickedRank: nil), ReviewDraft.forItem(checkVariant: false))
        XCTAssertEqual(ReviewDraft.restore(entity, ranks: [0, 1, 3], pickedRank: 3).rank, 3)
        // A stored rank whose candidate is gone falls back the same way.
        var gone = entity
        gone.draftRank = 1
        XCTAssertEqual(ReviewDraft.restore(gone, ranks: [0, 3], pickedRank: 3).rank, 3)
        gone.draftRank = 2
        XCTAssertEqual(ReviewDraft.restore(gone, ranks: [0, 1], pickedRank: nil).rank, 0)
        gone.draftRank = 1
        XCTAssertEqual(ReviewDraft.restore(gone, ranks: [0, 1, 3], pickedRank: 3).rank, 1)
    }

    func testAStoredQuantityOutOfRangeIsClamped() {
        var entity = item(checkVariant: false)
        entity.draftQuantity = 100_000
        XCTAssertEqual(ReviewDraft.restore(entity, ranks: [0], pickedRank: nil).quantity, ReviewDraft.maxQuantity)
        entity.draftQuantity = -4
        XCTAssertEqual(ReviewDraft.restore(entity, ranks: [0], pickedRank: nil).quantity, 1)
    }
}

/// Port of `ui/review/CandidateDifferencesTest.kt`.
final class CandidateDifferencesTests: XCTestCase {
    private let sv151 = CardSetEntity(id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international)
    private let obsidian = CardSetEntity(id: "sv03", name: "Obsidian Flames", series: "Scarlet & Violet", language: "en", printedTotal: 197, region: .international)

    private func candidate(_ rank: Int, _ set: CardSetEntity, _ localId: String, _ language: String) -> ReviewCandidate {
        ReviewCandidate(rank: rank, similarity: 0.9, card: card("\(set.id)-\(localId)", set.id, localId, language), set: set)
    }

    func testOneCardInTwoLanguagesDiffersOnlyInTheLanguage() {
        let differences = candidateDifferences([candidate(0, sv151, "006", "en"), candidate(1, sv151, "6", "de")])
        // "006" and "6" are the same number, so only the language tells them apart.
        XCTAssertEqual(differences, CandidateDifferences(number: false, set: false, language: true))
    }

    func testCardsFromTwoSetsDifferInSetAndNumber() {
        let differences = candidateDifferences([candidate(0, sv151, "6", "en"), candidate(1, obsidian, "125", "en")])
        XCTAssertEqual(differences, CandidateDifferences(number: true, set: true, language: false))
    }

    func testASingleCandidateDiffersInNothing() {
        XCTAssertEqual(candidateDifferences([candidate(0, sv151, "6", "en")]), .none)
        XCTAssertEqual(candidateDifferences([]), .none)
    }

    func testTheLanguageIsComparedWithoutCase() {
        let differences = candidateDifferences([candidate(0, sv151, "6", "EN"), candidate(1, sv151, "6", "en")])
        XCTAssertEqual(differences, .none)
    }
}
