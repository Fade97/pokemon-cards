// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import XCTest

@testable import Foilark

/// `ContributionsViewModel` (Android `ui/contributions/ContributionScreens.kt`): the consent switch, the list of uploads
/// and withdrawing one or all.
@MainActor
final class ContributionsViewModelTests: XCTestCase {
    private func makeModel(
        records: (any ContributionRecords)? = PreviewContributionRecords(), settings: AppSettingsStore? = nil
    ) -> ContributionsViewModel {
        ContributionsViewModel(settings: settings ?? AppSettingsStore(defaults: freshDefaults()), records: records)
    }

    func testAcceptingTurnsContributingOnWithTheCurrentConsentVersion() {
        let settings = AppSettingsStore(defaults: freshDefaults())
        let model = makeModel(settings: settings)
        XCTAssertNil(settings.contributionConsent, "off by default")

        model.accept()

        XCTAssertEqual(settings.contributionConsent, "train-1")
    }

    func testTheListFollowsTheRecords() async {
        let model = makeModel()
        let task = Task { await model.run() }
        defer { task.cancel() }
        await waitUntil("the uploads") { model.items.count == 4 }
        XCTAssertEqual(model.items.map(\.id), [4, 3, 2, 1], "newest first, as the records emit them")
    }

    func testTheListIsEmptyWithoutTheService() async {
        let model = makeModel(records: nil)
        await model.run()
        XCTAssertTrue(model.items.isEmpty)
        model.withdraw(id: 1)
        model.withdrawAll()
    }

    func testWithdrawingOneMarksItBeingWithdrawn() async {
        let records = PreviewContributionRecords()
        let model = makeModel(records: records)
        let task = Task { await model.run() }
        defer { task.cancel() }
        await waitUntil("the uploads") { model.items.count == 4 }

        model.withdraw(id: 3)

        await waitUntil("the withdrawal") { model.items.first { $0.id == 3 }?.state == .withdrawing }
        XCTAssertEqual(model.items.first { $0.id == 4 }?.state, .queued)
        XCTAssertEqual(model.items.first { $0.id == 2 }?.state, .shared)
    }

    func testWithdrawingAllMarksEveryUpload() async {
        let model = makeModel()
        let task = Task { await model.run() }
        defer { task.cancel() }
        await waitUntil("the uploads") { model.items.count == 4 }

        model.withdrawAll()

        await waitUntil("all withdrawn") { model.items.allSatisfy { $0.state == .withdrawing } }
    }

    func testStates() {
        let sample = PreviewContributionRecords.sample
        XCTAssertEqual(sample.map(\.state), [.queued, .shared, .shared, .withdrawing])
    }

    // MARK: Row texts

    func testTitleNamesTheCardItsNumberAndLanguage() {
        let entry = PreviewContributionRecords.sample[1]
        let title = ContributionLabels.title(entry, languageName: { $0 == "en" ? "English" : $0 })
        XCTAssertEqual(title, "Pikachu · 025 · English")
    }

    /// Android: `item.cardName ?: c.cardId` when the catalog no longer has the card; its number is then missing too.
    func testTitleFallsBackToTheCardIdWhenTheCatalogLacksTheCard() {
        let entry = PreviewContributionRecords.sample[3]
        let title = ContributionLabels.title(entry, languageName: { _ in "English" })
        XCTAssertEqual(title, "base1-4 · English")
    }

    func testANotACardScanSaysSo() {
        let entry = PreviewContributionRecords.sample[2]
        XCTAssertEqual(ContributionLabels.title(entry), "Not a card")
    }

    func testStateTexts() {
        XCTAssertEqual(ContributionLabels.stateText(.queued), "waiting to upload")
        XCTAssertEqual(ContributionLabels.stateText(.shared), "shared")
        XCTAssertEqual(ContributionLabels.stateText(.withdrawing), "being withdrawn")
    }

    func testTheSubtitleHasTheDateAndTheState() {
        let entry = PreviewContributionRecords.sample[0]
        let subtitle = ContributionLabels.subtitle(
            entry, locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!
        )
        XCTAssertTrue(subtitle.hasSuffix(" · waiting to upload"), subtitle)
        XCTAssertTrue(subtitle.contains("12/12/26"), subtitle)
    }

    func testTheWithdrawLabelStartsWithTheVisibleWord() {
        XCTAssertEqual(ContributionLabels.withdrawLabel("Pikachu · 025"), "Withdraw Pikachu · 025")
    }
}
