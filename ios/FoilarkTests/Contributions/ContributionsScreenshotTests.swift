// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import XCTest

@testable import Foilark

/// Renders the consent screen and "My contributions". Compare with the two right-hand screens of
/// `design/screenshots/pearl-101/light-3-settings-tabs.png`.
@MainActor
final class ContributionsScreenshotTests: XCTestCase {
    private func loadedModel(records: any ContributionRecords, count: Int) async -> ContributionsViewModel {
        let model = ContributionsViewModel(settings: AppSettingsStore(defaults: freshDefaults()), records: records)
        let task = Task { await model.run() }
        // The records emit once; with none there is nothing to wait for.
        if count > 0 { await waitUntil("the uploads") { model.items.count == count } }
        task.cancel()
        return model
    }

    // MARK: My contributions

    func testRenderContributionsLight() async throws {
        let model = await loadedModel(records: PreviewContributionRecords(), count: 4)
        try Shots.render("contributions-light", scheme: .light) {
            ContributionsScreen(model: model, onBack: {}, scrollable: false)
        }
    }

    func testRenderContributionsDark() async throws {
        let model = await loadedModel(records: PreviewContributionRecords(), count: 4)
        try Shots.render("contributions-dark", scheme: .dark) {
            ContributionsScreen(model: model, onBack: {}, scrollable: false)
        }
    }

    /// The Android shot: "No contributions yet."
    func testRenderContributionsEmptyLight() async throws {
        let model = await loadedModel(records: PreviewContributionRecords([]), count: 0)
        try Shots.render("contributions-empty-light", scheme: .light) {
            ContributionsScreen(model: model, onBack: {}, scrollable: false)
        }
    }

    func testRenderContributionsLargeText() async throws {
        let model = await loadedModel(records: PreviewContributionRecords(), count: 4)
        try Shots.render("contributions-light-xxl", scheme: .light, textSize: .xxxLarge) {
            ContributionsScreen(model: model, onBack: {}, scrollable: false)
        }
    }

    func testRenderContributionsIPad() async throws {
        let model = await loadedModel(records: PreviewContributionRecords(), count: 4)
        try Shots.render("contributions-ipad-light", scheme: .light, device: .iPad) {
            ContributionsScreen(model: model, onBack: {}, scrollable: false)
        }
    }

    // MARK: Consent

    func testRenderConsentLight() throws {
        try Shots.render("consent-light", scheme: .light) {
            ConsentScreen(onAgree: {}, onBack: {}, scrollable: false)
        }
    }

    /// With the age box ticked, "I agree, contribute" is enabled.
    func testRenderConsentConfirmedDark() throws {
        try Shots.render("consent-confirmed-dark", scheme: .dark) {
            ConsentScreen(onAgree: {}, onBack: {}, ageConfirmed: true, scrollable: false)
        }
    }

    func testRenderConsentLargeText() throws {
        try Shots.render("consent-light-xxl", scheme: .light, textSize: .xxxLarge) {
            ConsentScreen(onAgree: {}, onBack: {}, scrollable: false)
        }
    }

    func testRenderConsentIPad() throws {
        try Shots.render("consent-ipad-light", scheme: .light, device: .iPad) {
            ConsentScreen(onAgree: {}, onBack: {}, scrollable: false)
        }
    }
}
