// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import FoilarkCore

/// Port of android `data/collections/SetSlotsTest.kt`.
final class SetSlotsTests: XCTestCase {
    private let set = CardSetEntity(id: "s", name: "Set", series: "S", language: "en", printedTotal: 5, region: .international)

    private func owned(_ localId: String, _ language: String, quantity: Int = 1, type: EnergyType = .fire) -> CopyWithCard {
        CopyWithCard(copy: fxCopy("s-\(localId)", language, quantity: quantity), card: fxCard("s-\(localId)", "s", localId, language, type), set: set)
    }

    func testEveryNumberUpToTheTotalGetsASlotEvenWithoutCatalogData() {
        let slots = buildSetSlots(printedTotal: 5, catalogCards: [], copies: [], languages: nil)
        XCTAssertEqual(slots.map(\.localId), ["1", "2", "3", "4", "5"])
        XCTAssertTrue(slots.allSatisfy { !$0.owned && $0.card == nil })
    }

    func testPrintsOfOneNumberShareASlotAndSecretRaresComeAfterTheTotal() {
        let catalog = [fxCard("s-002", "s", "002", "en"), fxCard("s-TG01", "s", "TG01", "en"), fxCard("s-007", "s", "007", "en")]
        let copies = [owned("002", "en", quantity: 2), owned("002", "de"), owned("007", "en")]
        let slots = buildSetSlots(printedTotal: 5, catalogCards: catalog, copies: copies, languages: nil)
        XCTAssertEqual(slots.map(\.localId), ["1", "002", "3", "4", "5", "007", "TG01"])
        XCTAssertTrue(slots[1].owned)
        XCTAssertEqual(slots[1].copies, 3)
        XCTAssertTrue(slots[5].owned)
        XCTAssertFalse(slots[6].owned)
    }

    func testLanguageFilterDecidesWhichCopiesFillASlotAndWhichPrintShows() {
        let catalog = [fxCard("s-001", "s", "001", "en"), fxCard("s-001", "s", "001", "de")]
        let copies = [owned("001", "de")]

        let english = buildSetSlots(printedTotal: 5, catalogCards: catalog, copies: copies, languages: ["en"])
        XCTAssertFalse(english[0].owned)
        XCTAssertEqual(english[0].card?.language, "en")

        let german = buildSetSlots(printedTotal: 5, catalogCards: catalog, copies: copies, languages: ["de"])
        XCTAssertTrue(german[0].owned)
        XCTAssertEqual(german[0].card?.language, "de")

        let all = buildSetSlots(printedTotal: 5, catalogCards: catalog, copies: copies, languages: nil)
        XCTAssertEqual(all[0].card?.language, "de") // the owned print wins
    }

    func testANumberOnlyPrintedInOtherLanguagesShowsNoOtherPrint() {
        let catalog = [fxCard("s-001", "s", "001", "en"), fxCard("s-001", "s", "001", "de")]
        let french = buildSetSlots(printedTotal: 5, catalogCards: catalog, copies: [], languages: ["fr"])
        XCTAssertNil(french[0].card)
        XCTAssertTrue(french[0].otherLanguagesOnly)
        XCTAssertEqual(french[0].localId, "001")
        XCTAssertFalse(french[1].otherLanguagesOnly) // 002: printed in no language here
    }

    func testSlotForAnUnknownNumberHasNoCard() {
        let slots = buildSetSlots(printedTotal: 5, catalogCards: [], copies: [owned("001", "en")], languages: nil)
        XCTAssertNil(slots[1].card)
        XCTAssertEqual(slots[0].energyType, .fire)
    }

    func testProgressCountsBaseNumbersOfThePrintedTotalAndSecretRaresApart() {
        // 160 base cards and 10 secret rares of a 165-card set read 160/165 +10, not 170/165 (#132).
        let owned = (1...160).map { String(repeating: "0", count: 3 - String($0).count) + String($0) } + (166...175).map(String.init)
        let progress = setProgress(owned, printedTotal: 165)
        XCTAssertEqual(progress, SetProgress(base: 160, printedTotal: 165, secret: 10))
        XCTAssertEqual(progress.fraction, 160 / 165, accuracy: 0.0001)
    }

    func testProgressNeverPassesTheWholeSet() {
        let progress = setProgress((1...170).map(String.init), printedTotal: 165)
        XCTAssertEqual(progress.base, 165)
        XCTAssertEqual(progress.secret, 5)
        XCTAssertEqual(progress.fraction, 1)
    }

    func testProgressCountsPaddedNumbersOnceAndLettersAsSecret() {
        XCTAssertEqual(setProgress(["006", "6", "TG05", "0"], printedTotal: 10), SetProgress(base: 1, printedTotal: 10, secret: 2))
    }

    func testSetDetailProgressMatchesItsSlotsWhileTheOwnedFilterListsEverySlot() {
        let copies = [owned("001", "en"), owned("005", "en"), owned("007", "en"), owned("TG01", "en")]
        let detail = SetDetail(set: set, languages: ["en"], slots: buildSetSlots(printedTotal: 5, catalogCards: [], copies: copies, languages: nil), copies: copies)
        XCTAssertEqual(detail.ownedNumbers, 4)
        XCTAssertEqual(detail.progress, SetProgress(base: 2, printedTotal: 5, secret: 2))
    }

    func testSetDetailMissingSplitsBaseNumbersFromSecretRaresAndAddsUpToTheMissingFilter() {
        let catalog = [fxCard("s-006", "s", "006", "en"), fxCard("s-007", "s", "007", "en"), fxCard("s-TG01", "s", "TG01", "en")]
        let copies = [owned("001", "en"), owned("005", "en"), owned("007", "en")]
        let detail = SetDetail(set: set, catalogCards: catalog, copies: copies, languages: nil)
        // 2/5 owned in the header, so 3 base numbers missing; 006 and TG01 are the secret rares still missing.
        XCTAssertEqual(detail.missing, SetMissing(base: 3, secret: 2))
        XCTAssertEqual(detail.missing.total, detail.slots.filter { !$0.owned }.count)
        XCTAssertEqual(detail.missing.base, detail.set.printedTotal - detail.progress.base)
        XCTAssertEqual(detail.languages, ["en"])
    }

    func testProgressWithoutAPrintedTotalIsEmpty() {
        XCTAssertEqual(setProgress(["1"], printedTotal: 0).fraction, 0)
        XCTAssertEqual(setProgress(["1"], printedTotal: 0).secret, 1)
    }
}

/// Port of android `data/collections/SetMilestonesTest.kt`.
final class SetMilestonesTests: XCTestCase {
    private let set = CardSetEntity(id: "s", name: "Set", series: "S", language: "en", printedTotal: 4, region: .international)

    private func copy(_ localId: String, _ language: String = "en") -> CopyWithCard {
        CopyWithCard(copy: fxCopy("s-\(localId)", language), card: fxCard("s-\(localId)", "s", localId, language), set: set)
    }

    func testLevelsCountTheBaseSetOnly() {
        XCTAssertEqual(Milestones.reached(SetProgress(base: 0, printedTotal: 4, secret: 3)), [])
        XCTAssertEqual(Milestones.reached(SetProgress(base: 2, printedTotal: 4, secret: 0)), [25, 50])
        XCTAssertEqual(Milestones.reached(SetProgress(base: 165, printedTotal: 165, secret: 0)), Milestones.levels)
        // 82 of 165 is just under half.
        XCTAssertEqual(Milestones.reached(SetProgress(base: 82, printedTotal: 165, secret: 40)), [25])
        XCTAssertEqual(Milestones.reached(SetProgress(base: 3, printedTotal: 0, secret: 0)), [])
    }

    private final class Fixture: Sendable {
        let copies: FxLocked<[CopyWithCard]>
        let celebrated = FxLocked<Set<String>>([])
        let seeded = FxLocked(false)
        let milestones: SetMilestones

        init(_ initial: [CopyWithCard]) {
            let copies = FxLocked(initial)
            let celebrated = self.celebrated
            let seeded = self.seeded
            self.copies = copies
            milestones = SetMilestones(
                celebrated: .init(get: { celebrated.get() }, set: { celebrated.set($0) }),
                seeded: .init(get: { seeded.get() }, set: { seeded.set($0) }),
                allCopies: { copies.get() },
                copiesInSet: { id in copies.get().filter { $0.card.setId == id } }
            )
        }
    }

    func testAMilestoneIsCelebratedOnceEvenAfterUndoAndRedo() async throws {
        let f = Fixture([])
        try await f.milestones.seed()

        f.copies.set([copy("001")])
        let first = try await f.milestones.celebrate(setId: "s", language: "en")
        XCTAssertEqual(first?.level, 25)
        let again = try await f.milestones.celebrate(setId: "s", language: "en")
        XCTAssertNil(again)

        f.copies.set([copy("001"), copy("002")])
        let half = try await f.milestones.celebrate(setId: "s", language: "en")
        XCTAssertEqual(half?.level, 50)
        // Undo the second card, then scan it again: the state is right, no second celebration.
        f.copies.set([copy("001")])
        let undone = try await f.milestones.celebrate(setId: "s", language: "en")
        XCTAssertNil(undone)
        f.copies.set([copy("001"), copy("002")])
        let redone = try await f.milestones.celebrate(setId: "s", language: "en")
        XCTAssertNil(redone)
    }

    func testAJumpCelebratesTheHighestAndMarksTheOnesItSkippedPerLanguage() async throws {
        let f = Fixture([])
        try await f.milestones.seed()
        f.copies.set(["001", "002", "003", "004"].map { copy($0) } + [copy("001", "de")])

        let complete = try await f.milestones.celebrate(setId: "s", language: "en")
        XCTAssertEqual(complete?.level, 100)
        XCTAssertEqual(complete?.complete, true)
        XCTAssertTrue(f.celebrated.get().contains(Milestones.key(setId: "s", language: "en", level: 25)))
        // German is its own collection of the set.
        let german = try await f.milestones.celebrate(setId: "s", language: "de")
        XCTAssertEqual(german?.level, 25)
    }

    func testProgressFromBeforeTheFeatureIsNotCelebrated() async throws {
        let f = Fixture([copy("001"), copy("002")])
        try await f.milestones.seed()
        let old = try await f.milestones.celebrate(setId: "s", language: "en")
        XCTAssertNil(old)

        f.copies.update { $0.append(copy("003")) }
        let next = try await f.milestones.celebrate(setId: "s", language: "en")
        XCTAssertEqual(next?.level, 75)
    }
}
