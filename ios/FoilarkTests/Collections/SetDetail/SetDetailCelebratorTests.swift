// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// `SetDetailCelebrator`: Android `SetMilestones` (#169) on the settings the screen has. FoilarkCore's own tests cover
/// the actor; these cover the main-actor twin the set screen uses.
@MainActor
final class SetDetailCelebratorTests: XCTestCase {
    private func copies(_ count: Int, language: String = "en") -> [CopyWithCard] {
        (1...count).map { SetDetailLibrary.copy($0, language: language) }
    }

    private func celebrator(
        _ settings: MemorySetDetailSettings, all: [CopyWithCard] = []
    ) -> SetDetailCelebrator {
        SetDetailCelebrator(settings: settings, allCopies: { all })
    }

    func testAMilestoneIsCelebratedOnceAndMarked() async {
        let settings = MemorySetDetailSettings()
        let target = celebrator(settings)
        let owned = copies(42) // 42 of 165 is past 25 %
        let reached = await target.celebrate(setId: "sv03.5", language: "en", copiesInSet: owned)
        XCTAssertEqual(reached?.level, 25)
        XCTAssertEqual(reached?.language, "en")
        XCTAssertEqual(reached?.set.id, "sv03.5")
        XCTAssertEqual(reached?.progress, SetProgress(base: 42, printedTotal: 165, secret: 0))
        XCTAssertEqual(settings.celebratedMilestones, ["sv03.5|en|25"])
        let again = await target.celebrate(setId: "sv03.5", language: "en", copiesInSet: owned)
        XCTAssertNil(again)
    }

    func testTheHighestNewMilestoneWinsAndTheSkippedOnesAreMarkedToo() async {
        let settings = MemorySetDetailSettings()
        let reached = await celebrator(settings).celebrate(setId: "sv03.5", language: "en", copiesInSet: copies(83))
        XCTAssertEqual(reached?.level, 50)
        XCTAssertEqual(settings.celebratedMilestones, ["sv03.5|en|25", "sv03.5|en|50"])
    }

    func testASetBelowTheFirstMilestoneCelebratesNothing() async {
        let settings = MemorySetDetailSettings()
        let reached = await celebrator(settings).celebrate(setId: "sv03.5", language: "en", copiesInSet: copies(7))
        XCTAssertNil(reached)
        XCTAssertTrue(settings.celebratedMilestones.isEmpty)
    }

    func testOnlyTheCopiesOfTheAskedLanguageCount() async {
        let settings = MemorySetDetailSettings()
        let mixed = copies(30, language: "en") + copies(30, language: "de")
        let english = await celebrator(settings).celebrate(setId: "sv03.5", language: "en", copiesInSet: mixed)
        XCTAssertNil(english)
        let none = await celebrator(settings).celebrate(setId: "sv03.5", language: "fr", copiesInSet: mixed)
        XCTAssertNil(none)
    }

    func testSecretRaresNeverPushASetOverAMilestone() async {
        let settings = MemorySetDetailSettings()
        let secret = (166...207).map { SetDetailLibrary.copy($0) }
        let reached = await celebrator(settings).celebrate(setId: "sv03.5", language: "en", copiesInSet: secret)
        XCTAssertNil(reached)
    }

    func testTheFirstUseMarksWhatWasAlreadyReachedAsCelebrated() async {
        // People who owned cards before the milestones shipped get no burst of old celebrations.
        let settings = MemorySetDetailSettings(milestonesSeeded: false)
        let owned = copies(83)
        let reached = await celebrator(settings, all: owned).celebrate(setId: "sv03.5", language: "en", copiesInSet: owned)
        XCTAssertNil(reached)
        XCTAssertTrue(settings.milestonesSeeded)
        XCTAssertEqual(settings.celebratedMilestones, ["sv03.5|en|25", "sv03.5|en|50"])
    }

    func testAMilestoneReachedAfterSeedingIsCelebrated() async {
        let settings = MemorySetDetailSettings(milestonesSeeded: false)
        let target = celebrator(settings, all: copies(42))
        let before = await target.celebrate(setId: "sv03.5", language: "en", copiesInSet: copies(42))
        XCTAssertNil(before)
        XCTAssertEqual(settings.celebratedMilestones, ["sv03.5|en|25"])
        let after = await target.celebrate(setId: "sv03.5", language: "en", copiesInSet: copies(83))
        XCTAssertEqual(after?.level, 50)
    }

    func testAMilestoneIsKeptPerSetAndLanguage() async {
        let settings = MemorySetDetailSettings()
        let target = celebrator(settings)
        _ = await target.celebrate(setId: "sv03.5", language: "en", copiesInSet: copies(42))
        let german = await target.celebrate(setId: "sv03.5", language: "de", copiesInSet: copies(42, language: "de"))
        XCTAssertEqual(german?.level, 25)
        XCTAssertEqual(settings.celebratedMilestones, ["sv03.5|de|25", "sv03.5|en|25"])
    }
}
