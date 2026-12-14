// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The rules of `ReviewViewModel.kt`, over the in-memory queue: the pass and its counts, Confirm and its guards, Undo,
/// Skip, Remove, the drafts stored on the items, the card found in search and the contributions.
@MainActor
final class ReviewViewModelTests: XCTestCase {
    private var harnesses: [ReviewHarness] = []

    override func tearDown() async throws {
        harnesses.forEach { $0.stop() }
        harnesses = []
    }

    private func start(
        _ sample: PreviewReviewRepository.Sample = .three,
        target: CollectionEntity? = nil,
        contributions: RecordingContributions = RecordingContributions()
    ) async -> ReviewHarness {
        let harness = await ReviewHarness.start(sample, target: target, contributions: contributions)
        harnesses.append(harness)
        return harness
    }

    // MARK: The pass

    func testTheFirstItemOfTheQueueIsShownWithItsPosition() async {
        let h = await start()
        let state = h.model.state
        XCTAssertEqual(state.current?.id, 1)
        XCTAssertEqual(state.position, 1)
        XCTAssertEqual(state.total, 3)
        XCTAssertEqual(state.waiting, 3)
        XCTAssertEqual(state.confirmed, 0)
        XCTAssertEqual(state.skipped, 0)
        XCTAssertFalse(state.saving)
        XCTAssertFalse(state.saveFailed)
        // Three candidates, best first.
        XCTAssertEqual(state.current?.candidates.map(\.rank), [0, 1, 2])
    }

    func testAnEmptyQueueIsDoneWithNothingToReview() async {
        let h = await start(.empty)
        let state = h.model.state
        XCTAssertFalse(state.loading)
        XCTAssertNil(state.current)
        XCTAssertEqual(state.waiting, 0)
        XCTAssertEqual(state.confirmed + state.skipped, 0)
    }

    func testTheScreenIsLoadingUntilTheQueueHasArrived() {
        let model = ReviewViewModel(repository: PreviewReviewRepository())
        XCTAssertTrue(model.state.loading)
        XCTAssertNil(model.state.current)
    }

    // MARK: Draft

    func testAnItemThatAsksToCheckTheVariantBlocksConfirmUntilBothArePicked() async {
        let h = await start()
        h.model.skip()
        await h.idle()
        await waitFor("the Base Set Charizard is in front") { h.model.state.current?.id == 2 }
        var state = h.model.state
        XCTAssertNil(state.draft.finish)
        XCTAssertNil(state.draft.edition)
        XCTAssertFalse(state.draft.canConfirm)

        // Confirm does nothing while the variant is open.
        h.model.confirm()
        await h.idle()
        XCTAssertTrue(h.repository.addedCopies.isEmpty)

        h.model.setFinish(.holo)
        h.model.setEdition(.firstEdition)
        await h.idle()
        state = h.model.state
        XCTAssertTrue(state.draft.canConfirm)
        XCTAssertTrue(state.draft.finishChosen && state.draft.editionChosen)
    }

    func testTheChosenCandidateChangesTheDraftsVariantCheck() async {
        let h = await start()
        // Item 1 is a plain 151 card; its third match is from Obsidian Flames, also plain.
        h.model.selectCandidate(1)
        XCTAssertEqual(h.model.state.draft.rank, 1)
        XCTAssertEqual(h.model.state.draft.finish, .normal)
        await h.idle()
    }

    func testTheDraftIsStoredOnTheItemAndComesBackForANewScreen() async {
        let h = await start()
        h.model.selectCandidate(1)
        h.model.setFinish(.holo)
        h.model.setCondition(.poor)
        h.model.changeQuantity(2)
        await h.idle()
        // Only the picked fields are stored (#141); the edition stays a default.
        let stored = h.repository.storedItems.first { $0.id == 1 }
        XCTAssertEqual(stored?.draftRank, 1)
        XCTAssertEqual(stored?.draftFinish, .holo)
        XCTAssertNil(stored?.draftEdition)
        XCTAssertEqual(stored?.draftCondition, .poor)
        XCTAssertEqual(stored?.draftQuantity, 3)

        // A new screen (after leaving Review, or a restart) starts from the stored draft.
        let again = await ReviewHarness.start(repository: h.repository)
        harnesses.append(again)
        let draft = again.model.state.draft
        XCTAssertEqual(draft.rank, 1)
        XCTAssertEqual(draft.finish, .holo)
        XCTAssertTrue(draft.finishChosen)
        XCTAssertFalse(draft.editionChosen)
        XCTAssertEqual(draft.condition, .poor)
        XCTAssertEqual(draft.quantity, 3)
    }

    func testTheChoicesDoNotChangeWhileTheItemIsBeingSaved() async {
        let h = await start()
        h.model.confirm()
        XCTAssertTrue(h.model.state.saving)
        h.model.setFinish(.holo)
        h.model.changeQuantity(1)
        h.model.skip()
        await h.idle()
        // Nothing the user tapped while saving counts: the copy has the defaults and the item was not skipped.
        XCTAssertEqual(h.repository.addedCopies.first?.finish, .normal)
        XCTAssertEqual(h.repository.addedCopies.first?.quantity, 1)
        XCTAssertEqual(h.model.state.skipped, 0)
    }

    // MARK: Confirm

    func testConfirmAddsTheCopyAndMovesOnToTheNextItem() async {
        let h = await start()
        h.model.setFinish(.holo)
        h.model.setCondition(.lightlyPlayed)
        h.model.changeQuantity(1)
        h.model.confirm()
        await h.idle()
        await waitFor("the next item is in front") { h.model.state.current?.id == 2 }

        let copy = h.repository.addedCopies.first
        XCTAssertEqual(h.repository.addedCopies.count, 1)
        XCTAssertEqual(copy?.cardId, "sv03.5-006")
        XCTAssertEqual(copy?.language, "de")
        XCTAssertEqual(copy?.finish, .holo)
        XCTAssertEqual(copy?.edition, .unlimited)
        XCTAssertEqual(copy?.condition, .lightlyPlayed)
        XCTAssertEqual(copy?.quantity, 2)

        let state = h.model.state
        XCTAssertEqual(state.confirmed, 1)
        XCTAssertEqual(state.position, 2)
        XCTAssertEqual(state.total, 3)
        XCTAssertEqual(state.waiting, 2)
        XCTAssertFalse(state.saving)
        // The confirmation can be undone.
        XCTAssertEqual(h.model.undo?.candidate.card.id, "sv03.5-006")
        XCTAssertEqual(h.model.undo?.draft.quantity, 2)
    }

    func testConfirmAddsTheChosenCandidateNotTheFirst() async {
        let h = await start()
        h.model.selectCandidate(1)
        h.model.confirm()
        await h.idle()
        XCTAssertEqual(h.repository.addedCopies.first?.language, "en")
    }

    func testAFreshItemIgnoresConfirmUntilItHasSettled() async {
        let h = await start()
        h.model.onShown(1)
        h.uptime.advance(ReviewViewModel.settleMs - 1)
        // A double tap meant for the last card (#248): too early.
        h.model.confirm()
        h.model.skip()
        await h.idle()
        XCTAssertTrue(h.repository.addedCopies.isEmpty)
        XCTAssertEqual(h.model.state.skipped, 0)

        h.uptime.advance(1)
        h.model.confirm()
        await h.idle()
        XCTAssertEqual(h.repository.addedCopies.count, 1)
    }

    func testADoubleTapConfirmsTheItemOnce() async {
        let h = await start()
        h.model.confirm()
        h.model.confirm()
        await h.idle()
        XCTAssertEqual(h.repository.addedCopies.count, 1)
    }

    func testConfirmAddsTheCopyToTheScanTarget() async {
        let binder = CollectionEntity(id: 7, uuid: "binder-uuid", name: "Binder", kind: .custom, updatedAt: .epoch)
        let h = await start(target: binder)
        await waitFor("the scan target is known") { h.model.target?.uuid == "binder-uuid" }
        h.model.confirm()
        await h.idle()
        XCTAssertEqual(h.repository.addedCopies.first?.targetUuid, "binder-uuid")
    }

    func testWithoutAScanTargetTheCopyOnlyGoesToAllCards() async {
        let h = await start()
        h.model.confirm()
        await h.idle()
        XCTAssertNil(h.repository.addedCopies.first?.targetUuid)
        XCTAssertNil(h.model.target)
    }

    func testAFailedConfirmKeepsTheItemAndSaysSo() async {
        let h = await start()
        h.repository.failNextWrite("confirm")
        h.model.confirm()
        await h.idle()
        var state = h.model.state
        XCTAssertEqual(state.current?.id, 1)
        XCTAssertTrue(state.saveFailed)
        XCTAssertFalse(state.saving)
        XCTAssertEqual(state.confirmed, 0)
        XCTAssertNil(h.model.undo)

        // Trying again works and clears the note.
        h.model.confirm()
        await h.idle()
        await waitFor("the next item is in front") { h.model.state.current?.id == 2 }
        state = h.model.state
        XCTAssertFalse(state.saveFailed)
        XCTAssertEqual(h.repository.addedCopies.count, 1)
    }

    // MARK: Undo

    func testUndoPutsTheItemBackWithItsChoicesAndTheCountGoesBack() async {
        let h = await start()
        h.model.setFinish(.holo)
        h.model.changeQuantity(1)
        h.model.confirm()
        await h.idle()
        await waitFor("the next item is in front") { h.model.state.current?.id == 2 }

        h.model.undoConfirm()
        await h.idle()
        await waitFor("the item is back in front") { h.model.state.current?.id == 1 }
        let state = h.model.state
        XCTAssertTrue(h.repository.addedCopies.isEmpty)
        XCTAssertNil(h.model.undo)
        XCTAssertEqual(state.confirmed, 0)
        XCTAssertEqual(state.waiting, 3)
        XCTAssertEqual(state.draft.finish, .holo)
        XCTAssertTrue(state.draft.finishChosen)
        XCTAssertEqual(state.draft.quantity, 2)
    }

    func testUndoTwiceNeverRemovesASecondCopy() async {
        let h = await start()
        h.model.confirm()
        await h.idle()
        await waitFor("the next item is in front") { h.model.state.current?.id == 2 }
        h.model.skip()
        await h.idle()
        await waitFor("the third item is in front") { h.model.state.current?.id == 3 }
        h.model.confirm()
        await h.idle()
        XCTAssertEqual(h.repository.addedCopies.count, 2)

        // Only the last confirmation is kept: one Undo takes back the Pikachu, the second finds nothing.
        h.model.undoConfirm()
        h.model.undoConfirm()
        await h.idle()
        XCTAssertEqual(h.repository.addedCopies.count, 1)
        XCTAssertEqual(h.repository.addedCopies.first?.cardId, "sv03.5-006")
    }

    func testUndoWithTheCopyAlreadyGoneChangesNothing() async {
        let h = await start()
        h.model.confirm()
        await h.idle()
        let confirmed = h.model.undo?.confirmed
        XCTAssertNotNil(confirmed)
        // The copy is taken back once; a second undo of the same confirmation finds it gone.
        let first = try? await h.repository.undoConfirm(confirmed!)
        let second = try? await h.repository.undoConfirm(confirmed!)
        XCTAssertEqual(first, true)
        XCTAssertEqual(second, false)
    }

    // MARK: Skip

    func testSkipMovesTheItemToTheBackAndLeavesThePass() async {
        let h = await start()
        h.model.skip()
        await h.idle()
        await waitFor("the second item is in front") { h.model.state.current?.id == 2 }
        var state = h.model.state
        XCTAssertEqual(state.skipped, 1)
        XCTAssertEqual(state.position, 2)
        XCTAssertEqual(state.total, 3)
        // Skipped items stay in the queue: the Scan screen's badge counts them.
        XCTAssertEqual(state.waiting, 3)
        XCTAssertEqual(h.repository.storedItems.map(\.id), [2, 3, 1])

        h.model.skip()
        await h.idle()
        await waitFor("the third item is in front") { h.model.state.current?.id == 3 }
        h.model.skip()
        await h.idle()
        await waitFor("the pass is over") { h.model.state.current == nil }
        state = h.model.state
        XCTAssertEqual(state.skipped, 3)
        XCTAssertEqual(state.confirmed, 0)
        XCTAssertEqual(state.waiting, 3)

        // A new pass starts over the skipped items.
        h.model.reviewSkippedAgain()
        state = h.model.state
        XCTAssertNotNil(state.current)
        XCTAssertEqual(state.skipped, 0)
        XCTAssertEqual(state.position, 1)
        XCTAssertEqual(state.total, 3)
    }

    // MARK: Remove

    func testRemoveDropsTheItemWithItsCrop() async {
        let h = await start()
        let crop = h.repository.storedItems.first?.cropPath
        XCTAssertNotNil(crop)
        h.model.discard()
        await h.idle()
        await waitFor("the next item is in front") { h.model.state.current?.id == 2 }
        XCTAssertEqual(h.model.state.waiting, 2)
        XCTAssertEqual(h.repository.storedItems.map(\.id), [2, 3])
        XCTAssertTrue(h.repository.addedCopies.isEmpty)
        XCTAssertNil(h.model.undo)
    }

    func testNotACardIsOnlyOfferedWhenTheBuildCollectsThem() async {
        let off = await start()
        XCTAssertFalse(off.model.collectsNotCards)
        let on = await start(contributions: RecordingContributions(collectsNotCards: true))
        XCTAssertTrue(on.model.collectsNotCards)
    }

    func testNotACardRemovesTheScanAndSendsItWithTheCardItWasTakenFor() async {
        let contributions = RecordingContributions(collectsNotCards: true)
        let h = await start(contributions: contributions)
        h.model.notACard()
        await h.idle()
        await waitFor("the next item is in front") { h.model.state.current?.id == 2 }
        XCTAssertEqual(h.repository.storedItems.map(\.id), [2, 3])
        XCTAssertEqual(contributions.notCards, [CardKey(id: "sv03.5-006", language: "de")])
    }

    // MARK: Contributions

    func testConfirmQueuesTheCropForTheDatasetAndUndoWithdrawsIt() async {
        let contributions = RecordingContributions()
        let h = await start(contributions: contributions)
        h.model.confirm()
        await h.idle()
        // The scanner's own top match was confirmed: no hard negative.
        XCTAssertEqual(contributions.contributed, [.init(cardId: "sv03.5-006", language: "de", predicted: nil)])
        XCTAssertEqual(h.model.undo?.contributionId, 42)

        h.model.undoConfirm()
        await h.idle()
        XCTAssertEqual(contributions.withdrawn, [42])
    }

    func testAnotherCardThanTheTopMatchIsSentWithTheTopMatchAsAHardNegative() async {
        let contributions = RecordingContributions()
        let h = await start(contributions: contributions)
        h.model.selectCandidate(1)
        h.model.confirm()
        await h.idle()
        XCTAssertEqual(
            contributions.contributed,
            [.init(cardId: "sv03.5-006", language: "en", predicted: CardKey(id: "sv03.5-006", language: "de"))]
        )
    }

    // MARK: Find the card

    func testACardFoundInSearchBecomesTheChosenCandidateAndTheChoicesStay() async {
        let h = await start()
        h.model.setFinish(.reverseHolo)
        await h.idle()
        h.model.useCard(itemId: 1, cardId: "sv03.5-025", language: "en")
        await h.idle()
        // The draft and the item's candidates arrive through separate observations: wait for both (it flaked on CI
        // when only the draft was there yet, review d5b).
        await waitFor("the picked card is chosen and listed") {
            h.model.state.draft.rank == PreviewReviewRepository.pickedRank
                && h.model.state.current?.candidates.contains { $0.rank == PreviewReviewRepository.pickedRank } == true
        }
        let state = h.model.state
        let picked = state.current?.candidates.first { $0.rank == PreviewReviewRepository.pickedRank }
        XCTAssertEqual(picked?.card.id, "sv03.5-025")
        XCTAssertEqual(picked?.isPickedByHand, true)
        // The finish picked so far stays.
        XCTAssertEqual(state.draft.finish, .reverseHolo)
        // The best matches stay too, the pick comes after them.
        XCTAssertEqual(state.current?.candidates.map(\.rank), [0, 1, 2, 3])
    }

    func testACardFoundInSearchStaysChosenWithoutAnInMemoryDraft() async {
        let h = await start()
        h.model.useCard(itemId: 1, cardId: "sv03.5-025", language: "en")
        await h.idle()
        await waitFor("the picked card is chosen") { h.model.state.draft.rank == PreviewReviewRepository.pickedRank }
        XCTAssertEqual(h.model.state.draft.rank, 3)
    }

    func testAPickedCardWithAFirstEditionAsksForTheVariant() async {
        let h = await start()
        h.model.useCard(itemId: 1, cardId: "base1-58", language: "en")
        await h.idle()
        await waitFor("the picked card is chosen and listed") {
            h.model.state.draft.rank == PreviewReviewRepository.pickedRank
                && h.model.state.current?.candidates.contains { $0.rank == PreviewReviewRepository.pickedRank } == true
        }
        // #219: the check follows the chosen card, not the item.
        XCTAssertNil(h.model.state.draft.finish)
        XCTAssertNil(h.model.state.draft.edition)
        XCTAssertFalse(h.model.state.draft.canConfirm)
    }

    func testAPickForAnItemThatIsGoneDoesNothing() async {
        let h = await start(.one)
        h.model.discard()
        await h.idle()
        h.model.useCard(itemId: 1, cardId: "sv03.5-025", language: "en")
        await h.idle()
        XCTAssertTrue(h.repository.storedItems.isEmpty)
    }

    func testPickingACardThatWasACandidateMovesItToThePickedRank() async {
        let h = await start()
        h.model.useCard(itemId: 1, cardId: "sv03.5-006", language: "en")
        await h.idle()
        await waitFor("the card is picked") { h.model.state.draft.rank == PreviewReviewRepository.pickedRank }
        let candidates = h.repository.storedCandidates(1)
        // The pipeline's rank-1 row is gone; the card is there once, by hand.
        XCTAssertEqual(candidates.map(\.rank), [0, 2, 3])
        XCTAssertEqual(candidates.last?.similarity, ReviewCandidateEntity.pickedByHand)
    }

    // MARK: Badge

    func testTheQueueCountFollowsTheItems() async {
        let repository = PreviewReviewRepository()
        var counts: [Int] = []
        let stream = repository.observeCount()
        var iterator = stream.makeAsyncIterator()
        counts.append(await iterator.next() ?? -1)
        _ = try? await repository.discard(itemId: 1)
        counts.append(await iterator.next() ?? -1)
        XCTAssertEqual(counts, [3, 2])
    }
}
