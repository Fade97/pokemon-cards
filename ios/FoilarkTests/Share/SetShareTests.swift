// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of android `ui/collections/SetShareTest.kt`, plus the number toggle, caption, chip and file-name rules of
/// `SetShareViews.kt` and the `SetShareSource` mapping of `SetDetailScreen`.
final class SetShareTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!

    // MARK: SetShareTest.kt

    func testSlotMapListsEverySlotInPrintOrderWithSecretRaresAndWishlistMarks() {
        let data = SetShare.build(detail: ShareFixtures.detail(), languages: "EN", wantedKeys: ["2"], zone: utc)

        // Padded like the set grid (#221).
        XCTAssertEqual(data.slots.map(\.label), ["001", "002", "003", "004", "005", "006"])
        XCTAssertEqual(data.slots.map(\.owned), [true, false, true, false, false, false])
        XCTAssertEqual(data.slots.filter(\.secret).map(\.label), ["006"])
        XCTAssertEqual(data.slots.filter(\.wanted).map(\.label), ["002"])
        XCTAssertEqual(data.missing, SetMissing(base: 3, secret: 1))
        XCTAssertTrue(data.anyWanted)
    }

    func testChecklistNamesEachMissingCardAndStarsTheWantedOnes() {
        let data = SetShare.build(detail: ShareFixtures.detail(), languages: "EN", wantedKeys: ["2"], zone: utc)

        XCTAssertEqual(
            SetShare.checklistLines(data.missingLines),
            ["002/005 Card 002 ★", "004/005 Card 004", "005/005 Card 005", "006/005 Card 006"]
        )
    }

    func testAnOwnedWishlistPrintIsNotMarked() {
        let data = SetShare.build(detail: ShareFixtures.detail(), languages: nil, wantedKeys: ["1"], zone: utc)
        XCTAssertFalse(data.anyWanted)
        XCTAssertTrue(data.slots.allSatisfy { !$0.wanted })
    }

    func testSecretRaresStartTheirOwnRowsAfterAGap() {
        // 165 main + 42 secret in 12 columns: 14 rows, the gap, then 4 rows.
        XCTAssertEqual(SetShare.rows(count: 207, columns: 12, secret: 42), 14 + SetShare.secretGap + 4, accuracy: 0.001)
        // Without a main set the secret slots are just the grid.
        XCTAssertEqual(SetShare.rows(count: 42, columns: 12, secret: 42), 4, accuracy: 0.001)
        XCTAssertEqual(SetShare.rows(count: 207, columns: 12), 18, accuracy: 0.001)
    }

    func testGridColumnsGiveTheLargestSquaresThatFit() {
        // 165 slots on a 312 × 460 area: 11 columns of 28 px, 15 rows.
        XCTAssertEqual(SetShare.gridColumns(count: 165, width: 312, height: 460), 11)
        // A few slots get few, big cells.
        XCTAssertEqual(SetShare.gridColumns(count: 4, width: 312, height: 460), 2)
        XCTAssertEqual(SetShare.gridColumns(count: 0, width: 312, height: 460), 1)
    }

    func testCellsShrinkToTheRowHeightWhenTheGridIsTallerThanWide() {
        // Delta-Herrschaft: 103 + 38 = 141 slots. 10 columns need 15 rows; on a 312 × 400 area a row is 26.7 high,
        // less than the 31.2 column width, so every cell must use the row height or the last row is cut off.
        let columns = SetShare.gridColumns(count: 141, width: 312, height: 400)
        let cell = SetShare.cellSize(count: 141, columns: columns, width: 312, height: 400)
        let rows = (141 / Float(columns)).rounded(.up)
        XCTAssertLessThanOrEqual(cell * rows, 400.01)
        XCTAssertLessThanOrEqual(cell * Float(columns), 312.01)
        XCTAssertEqual(SetShare.cellSize(count: 165, columns: 11, width: 312, height: 460), 312 / 11, accuracy: 0.001)
    }

    func testACompleteSetIsDatedByItsLastFirstFilledBaseNumber() throws {
        func at(_ day: Int, _ localId: String) -> CopyWithCard {
            ShareFixtures.copy(localId, at: Instant.parse(String(format: "2026-11-%02dT10:00:00Z", day))!)
        }
        // 002 was owned on the 3rd and again on the 9th: it counts from the 3rd. 005 came last, on the 7th.
        // The secret rare 006 on the 12th doesn't move the date.
        let owned = [at(1, "001"), at(3, "002"), at(9, "002"), at(2, "003"), at(4, "004"), at(7, "005"), at(12, "006")]
        let complete = ShareFixtures.detail(copies: owned)

        XCTAssertEqual(
            SetShare.build(detail: complete, languages: "EN", wantedKeys: [], zone: utc).completedOn,
            LocalDate(year: 2026, month: 11, day: 7)
        )
        XCTAssertNil(SetShare.build(detail: ShareFixtures.detail(), languages: "EN", wantedKeys: [], zone: utc).completedOn)
    }

    func testASetCompleteOnlyInAnotherLanguageIsNoCertificate() {
        // Complete in English, only 001 in German: the German map has gaps, so it is no certificate (#221).
        let owned = ["001", "002", "003", "004", "005"].map { ShareFixtures.copy($0, language: "en") } + [ShareFixtures.copy("001", language: "de")]
        let german = ShareFixtures.detail(copies: owned, languages: ["de"], setLanguages: ["de", "en"])
        let english = ShareFixtures.detail(copies: owned, languages: ["en"], setLanguages: ["de", "en"])

        XCTAssertNil(SetShare.build(detail: german, languages: "DE", wantedKeys: [], zone: utc).completedOn)
        XCTAssertNotNil(SetShare.build(detail: english, languages: "EN", wantedKeys: [], zone: utc).completedOn)
    }

    // MARK: The set screen's state → share data (SetDetailScreen.kt)

    func testLanguagesLabelNamesTheChosenLanguagesElseAllOfThem() {
        XCTAssertEqual(SetShare.languagesLabel(setLanguages: ["de", "en"], selected: ["en"]), "EN")
        XCTAssertEqual(SetShare.languagesLabel(setLanguages: ["de", "en"], selected: ["en", "de"]), "DE, EN")
        XCTAssertEqual(SetShare.languagesLabel(setLanguages: ["de", "en"], selected: []), "DE, EN")
        XCTAssertNil(SetShare.languagesLabel(setLanguages: [], selected: []))
    }

    func testOnlyWantsInTheShownLanguagesMarkASlot() {
        func wanted(_ localId: String, _ language: String, found: Bool = false, set: String = "s") -> WantedWithCard {
            WantedWithCard(
                wanted: WantedCardEntity(cardId: "s-\(localId)", cardLanguage: language, createdAt: .epoch),
                card: ShareFixtures.card(localId, language: language),
                set: set == "s" ? ShareFixtures.set : CardSetEntity(id: set, name: "Other", series: "", language: "en", printedTotal: 5, region: .international),
                owned: found ? 1 : 0
            )
        }
        let detail = ShareFixtures.detail(setLanguages: ["de", "en"])
        let wishlist = [wanted("002", "en"), wanted("004", "de"), wanted("005", "en", found: true), wanted("004", "en", set: "other")]

        // English only: the German want of 004 does not mark it, nor does a found or another set's one (#250).
        let english = SetShare.build(detail: detail, selected: ["en"], wishlist: wishlist, zone: utc)
        XCTAssertEqual(english.slots.filter(\.wanted).map(\.label), ["002"])
        XCTAssertEqual(english.languages, "EN")
        XCTAssertEqual(english.languageCodes, ["en"])
        // No narrowing: every language counts, and the map covers all the set's languages.
        let all = SetShare.build(detail: detail, selected: [], wishlist: wishlist, zone: utc)
        XCTAssertEqual(all.slots.filter(\.wanted).map(\.label), ["002", "004"])
        XCTAssertEqual(all.languages, "DE, EN")
        XCTAssertEqual(all.languageCodes, ["de", "en"])
        XCTAssertTrue(all.multilingual)
    }

    // MARK: Numbers toggle

    func testTheSlotMapListsTheShorterNonEmptyListOfNumbers() {
        // 2 owned, 4 missing: owned is shorter.
        let partial = SetShare.build(detail: ShareFixtures.detail(), languages: nil, wantedKeys: [], zone: utc)
        XCTAssertTrue(SetShare.listsOwned(partial, tab: .map))
        // The missing list always lists missing ones.
        XCTAssertFalse(SetShare.listsOwned(partial, tab: .missing))
        // Nothing owned: never an empty "Owned (0)".
        let none = SetShare.build(detail: ShareFixtures.detail(copies: []), languages: nil, wantedKeys: [], zone: utc)
        XCTAssertFalse(SetShare.listsOwned(none, tab: .map))
        // More owned than missing, or all owned: the missing list when there are some, owned when none.
        XCTAssertFalse(SetShare.listsOwned(ShareFixtures.data(total: 10, secret: 0, ownedEvery: 1).with(missingCount: 2), tab: .map))
        XCTAssertTrue(SetShare.listsOwned(ShareFixtures.certificate, tab: .map))
    }

    func testTheNumbersToggleNeedsNumbers() {
        XCTAssertTrue(SetShare.hasNumbers(ShareFixtures.partial, tab: .map))
        XCTAssertTrue(SetShare.hasNumbers(ShareFixtures.partial, tab: .missing))
        XCTAssertFalse(SetShare.hasNumbers(ShareFixtures.certificate, tab: .missing))
    }

    func testNumbersCarryTheStarOnlyWhenWanted() {
        let data = SetShare.build(detail: ShareFixtures.detail(), languages: nil, wantedKeys: ["2"], zone: utc)
        XCTAssertEqual(SetShare.missingNumbers(data), ["002 ★", "004", "005", "006"])
        XCTAssertEqual(SetShare.ownedNumbers(data), ["001", "003"])
        XCTAssertEqual(SetShare.wantedNumbers(data), ["002"])
    }

    // MARK: Caption

    func testCaptionSaysWhatTheImageHolds() {
        // The slot map: numbers only; with more than one language, the language rule.
        XCTAssertEqual(SetShare.caption(ShareFixtures.partial, tab: .map, fitted: -1), .mapNoArt)
        XCTAssertEqual(SetShare.caption(ShareFixtures.multilingual, tab: .map, fitted: -1), .mapLanguages)
        // Few missing cards: names and numbers.
        XCTAssertEqual(SetShare.caption(ShareFixtures.missingFew, tab: .missing, fitted: -1), .noArt)
        // Many: numbers only, and when not all fit, how many it shows.
        XCTAssertEqual(SetShare.caption(ShareFixtures.missingMany, tab: .missing, fitted: -1), .mapNoArt)
        XCTAssertEqual(SetShare.caption(ShareFixtures.missingMany, tab: .missing, fitted: 90), .cutNote(90))
        XCTAssertEqual(SetShare.caption(ShareFixtures.missingMany, tab: .missing, fitted: ShareFixtures.missingMany.missingLines.count), .mapNoArt)
    }

    // MARK: File names

    func testTheFileNameKeepsOnlyLettersAndDigitsOfTheSetName() {
        let data = SetShareData(
            setName: "Scarlet & Violet—151: Ünïcode", languages: nil, progress: SetProgress(base: 0, printedTotal: 1, secret: 0),
            missing: SetMissing(base: 1, secret: 0), slots: [], missingLines: []
        )
        XCTAssertEqual(SetShare.fileName(data, tab: .map), "foilark-slots-scarletviolet151ünïcode")
        XCTAssertEqual(SetShare.fileName(data, tab: .missing), "foilark-missing-scarletviolet151ünïcode")
    }

    // MARK: Number chips (FittedChips)

    func testChipsWrapWhereTheNextOneWouldPassTheWidth() {
        let sizes = [CGSize](repeating: CGSize(width: 40, height: 18), count: 5)
        // 312 wide, 4 gap: 7 chips of 40 fit a row (7 × 40 + 6 × 4 = 304); here 5, so one row.
        let one = MissingChips.place(sizes: sizes, width: 312, gap: 4)
        XCTAssertEqual(one.positions.map(\.y), [0, 0, 0, 0, 0])
        XCTAssertEqual(one.positions.map(\.x), [0, 44, 88, 132, 176])
        XCTAssertEqual(one.bottoms, [18, 18, 18, 18, 18])
        // 100 wide: two chips per row (40 + 4 + 40 = 84, a third would need 128).
        let wrapped = MissingChips.place(sizes: sizes, width: 100, gap: 4)
        XCTAssertEqual(wrapped.positions.map(\.y), [0, 0, 22, 22, 44])
        XCTAssertEqual(wrapped.bottoms, [18, 18, 40, 40, 62])
    }

    func testAllChipsStayWhenTheyFitAndLeaveRoomForTheMoreLineWhenNot() {
        let bottoms: [CGFloat] = [18, 18, 40, 40, 62]
        // All five fit in 62.
        XCTAssertEqual(MissingChips.shown(bottoms: bottoms, total: 5, maxHeight: 62, moreHeight: 20), 5)
        // Out of room for the "+ more" line under the last row: the last row goes (two chips).
        XCTAssertEqual(MissingChips.shown(bottoms: bottoms, total: 5, maxHeight: 61, moreHeight: 20), 4)
        XCTAssertEqual(MissingChips.shown(bottoms: bottoms, total: 5, maxHeight: 60, moreHeight: 20), 4)
        // More missing cards than chips drawn: the line is always needed, so 5 of 9 need 62 + 20.
        XCTAssertEqual(MissingChips.shown(bottoms: bottoms, total: 9, maxHeight: 70, moreHeight: 20), 4)
        XCTAssertEqual(MissingChips.shown(bottoms: bottoms, total: 9, maxHeight: 82, moreHeight: 20), 5)
        // Nothing fits: no chips, just the line.
        XCTAssertEqual(MissingChips.shown(bottoms: bottoms, total: 5, maxHeight: 10, moreHeight: 20), 0)
    }
}

private extension SetShareData {
    /// The same data with `missingLines` cut to `missingCount` lines (a set with a couple of numbers missing).
    func with(missingCount: Int) -> SetShareData {
        var copy = self
        copy.slots = slots.enumerated().map { index, slot in
            var slot = slot
            slot.owned = index >= missingCount
            return slot
        }
        copy.missingLines = Array(
            (0..<missingCount).map { MissingLine(number: "00\($0 + 1)/010", name: nil, wanted: false) }
        )
        return copy
    }
}
