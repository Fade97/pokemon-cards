// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The non-UI parts of the set detail screen: Android `SetFilterRowTest` (#165) and the rules the screen draws from
/// (secret numbers, the header's texts).
final class SetDetailRulesTests: XCTestCase {
    // A 3-card base set (1–3, slot 2 missing) plus secret rares 4 (owned) and 5 (missing); filters treat them alike.
    private let slots = [
        setDetailSlot("1", owned: true), setDetailSlot("2", owned: false), setDetailSlot("3", owned: true),
        setDetailSlot("4", owned: true), setDetailSlot("5", owned: false),
    ]

    func testFiltersKeepPrintOrderAndIncludeSecretRares() {
        XCTAssertEqual(slots.filteredBy(.all), slots)
        XCTAssertEqual(slots.filteredBy(.owned).map(\.localId), ["1", "3", "4"])
        XCTAssertEqual(slots.filteredBy(.missing).map(\.localId), ["2", "5"])
    }

    func testLanguageChipNamesTheChosenLanguagesInTheSetsOrder() {
        let languages = ["de", "en", "fr"]
        XCTAssertNil(languageChipLabel(languages: languages, selected: []))
        XCTAssertEqual(languageChipLabel(languages: languages, selected: ["en"]), "EN")
        XCTAssertEqual(languageChipLabel(languages: languages, selected: ["fr", "de"]), "DE, FR")
    }

    func testLanguageChipIgnoresAChoiceTheSetLacks() {
        XCTAssertNil(languageChipLabel(languages: ["de", "en"], selected: ["ja"]))
    }

    func testLegendShowsOnTheFirstVisitsOnly() {
        XCTAssertTrue(SetLegend.showsOnVisit(pastVisits: 0))
        XCTAssertTrue(SetLegend.showsOnVisit(pastVisits: SetLegend.firstVisits - 1))
        XCTAssertFalse(SetLegend.showsOnVisit(pastVisits: SetLegend.firstVisits))
        XCTAssertFalse(SetLegend.showsOnVisit(pastVisits: 42))
    }

    func testAVisitCountsOnlyWhileTheLegendStillShowsOnItsOwn() {
        var recorded = 0
        XCTAssertTrue(SetLegend.visit(pastVisits: 0) { recorded += 1 })
        XCTAssertTrue(SetLegend.visit(pastVisits: SetLegend.firstVisits - 1) { recorded += 1 })
        XCTAssertEqual(recorded, 2)
        // From then on the info button shows it; visits are no longer written.
        XCTAssertFalse(SetLegend.visit(pastVisits: SetLegend.firstVisits) { recorded += 1 })
        XCTAssertFalse(SetLegend.visit(pastVisits: 99) { recorded += 1 })
        XCTAssertEqual(recorded, 2)
    }

    func testTheLegendRuleUsesTheSettingsKey() {
        // The visit count is the same `set_legend_visits` the Android app stores.
        XCTAssertEqual(SettingsKeys.setLegendVisits.name, "set_legend_visits")
        XCTAssertEqual(SettingsKeys.setVisitedAt("sv03.5").name, "set_visit_sv03.5")
    }

    // MARK: Secret numbers

    func testANumberPastThePrintedTotalIsASecretRare() {
        XCTAssertFalse(isSecretNumber("1", printedTotal: 165))
        XCTAssertFalse(isSecretNumber("006", printedTotal: 165))
        XCTAssertFalse(isSecretNumber("165", printedTotal: 165))
        XCTAssertTrue(isSecretNumber("166", printedTotal: 165))
        XCTAssertTrue(isSecretNumber("207", printedTotal: 165))
    }

    func testALetteredNumberIsASecretRare() {
        XCTAssertTrue(isSecretNumber("TG05", printedTotal: 165))
        XCTAssertTrue(isSecretNumber("SWSH001", printedTotal: 165))
    }

    func testASetWithoutAPrintedTotalHasNoSecretRares() {
        XCTAssertFalse(isSecretNumber("166", printedTotal: 0))
        XCTAssertFalse(isSecretNumber("TG05", printedTotal: 0))
    }

    func testZeroIsNotABaseNumber() {
        XCTAssertTrue(isSecretNumber("0", printedTotal: 165))
        XCTAssertTrue(isSecretNumber("000", printedTotal: 165))
    }

    // MARK: Header texts

    func testTheSecretRaresOfTheSampleSetAreCountedApart() {
        let detail = SetDetail(
            set: SetDetailLibrary.set151,
            catalogCards: SetDetailLibrary.preview151.cards.filter { $0.language == "en" },
            copies: SetDetailLibrary.preview151.copies,
            languages: nil
        )
        XCTAssertEqual(detail.slots.count, 207)
        XCTAssertEqual(SetDetailLabels.secretTotal(detail), 42)
        XCTAssertEqual(detail.progress, SetProgress(base: 7, printedTotal: 165, secret: 0))
        XCTAssertEqual(detail.missing, SetMissing(base: 158, secret: 42))
    }

    func testTheSpokenCountNamesTheSecretRaresWhenTheSetHasThem() {
        let progress = SetProgress(base: 160, printedTotal: 165, secret: 3)
        XCTAssertEqual(
            SetDetailLabels.progressDescription(progress, secretTotal: 42),
            "160 of 165 collected, 3 of 42 secret rares collected"
        )
        // Without a catalog count of them, owned ones beyond the total are "plus N secret cards".
        XCTAssertEqual(
            SetDetailLabels.progressDescription(progress, secretTotal: 0),
            "160 of 165 collected, plus 3 secret cards"
        )
        XCTAssertEqual(
            SetDetailLabels.progressDescription(SetProgress(base: 1, printedTotal: 165, secret: 1), secretTotal: 0),
            "1 of 165 collected, plus 1 secret card"
        )
        XCTAssertEqual(
            SetDetailLabels.progressDescription(SetProgress(base: 7, printedTotal: 165, secret: 0), secretTotal: 0),
            "7 of 165 collected"
        )
    }

    func testTheLineUnderTheCount() {
        XCTAssertEqual(
            SetDetailLabels.secretLine(SetProgress(base: 7, printedTotal: 165, secret: 0), secretTotal: 42),
            "Main set\nSecret\u{00A0}rares\u{00A0}0/42"
        )
        XCTAssertEqual(SetDetailLabels.secretLine(SetProgress(base: 7, printedTotal: 165, secret: 12), secretTotal: 0), "+12 secret")
        XCTAssertNil(SetDetailLabels.secretLine(SetProgress(base: 7, printedTotal: 165, secret: 0), secretTotal: 0))
    }

    func testTheLanguageLine() {
        XCTAssertEqual(SetDetailLabels.languageLabel(setLanguages: ["de", "en"], selected: []), "All languages")
        XCTAssertEqual(SetDetailLabels.languageLabel(setLanguages: ["en"], selected: []), "English cards")
        XCTAssertEqual(SetDetailLabels.languageLabel(setLanguages: ["de", "en", "fr"], selected: ["fr", "de"]), "German and French cards")
        XCTAssertEqual(SetDetailLabels.languageLabel(setLanguages: ["de", "en"], selected: ["en"]), "English cards")
    }

    func testTheValueBasisNamesTheMarket() {
        XCTAssertEqual(SetDetailLabels.valueBasisName(.cardmarket), "Cardmarket trend, all languages")
        XCTAssertEqual(SetDetailLabels.valueBasisName(.tcgplayer), "TCGplayer")
        XCTAssertEqual(SetDetailLabels.marketName(.cardmarket), "Cardmarket")
    }

    func testTheValueDateIsOldestOnceMoreThanOneCopyIsPriced() {
        let day = Instant(epochMilliseconds: 1_763_380_800_000) // 2025-11-17 12:00 UTC
        let utc = TimeZone(identifier: "UTC")!
        let plain = SetDetailLabels.shortDate(day, locale: Locale(identifier: "en_US"), timeZone: utc)
        XCTAssertEqual(plain, "Nov\u{00A0}17,\u{00A0}2025")
        XCTAssertNil(SetDetailLabels.valueDate(nil, pricedCopies: 3))
    }

    func testTheCoverageReadsInTheSingularForOneCopy() {
        XCTAssertEqual(SetDetailLabels.coverage(priced: 1, total: 1), "1 of 1 copy priced")
        XCTAssertEqual(SetDetailLabels.coverage(priced: 6, total: 12), "6 of 12 copies priced")
    }

    func testTheSlotIsDescribedForVoiceOver() {
        let owned = SetDetailLibrary.copy(6)
        let slot = SetSlot(localId: "006", card: owned.card, owned: true, copies: 1)
        XCTAssertEqual(SetDetailLabels.slotDescription(slot, printedTotal: 165), "006 Charizard, owned")
        let missing = SetSlot(localId: "7", card: nil, owned: false, copies: 0)
        XCTAssertEqual(SetDetailLabels.slotDescription(missing, printedTotal: 165), "007, missing")
    }

    func testWhyASlotIsMissing() {
        XCTAssertEqual(
            SetDetailLabels.missingReason(SetSlot(localId: "7", card: SetDetailLibrary.card(7), owned: false, copies: 0)), "Missing"
        )
        XCTAssertEqual(
            SetDetailLabels.missingReason(SetSlot(localId: "7", card: nil, owned: false, copies: 0)),
            "Not in your installed cards yet"
        )
        XCTAssertEqual(
            SetDetailLabels.missingReason(SetSlot(localId: "7", card: nil, owned: false, copies: 0, otherLanguagesOnly: true)),
            "Not printed in the chosen languages"
        )
    }

    func testTheMilestoneHeadline() {
        let progress = SetProgress(base: 83, printedTotal: 165, secret: 0)
        XCTAssertEqual(
            SetDetailLabels.milestoneTitle(Milestone(set: SetDetailLibrary.set151, language: "en", level: 50, progress: progress)),
            "50 % of 151 (EN)"
        )
        XCTAssertEqual(
            SetDetailLabels.milestoneTitle(Milestone(set: SetDetailLibrary.set151, language: "de", level: 100, progress: progress)),
            "151 (DE) complete"
        )
    }

    func testTheMarksOnTheBarAreTheStepsBelowComplete() {
        XCTAssertEqual(setDetailMilestoneMarks, [0.25, 0.5, 0.75])
    }
}
