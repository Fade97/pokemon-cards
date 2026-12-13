// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import XCTest

@testable import Foilark

/// Renders the Collections home to PNG files for the `design-gallery` artifact, to compare with
/// `design/screenshots/pearl-101/{light-1-scan-collections,dark-1-collections}.png` of the Android app: the sample
/// collection in TCGplayer prices (the Android shot's "$21.50"), light and dark, at 200 % text and on an iPad, plus the
/// Binders and Wishlist views, the first-use state and the recap image. The screen is laid out at its full height
/// (`scrollable: false`), since `ImageRenderer` draws no scroll views.
@MainActor
final class CollectionsScreenshotTests: XCTestCase {
    private func model(
        _ source: PreviewCollectionsHomeSource = PreviewCollectionsHomeSource(), view: CollectionsViewKind = .sets
    ) async throws -> (CollectionsViewModel, Task<Void, Never>) {
        let today = LocalDate(year: 2026, month: 12, day: 13)!
        let model = CollectionsViewModel(
            source: source, priceSource: .tcgplayer, storedView: view.rawValue, today: { today },
            zone: TimeZone(identifier: "UTC")!
        )
        let task = Task { await model.run() }
        let deadline = ContinuousClock.now + .seconds(10)
        while model.state.loading || model.wishlist == nil {
            if ContinuousClock.now > deadline {
                XCTFail("the model did not settle")
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        return (model, task)
    }

    private func shot(
        _ name: String, scheme: ColorScheme, device: Shots.Device = .iPhone, textSize: DynamicTypeSize = .large,
        source: PreviewCollectionsHomeSource = PreviewCollectionsHomeSource(), view: CollectionsViewKind = .sets
    ) async throws {
        let (model, task) = try await model(source, view: view)
        defer { task.cancel() }
        try Shots.render("collections-\(name)", scheme: scheme, device: device, textSize: textSize) {
            CollectionsScreen(model: model, scrollable: false)
        }
    }

    // MARK: Sets (the Android shots)

    func testRenderSetsLight() async throws {
        try await shot("sets-light", scheme: .light)
    }

    func testRenderSetsDark() async throws {
        try await shot("sets-dark", scheme: .dark)
    }

    func testRenderSetsLargeText() async throws {
        // Android's font20 shots: twice the default text size.
        try await shot("sets-light-font200", scheme: .light, textSize: .accessibility2)
    }

    func testRenderSetsIPad() async throws {
        try await shot("sets-ipad-light", scheme: .light, device: .iPad)
    }

    func testRenderSetsIPadDark() async throws {
        try await shot("sets-ipad-dark", scheme: .dark, device: .iPad)
    }

    // MARK: Other views and states

    func testRenderBindersLight() async throws {
        try await shot("binders-light", scheme: .light, view: .binders)
    }

    func testRenderBindersDarkLargeText() async throws {
        try await shot("binders-dark-font200", scheme: .dark, textSize: .accessibility2, view: .binders)
    }

    func testRenderWishlistDark() async throws {
        try await shot("wishlist-dark", scheme: .dark, view: .wishlist)
    }

    func testRenderEmptyLight() async throws {
        try await shot("empty-light", scheme: .light, source: .empty)
    }

    func testRenderEmptyDark() async throws {
        try await shot("empty-dark", scheme: .dark, source: .empty)
    }

    func testRenderRecapImage() async throws {
        let (model, task) = try await model()
        defer { task.cancel() }
        model.showRecap(.month(YearMonth(year: 2026, month: 11)!))
        let recap = try XCTUnwrap(model.recap)
        try Shots.render("collections-recap-image", scheme: .light) {
            CollectionsHome.RecapImage(recap: recap).frame(maxWidth: .infinity)
        }
        XCTAssertNotNil(CollectionsHome.renderRecap(recap))
        XCTAssertEqual(CollectionsHome.renderRecap(recap)?.size, CollectionsHome.shareImageSize)
    }
}
