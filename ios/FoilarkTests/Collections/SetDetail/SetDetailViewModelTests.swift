// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// `SetDetailViewModel`: the slot grid and its filters, the languages, the value, the legend and the visit rules, the
/// wishlist marks and the milestone, over `MemorySetDetailSource`.
@MainActor
final class SetDetailViewModelTests: SetDetailTestCase {
    // MARK: The grid

    func testSetOpensWithCardImagesAndCanSwitchToNumbers() async throws {
        let rig = makeRig()
        XCTAssertEqual(rig.model.state.mode, .cards)
        try await loaded(rig)
        XCTAssertEqual(rig.model.state.mode, .cards)
        rig.model.setMode(.compact)
        XCTAssertEqual(rig.model.state.mode, .compact)
    }

    func testTheSetLoadsWithOneSlotPerNumberAndTheSecretRaresBeyondTheTotal() async throws {
        let rig = makeRig()
        XCTAssertTrue(rig.model.loading)
        try await loaded(rig)
        let detail = try XCTUnwrap(rig.model.detail)
        XCTAssertEqual(detail.set.name, "151")
        XCTAssertEqual(detail.languages, ["de", "en"])
        XCTAssertEqual(detail.slots.count, 207)
        XCTAssertEqual(Array(detail.slots.map(\.localId).prefix(3)), ["001", "002", "003"])
        XCTAssertEqual(detail.ownedNumbers, 7)
        XCTAssertEqual(detail.progress, SetProgress(base: 7, printedTotal: 165, secret: 0))
        XCTAssertEqual(detail.missing.total, 200)
    }

    func testOwnedSlotsAreSolidAndMissingOnesHollowInAnyLanguage() async throws {
        let rig = makeRig()
        try await loaded(rig)
        let slots = try XCTUnwrap(rig.model.detail).slots
        XCTAssertEqual(slots.filter(\.owned).map(\.localId), ["001", "003", "004", "006", "009", "025", "150"])
        // The first print of a number is the owned one's, else the first catalog print in a shown language.
        XCTAssertEqual(slots.first { $0.localId == "006" }?.card?.name, "Charizard")
        XCTAssertEqual(slots.first { $0.localId == "002" }?.card?.language, "en")
    }

    func testFiltersListTheSlotsTheGridShows() async throws {
        let rig = makeRig()
        try await loaded(rig)
        XCTAssertEqual(rig.model.shownSlots.count, 207)
        rig.model.setFilter(.owned)
        XCTAssertEqual(rig.model.shownSlots.map(\.localId), ["001", "003", "004", "006", "009", "025", "150"])
        rig.model.setFilter(.missing)
        XCTAssertEqual(rig.model.shownSlots.count, 200)
        XCTAssertFalse(rig.model.shownSlots.contains { $0.owned })
        rig.model.setFilter(.all)
        XCTAssertEqual(rig.model.shownSlots.count, 207)
    }

    func testAFilterWithNoSlotShowsNone() async throws {
        let library = SetDetailLibrary(sets: [SetDetailLibrary.set151], cards: (1...3).map { SetDetailLibrary.card($0) })
        let rig = makeRig(library: library)
        try await loaded(rig)
        rig.model.setFilter(.owned)
        XCTAssertTrue(rig.model.shownSlots.isEmpty)
        XCTAssertEqual(rig.model.value?.amountMinor, 0)
    }

    func testAnUnknownSetHasNoDetail() async throws {
        let rig = makeRig(library: SetDetailLibrary())
        try await loaded(rig)
        XCTAssertNil(rig.model.detail)
        XCTAssertNil(rig.model.value)
        XCTAssertNil(rig.model.share)
    }

    // MARK: Languages

    func testChoosingALanguageRebuildsTheGridForIt() async throws {
        let rig = makeRig()
        try await loaded(rig)
        rig.model.toggleLanguage("de")
        try await until("the German grid arrives") { rig.model.selectedLanguages == ["de"] }
        let detail = try XCTUnwrap(rig.model.detail)
        // The English copies fill nothing of a German-only grid, and the secret rares are not printed in German.
        XCTAssertEqual(detail.ownedNumbers, 0)
        XCTAssertEqual(detail.slots.count, 207)
        let secret = try XCTUnwrap(detail.slots.first { $0.localId == "166" })
        XCTAssertNil(secret.card)
        XCTAssertTrue(secret.otherLanguagesOnly)
        XCTAssertEqual(detail.slots.first { $0.localId == "001" }?.card?.language, "de")
        // The value counts the copies of the chosen languages only.
        XCTAssertEqual(rig.model.value?.amountMinor, 0)
        XCTAssertEqual(rig.model.value?.totalCopies, 0)
    }

    func testChoosingTheLanguageTwiceClearsItAndAllClearsEveryChoice() async throws {
        let rig = makeRig()
        try await loaded(rig)
        rig.model.toggleLanguage("en")
        try await until("English") { rig.model.selectedLanguages == ["en"] }
        rig.model.toggleLanguage("de")
        try await until("both") { rig.model.selectedLanguages == ["de", "en"] }
        rig.model.toggleLanguage("en")
        try await until("German") { rig.model.selectedLanguages == ["de"] }
        rig.model.toggleLanguage(nil)
        try await until("all") { rig.model.selectedLanguages.isEmpty }
        XCTAssertEqual(rig.model.detail?.ownedNumbers, 7)
    }

    func testTheRoutesLanguagesStartTheScreenFiltered() async throws {
        let rig = makeRig(languages: ["en"])
        try await loaded(rig)
        XCTAssertEqual(rig.model.selectedLanguages, ["en"])
        XCTAssertEqual(rig.model.detail?.ownedNumbers, 7)
        XCTAssertEqual(rig.model.state.selectedLanguages, ["en"])
    }

    func testALanguageTheSetLacksIsDroppedFromTheRoutesChoice() async throws {
        // An invisible filter would leave owned slots reading as missing, with no chip to clear it.
        let rig = makeRig(languages: ["fr", "en"])
        try await until("the choice is narrowed") { rig.model.selectedLanguages == ["en"] }
        XCTAssertEqual(rig.model.detail?.ownedNumbers, 7)
    }

    func testOnlyALanguageTheSetLacksFallsBackToAllLanguages() async throws {
        let rig = makeRig(languages: ["ja"])
        try await until("the choice is dropped") { rig.model.selectedLanguages.isEmpty && !rig.model.loading }
        try await until("all slots") { rig.model.detail?.ownedNumbers == 7 }
    }

    // MARK: Value

    func testTheValueIsTheOwnedCopiesInTheMainMarket() async throws {
        let rig = makeRig()
        try await loaded(rig)
        try await until("prices arrive") { rig.model.value?.amountMinor == 1725 }
        let value = try XCTUnwrap(rig.model.value)
        XCTAssertEqual(value.source, .tcgplayer)
        XCTAssertEqual(value.currency, "USD")
        XCTAssertEqual(value.pricedCopies, 7)
        XCTAssertEqual(value.unpricedCopies, 0)
        XCTAssertNil(rig.model.priceDate)
    }

    func testCopiesWithoutAPriceInTheMainMarketAreCountedApart() async throws {
        var library = SetDetailLibrary.preview151
        library.copies.append(SetDetailLibrary.copy(7))
        let rig = makeRig(library: library)
        try await loaded(rig)
        try await until("prices arrive") { rig.model.value?.pricedCopies == 7 }
        XCTAssertEqual(rig.model.value?.unpricedCopies, 1)
        XCTAssertEqual(rig.model.value?.totalCopies, 8)
    }

    func testAnotherMarketWithoutPricesValuesNothing() async throws {
        let settings = MemorySetDetailSettings(primaryPriceSource: .cardmarket)
        let rig = makeRig(settings: settings)
        try await loaded(rig)
        XCTAssertEqual(rig.model.primarySource, .cardmarket)
        XCTAssertEqual(rig.model.value?.currency, "EUR")
        XCTAssertEqual(rig.model.value?.amountMinor, 0)
        XCTAssertEqual(rig.model.value?.unpricedCopies, 7)
    }

    func testTheValueFollowsAChangeOfTheMainMarket() async throws {
        let settings = MemorySetDetailSettings(primaryPriceSource: .tcgplayer)
        let rig = makeRig(settings: settings)
        try await loaded(rig)
        try await until("prices arrive") { rig.model.value?.amountMinor == 1725 }
        settings.primaryPriceSource = .cardmarket
        XCTAssertEqual(rig.model.value?.amountMinor, 0)
        XCTAssertEqual(rig.model.state.source, .cardmarket)
    }

    func testThePriceDateIsTheOldestOfThePricesTheValueSums() async throws {
        var library = SetDetailLibrary.preview151
        let older = Instant(epochMilliseconds: 1_763_380_800_000)
        let newer = Instant(epochMilliseconds: 1_763_467_200_000)
        library.prices[SetDetailLibrary.price(1, cents: 150).cardId] = [SetDetailLibrary.price(1, cents: 150, date: newer)]
        library.prices[SetDetailLibrary.price(3, cents: 210).cardId] = [SetDetailLibrary.price(3, cents: 210, date: older)]
        let rig = makeRig(library: library)
        try await loaded(rig)
        try await until("the date arrives") { rig.model.priceDate != nil }
        XCTAssertEqual(rig.model.priceDate, older)
    }

    func testOwnPhotosFollowTheSettingAndTheStore() async throws {
        let settings = MemorySetDetailSettings(preferOwnPhotos: true)
        var library = SetDetailLibrary.preview151
        library.photos = ["copy-en-6"]
        let rig = makeRig(library: library, settings: settings)
        try await loaded(rig)
        try await until("photos arrive") { !rig.model.photos.copyUuids.isEmpty }
        XCTAssertEqual(rig.model.photos.firstOf(["copy-en-1", "copy-en-6"]), "copy-en-6")
        XCTAssertTrue(rig.model.photos.preferOwn)
    }

    // MARK: Legend and visits

    func testTheLegendShowsOnTheFirstVisitsAndCountsThem() async throws {
        let settings = MemorySetDetailSettings(setLegendVisits: 0)
        let rig = makeRig(settings: settings)
        // Right on the first frame, before anything runs.
        XCTAssertTrue(rig.model.legendShown)
        try await loaded(rig)
        XCTAssertEqual(settings.setLegendVisits, 1)
        XCTAssertTrue(rig.model.state.legendShown)
    }

    func testTheLegendStaysAwayAfterTheFirstVisitsAndIsNotCounted() async throws {
        let settings = MemorySetDetailSettings(setLegendVisits: SetLegend.firstVisits)
        let rig = makeRig(settings: settings)
        XCTAssertFalse(rig.model.legendShown)
        try await loaded(rig)
        XCTAssertEqual(settings.setLegendVisits, SetLegend.firstVisits)
        XCTAssertFalse(rig.model.legendShown)
    }

    func testTheInfoButtonTogglesTheLegend() async throws {
        let settings = MemorySetDetailSettings(setLegendVisits: SetLegend.firstVisits)
        let rig = makeRig(settings: settings)
        try await loaded(rig)
        rig.model.toggleLegend()
        XCTAssertTrue(rig.model.legendShown)
        rig.model.toggleLegend()
        XCTAssertFalse(rig.model.legendShown)
        XCTAssertEqual(settings.setLegendVisits, SetLegend.firstVisits)
    }

    func testAModelThatNeverRunsRecordsNothing() {
        // A SwiftUI view can build its model more than once; only the one that runs counts a visit.
        let settings = MemorySetDetailSettings(setLegendVisits: 0)
        _ = makeRig(settings: settings, run: false)
        _ = makeRig(settings: settings, run: false)
        XCTAssertEqual(settings.setLegendVisits, 0)
        XCTAssertNil(settings.setVisitedAt(SetDetailLibrary.setId))
    }

    func testAVisitIsRecordedOncePerScreen() async throws {
        let settings = MemorySetDetailSettings()
        let rig = makeRig(settings: settings, now: { 1_800_000_000_123 })
        try await loaded(rig)
        XCTAssertEqual(settings.setVisitedAt(SetDetailLibrary.setId), 1_800_000_000_123)
        XCTAssertNil(settings.setVisitedAt("another-set"))
    }

    // MARK: Pinning

    func testPinningTheSetFeaturesItOnCollections() async throws {
        let settings = MemorySetDetailSettings()
        let rig = makeRig(settings: settings)
        try await loaded(rig)
        XCTAssertFalse(rig.model.pinned)
        rig.model.togglePinned()
        XCTAssertEqual(settings.featuredSet, SetDetailLibrary.setId)
        XCTAssertTrue(rig.model.pinned)
        XCTAssertTrue(rig.model.state.pinned)
        rig.model.togglePinned()
        XCTAssertNil(settings.featuredSet)
        XCTAssertFalse(rig.model.pinned)
    }

    func testAnotherSetPinnedIsNotThisOne() async throws {
        let settings = MemorySetDetailSettings(featuredSet: "sv08")
        let rig = makeRig(settings: settings)
        try await loaded(rig)
        XCTAssertFalse(rig.model.pinned)
        rig.model.togglePinned()
        XCTAssertEqual(settings.featuredSet, SetDetailLibrary.setId)
    }

    // MARK: Slots

    func testAnOwnedSlotOpensItsCard() async throws {
        let rig = makeRig()
        try await loaded(rig)
        let slot = try XCTUnwrap(rig.model.detail?.slots.first { $0.localId == "006" })
        XCTAssertEqual(rig.model.tap(slot), CardKey(id: "sv03.5-006", language: "en"))
        XCTAssertNil(rig.model.selectedSlot)
    }

    func testAMissingSlotOpensTheBarInsteadOfAScreen() async throws {
        let rig = makeRig()
        try await loaded(rig)
        let slot = try XCTUnwrap(rig.model.detail?.slots.first { $0.localId == "002" })
        XCTAssertNil(rig.model.tap(slot))
        XCTAssertEqual(rig.model.selectedSlot?.localId, "002")
        rig.model.closeSelection()
        XCTAssertNil(rig.model.selectedSlot)
    }

    func testTappingAnotherMissingSlotMovesTheBar() async throws {
        let rig = makeRig()
        try await loaded(rig)
        let slots = try XCTUnwrap(rig.model.detail?.slots)
        _ = rig.model.tap(slots[1])
        _ = rig.model.tap(slots[4])
        XCTAssertEqual(rig.model.selectedSlot?.localId, "005")
    }

    func testAFilterThatHidesTheSelectedSlotClosesItsBarForGood() async throws {
        let rig = makeRig()
        try await loaded(rig)
        let slot = try XCTUnwrap(rig.model.detail?.slots.first { $0.localId == "002" })
        _ = rig.model.tap(slot)
        rig.model.setFilter(.owned)
        XCTAssertNil(rig.model.selectedSlot)
        // Showing the missing slots again does not bring the bar back.
        rig.model.setFilter(.all)
        XCTAssertNil(rig.model.selectedSlot)
    }

    func testAMissingSlotWhoseCardIsOnlyInAnotherLanguageHasNoCardToOpen() async throws {
        let rig = makeRig(languages: ["de"])
        try await loaded(rig)
        let secret = try XCTUnwrap(rig.model.detail?.slots.first { $0.localId == "170" })
        XCTAssertNil(rig.model.tap(secret))
        XCTAssertNil(rig.model.selectedSlot?.card)
        XCTAssertEqual(rig.model.selectedSlot?.otherLanguagesOnly, true)
    }

    // MARK: Wishlist

    func testOnlyWantedPrintsInTheShownLanguagesMarkSlots() async throws {
        var library = SetDetailLibrary.preview151
        library.wanted = [setDetailWanted(26), setDetailWanted(27, language: "de")]
        let rig = makeRig(library: library)
        try await loaded(rig)
        try await until("wishlist arrives") { rig.model.wantedNumbers == ["26", "27"] }
        rig.model.toggleLanguage("en")
        try await until("English") { rig.model.selectedLanguages == ["en"] }
        // An English want never marks a slot of a German-only image, and the other way round (#250).
        XCTAssertEqual(rig.model.wantedNumbers, ["26"])
        rig.model.toggleLanguage("en")
        rig.model.toggleLanguage("de")
        try await until("German") { rig.model.selectedLanguages == ["de"] }
        XCTAssertEqual(rig.model.wantedNumbers, ["27"])
    }

    func testAWantThatIsFoundNoLongerMarksItsSlot() async throws {
        var library = SetDetailLibrary.preview151
        var found = setDetailWanted(25)
        found.owned = 1
        library.wanted = [found, setDetailWanted(26)]
        let rig = makeRig(library: library)
        try await loaded(rig)
        try await until("wishlist arrives") { !rig.model.wantedNumbers.isEmpty }
        XCTAssertEqual(rig.model.wantedNumbers, ["26"])
    }

    func testAWantOfAnotherSetMarksNothing() {
        var other = setDetailWanted(26)
        other.set = CardSetEntity(id: "sv08", name: "Surging Sparks", series: "Scarlet & Violet", language: "en", printedTotal: 191, region: .international)
        XCTAssertEqual(SetDetailViewModel.wantedNumbers([other], setId: SetDetailLibrary.setId, languages: []), [])
    }

    func testTheWishlistIsKeyedByTheSlotsNumberSoPaddingNeverMatters() {
        let numbers = SetDetailViewModel.wantedNumbers([setDetailWanted(6)], setId: SetDetailLibrary.setId, languages: [])
        XCTAssertEqual(numbers, [slotNumberKey("006")])
        XCTAssertEqual(numbers, ["6"])
    }

    // MARK: Changes while the screen is open

    func testACopyAddedWhileTheScreenIsOpenFillsItsSlot() async throws {
        let rig = makeRig()
        try await loaded(rig)
        XCTAssertEqual(rig.model.detail?.ownedNumbers, 7)
        rig.source.update { $0.copies.append(SetDetailLibrary.copy(2)) }
        try await until("the slot fills") { rig.model.detail?.ownedNumbers == 8 }
        XCTAssertEqual(rig.model.detail?.progress.base, 8)
    }

    // MARK: Visits, new slots and milestones

    func testSlotsFilledSinceTheLastVisitPulse() async throws {
        var library = SetDetailLibrary.preview151
        library.copies.append(SetDetailLibrary.copy(2, createdAt: 1_800_000_000_500))
        library.copies.append(SetDetailLibrary.copy(7, createdAt: 1_799_999_999_000))
        let settings = MemorySetDetailSettings(visits: [SetDetailLibrary.setId: 1_800_000_000_000])
        let rig = makeRig(library: library, settings: settings, now: { 1_800_000_900_000 })
        try await loaded(rig)
        try await until("the new slots are known") { !rig.model.newSlots.isEmpty }
        XCTAssertEqual(rig.model.newSlots, ["2"])
        let slots = try XCTUnwrap(rig.model.detail?.slots)
        let filled = try XCTUnwrap(slots.first { $0.localId == "002" })
        let older = try XCTUnwrap(slots.first { $0.localId == "007" })
        XCTAssertTrue(rig.model.claimPulse(filled, reduceMotion: false))
        // Once, not again when it scrolls back into view (#169).
        XCTAssertFalse(rig.model.claimPulse(filled, reduceMotion: false))
        XCTAssertFalse(rig.model.claimPulse(older, reduceMotion: false))
        // This visit is now the last one.
        XCTAssertEqual(settings.setVisitedAt(SetDetailLibrary.setId), 1_800_000_900_000)
    }

    func testNothingPulsesWithReduceMotion() async throws {
        var library = SetDetailLibrary.preview151
        library.copies.append(SetDetailLibrary.copy(2, createdAt: 1_800_000_000_500))
        let settings = MemorySetDetailSettings(visits: [SetDetailLibrary.setId: 1_800_000_000_000])
        let rig = makeRig(library: library, settings: settings)
        try await loaded(rig)
        try await until("the new slots are known") { !rig.model.newSlots.isEmpty }
        let filled = try XCTUnwrap(rig.model.detail?.slots.first { $0.localId == "002" })
        XCTAssertFalse(rig.model.claimPulse(filled, reduceMotion: true))
    }

    func testTheFirstVisitHasNoNewSlots() async throws {
        let log = MilestoneLog()
        let rig = makeRig(celebrate: { setId, language, _ in
            log.record("\(setId)/\(language)")
            return nil
        })
        try await loaded(rig)
        try await until("the milestone check ran") { !log.asked.isEmpty }
        XCTAssertTrue(rig.model.newSlots.isEmpty)
    }

    func testTheMilestoneCheckAsksOncePerLanguageOfTheCopies() async throws {
        var library = SetDetailLibrary.preview151
        library.copies.append(SetDetailLibrary.copy(2, language: "de"))
        let log = MilestoneLog()
        let rig = makeRig(library: library, celebrate: { setId, language, copies in
            log.record("\(setId)/\(language)/\(copies.count)")
            return nil
        })
        try await loaded(rig)
        try await until("both languages are checked") { log.asked.count == 2 }
        XCTAssertEqual(log.asked, ["sv03.5/de/8", "sv03.5/en/8"])
        XCTAssertNil(rig.model.milestone)
    }

    func testTheHighestMilestoneIsShownOnceThenDismissed() async throws {
        var library = SetDetailLibrary.preview151
        library.copies.append(SetDetailLibrary.copy(2, language: "de"))
        let progress = SetProgress(base: 42, printedTotal: 165, secret: 0)
        let rig = makeRig(library: library, celebrate: { _, language, _ in
            Milestone(set: SetDetailLibrary.set151, language: language, level: language == "de" ? 50 : 25, progress: progress)
        })
        try await loaded(rig)
        try await until("the milestone arrives") { rig.model.milestone != nil }
        XCTAssertEqual(rig.model.milestone?.level, 50)
        XCTAssertEqual(rig.model.milestone?.language, "de")
        rig.model.dismissMilestone()
        XCTAssertNil(rig.model.milestone)
    }

    func testTheMilestoneIsCheckedOnlyOnceNotOnEveryChange() async throws {
        let log = MilestoneLog()
        let rig = makeRig(celebrate: { setId, language, _ in
            log.record("\(setId)/\(language)")
            return nil
        })
        try await loaded(rig)
        try await until("the milestone check ran") { !log.asked.isEmpty }
        rig.source.update { $0.copies.append(SetDetailLibrary.copy(2)) }
        try await until("the slot fills") { rig.model.detail?.ownedNumbers == 8 }
        XCTAssertEqual(log.asked, ["sv03.5/en"])
    }

    // MARK: Share

    func testTheShareEntryPointGetsTheSetAsShown() async throws {
        let rig = makeRig()
        try await loaded(rig)
        let all = try XCTUnwrap(rig.model.share)
        XCTAssertEqual(all.detail.set.id, SetDetailLibrary.setId)
        XCTAssertEqual(all.languageCodes, ["de", "en"])
        XCTAssertEqual(all.languages, "DE, EN")
        rig.model.toggleLanguage("en")
        try await until("English") { rig.model.selectedLanguages == ["en"] }
        let english = try XCTUnwrap(rig.model.share)
        XCTAssertEqual(english.languageCodes, ["en"])
        XCTAssertEqual(english.languages, "EN")
    }
}
