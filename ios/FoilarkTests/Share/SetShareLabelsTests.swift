// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The texts of the share sheet and images: the English strings are Android's (`strings.xml`), built the way
/// `SetShareViews.kt` builds them.
final class SetShareLabelsTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let english = Locale(identifier: "en_US")

    /// 001 and 003 owned of 5; 002 wanted; 004, 005 and the secret rare 006 missing.
    private func partial(languages: String? = "EN", codes: [String] = []) -> SetShareData {
        var data = SetShare.build(detail: ShareFixtures.detail(), languages: languages, wantedKeys: ["2"], zone: utc, languageCodes: codes)
        data.languageCodes = codes
        return data
    }

    func testProgressIsTheBaseCountWithTheSecretRaresApart() {
        // The secret count shows even at 0, so a map that runs past the total adds up (#218).
        XCTAssertEqual(SetShareLabels.progressText(partial()), "2/5 · Secret rares 0/1")
        // The catalog does not know the secret total: "· 3 secret rares".
        var unknown = ShareFixtures.data(total: 10, secret: 3, ownedEvery: 2, secretOwned: 3)
        unknown.missing = SetMissing(base: 5, secret: 0)
        XCTAssertEqual(SetShareLabels.progressText(unknown), "5/10 · 3 secret rares")
        XCTAssertEqual(SetShareLabels.progressText(ShareFixtures.data(total: 10, secret: 0, ownedEvery: 2)), "5/10")
    }

    func testNamesCarryTheirLanguages() {
        XCTAssertEqual(SetShareLabels.scopedName(partial()), "151 (EN)")
        XCTAssertEqual(SetShareLabels.scopedName(partial(languages: nil)), "151")
        XCTAssertEqual(SetShareLabels.spokenName(partial(), locale: english), "151 (EN)")
        XCTAssertEqual(SetShareLabels.spokenName(partial(languages: "DE, EN", codes: ["de", "en"]), locale: english), "151, German and English")
        XCTAssertEqual(SetShareLabels.spokenLanguages(partial(codes: ["de", "en", "fr"]), locale: english), "German, English and French")
    }

    func testTheChecklistListsEveryMissingCardTheStarAndTheSource() {
        XCTAssertEqual(
            SetShareLabels.checklistText(partial()),
            """
            151 (EN): 4 cards missing
            002/005 Card 002 ★
            004/005 Card 004
            005/005 Card 005
            006/005 Card 006
            ★ wanted most
            From my Foilark collection
            """
        )
        // No wishlist numbers: no legend of the star; a single card: the singular.
        var single = SetShare.build(detail: ShareFixtures.detail(copies: ["001", "002", "003", "004", "006"].map { ShareFixtures.copy($0) }), languages: nil, wantedKeys: [], zone: utc)
        single.languages = nil
        XCTAssertEqual(
            SetShareLabels.checklistText(single),
            "151: 1 card missing\n005/005 Card 005\nFrom my Foilark collection"
        )
    }

    func testTheDateIsThePlainMediumDateOfTheDay() {
        let day = LocalDate(year: 2026, month: 11, day: 7)!
        XCTAssertEqual(SetShareLabels.formatDate(day, locale: english), "Nov 7, 2026")
        XCTAssertEqual(SetShareLabels.formatDate(day, locale: Locale(identifier: "de_DE")), "07.11.2026")
        // Whatever zone the phone is in, the day stays the day.
        XCTAssertEqual(SetShareLabels.formatDate(LocalDate(year: 2026, month: 1, day: 1)!, locale: english), "Jan 1, 2026")
    }

    func testTheOverlineSaysWhatTheMapIs() {
        XCTAssertEqual(SetShareLabels.mapOverline(ShareFixtures.partial), "My set")
        XCTAssertEqual(SetShareLabels.mapOverline(ShareFixtures.certificate), "Set complete")
        // Secret rares still open: only the main set is complete (#250).
        XCTAssertEqual(SetShareLabels.mapOverline(ShareFixtures.data(total: 10, secret: 5, ownedEvery: 1, completedOn: LocalDate(year: 2026, month: 11, day: 7))), "Main set complete")
        XCTAssertEqual(SetShareLabels.completedOn(ShareFixtures.certificate, date: LocalDate(year: 2026, month: 11, day: 7)!, locale: english), "Completed Nov 7, 2026")
        XCTAssertEqual(SetShareLabels.completedOn(ShareFixtures.mainComplete, date: LocalDate(year: 2026, month: 11, day: 7)!, locale: english), "Main set completed Nov 7, 2026")
    }

    func testVoiceOverGetsCountsInWordsNotTheImage() {
        XCTAssertEqual(
            SetShareLabels.mapDescription(partial(), locale: english),
            "Slot map of 151 (EN): 2 of 5 main-set cards owned, 0 of 1 secret rares owned"
        )
        XCTAssertEqual(SetShareLabels.missingDescription(partial()), "Missing list of 151 (EN): 4 cards missing")
        // Several languages: the language rule ends the description.
        XCTAssertEqual(
            SetShareLabels.mapDescription(partial(languages: "DE, EN", codes: ["de", "en"]), locale: english),
            "Slot map of 151, German and English: 2 of 5 main-set cards owned, 0 of 1 secret rares owned. A copy in any of these languages fills a square."
        )
        // A certificate says its date.
        let done = ShareFixtures.data(name: "151", total: 10, secret: 0, ownedEvery: 1, completedOn: LocalDate(year: 2026, month: 11, day: 7))
        XCTAssertEqual(
            SetShareLabels.mapDescription(done, locale: english),
            "Slot map of 151, English: 10 of 10 main-set cards owned, Completed Nov 7, 2026"
        )
    }

    func testTheCaptionAndTheToggleName_whatTheyDo() {
        XCTAssertEqual(SetShareLabels.caption(.mapNoArt, data: partial()), "Numbers only, no card pictures.")
        XCTAssertEqual(SetShareLabels.caption(.noArt, data: partial()), "Numbers and names only, no card pictures.")
        XCTAssertEqual(SetShareLabels.caption(.cutNote(90), data: partial()), "Numbers only, the first 90. Share as text for the full list.")
        XCTAssertEqual(
            SetShareLabels.caption(.mapLanguages, data: partial(languages: "DE, EN", codes: ["de", "en"])),
            "German and English: a copy in any of these languages fills a square. Numbers only, no card pictures."
        )
        XCTAssertEqual(SetShareLabels.numbersToggle(ownedList: true, shown: false), "Show owned numbers")
        XCTAssertEqual(SetShareLabels.numbersToggle(ownedList: true, shown: true), "Hide owned numbers")
        XCTAssertEqual(SetShareLabels.numbersToggle(ownedList: false, shown: false), "Show missing numbers")
        XCTAssertEqual(SetShareLabels.numbersToggle(ownedList: false, shown: true), "Hide missing numbers")
    }
}
