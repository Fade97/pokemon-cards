// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import XCTest

@testable import Foilark

/// Renders the Review screen in light and dark, at large text, on an iPad and with its comparison dialog to PNG files,
/// which the CI job uploads with the design gallery as the `design-gallery` artifact, to compare with
/// `design/screenshots/pearl-101/*review*` of the Android app. The folder is `$FOILARK_SHOTS_DIR` (CI passes it as
/// `TEST_RUNNER_FOILARK_SHOTS_DIR`), else `$TMPDIR/foilark-shots`.
///
/// `ImageRenderer` draws no scroll views, so the form is laid out at its full height (`ReviewScreen.scrollable = false`)
/// inside a frame of the device's size, with the footer pinned at the bottom as on the device. The `-tall` shots give the
/// form the height it needs, to see all of it.
@MainActor
final class ReviewScreenshotTests: XCTestCase {
    private enum Device {
        case iPhone, iPad

        var size: CGSize {
            switch self {
            case .iPhone: CGSize(width: 393, height: 852)
            case .iPad: CGSize(width: 834, height: 1112)
            }
        }
    }

    private var harnesses: [ReviewHarness] = []

    override func tearDown() async throws {
        harnesses.forEach { $0.stop() }
        harnesses = []
    }

    /// The sample queue with the crops decoded, so the first frame has them (a screenshot runs no `.task`).
    private func loaded(
        _ sample: PreviewReviewRepository.Sample = .three, target: CollectionEntity? = nil
    ) async -> ReviewHarness {
        let harness = await ReviewHarness.start(sample, target: target)
        harnesses.append(harness)
        for await items in harness.repository.observeItems() {
            for item in items { _ = await CropImageCache.shared.load(item.cropURL) }
            break
        }
        return harness
    }

    private func render(
        _ name: String,
        _ harness: ReviewHarness,
        scheme: ColorScheme,
        device: Device = .iPhone,
        textSize: DynamicTypeSize = .large,
        height: CGFloat? = nil,
        compare: Bool = false
    ) throws {
        let size = CGSize(width: device.size.width, height: height ?? device.size.height)
        let screen = ReviewScreen(model: harness.model, onBack: {}, onFindCard: { _ in }, scrollable: false, startComparing: compare)
        let page = screen
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipped()
            .background(Pearl.background)
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, textSize)
            .environment(\.horizontalSizeClass, device == .iPad ? .regular : .compact)
        let renderer = ImageRenderer(content: page)
        renderer.scale = 2
        renderer.proposedSize = ProposedViewSize(size)
        let image = try XCTUnwrap(renderer.uiImage, "\(name): nothing rendered")
        XCTAssertEqual(image.size.width, size.width, accuracy: 1)
        let data = try XCTUnwrap(image.pngData())
        let url = try Shots.directory().appendingPathComponent("review-\(name).png")
        try data.write(to: url)
        print("[review] wrote \(url.path) (\(Int(image.size.width))x\(Int(image.size.height)) pt)")
    }

    // MARK: The Android shot: two cards that look alike, in two languages

    func testRenderSimilarCardsLight() async throws {
        try render("similar-light", await loaded(), scheme: .light)
    }

    func testRenderSimilarCardsDark() async throws {
        try render("similar-dark", await loaded(), scheme: .dark)
    }

    func testRenderSimilarCardsTallLight() async throws {
        try render("similar-tall-light", await loaded(), scheme: .light, height: 1180)
    }

    func testRenderSimilarCardsTallDark() async throws {
        try render("similar-tall-dark", await loaded(), scheme: .dark, height: 1180)
    }

    func testRenderLargeTextLight() async throws {
        try render("large-text-light", await loaded(), scheme: .light, textSize: .xxxLarge, height: 1500)
    }

    func testRenderLargeTextDark() async throws {
        try render("large-text-dark", await loaded(), scheme: .dark, textSize: .xxxLarge, height: 1500)
    }

    // MARK: iPad

    func testRenderIPadLight() async throws {
        try render("ipad-light", await loaded(), scheme: .light, device: .iPad)
    }

    func testRenderIPadDark() async throws {
        try render("ipad-dark", await loaded(), scheme: .dark, device: .iPad)
    }

    // MARK: Dialog

    func testRenderCompareDialogLight() async throws {
        try render("compare-light", await loaded(), scheme: .light, compare: true)
    }

    func testRenderCompareDialogDark() async throws {
        try render("compare-dark", await loaded(), scheme: .dark, compare: true)
    }

    func testRenderCompareDialogIPad() async throws {
        try render("compare-ipad-light", await loaded(), scheme: .light, device: .iPad, compare: true)
    }

    // MARK: Other states

    /// A Base Set Charizard asks for its edition: "check this", Confirm off.
    func testRenderCheckTheVariantLight() async throws {
        let h = await loaded()
        h.model.skip()
        await waitFor("the Base Set Charizard is in front") { h.model.state.current?.id == 2 }
        try render("check-variant-light", h, scheme: .light, height: 1180)
        try render("check-variant-dark", h, scheme: .dark, height: 1180)
    }

    /// The scan target is a binder: the footer says Confirm adds it there too.
    func testRenderScanTargetLight() async throws {
        let binder = CollectionEntity(id: 7, uuid: "binder", name: "Trade binder", kind: .custom, updatedAt: .epoch)
        let h = await loaded(target: binder)
        await waitFor("the scan target is known") { h.model.target != nil }
        h.model.setFinish(.holo)
        h.model.changeQuantity(1)
        await h.idle()
        try render("target-light", h, scheme: .light)
    }

    /// After Confirm: the Undo bar above the footer, and the next item.
    func testRenderUndoLight() async throws {
        let h = await loaded()
        h.model.confirm()
        await h.idle()
        await waitFor("the next item is in front") { h.model.state.current?.id == 2 }
        try render("undo-light", h, scheme: .light)
        try render("undo-dark", h, scheme: .dark)
    }

    /// Confirming failed: the note above Confirm.
    func testRenderSaveFailedLight() async throws {
        let h = await loaded()
        h.repository.failNextWrite("confirm")
        h.model.confirm()
        await h.idle()
        try render("save-failed-light", h, scheme: .light)
    }

    /// Every match the user did not pick is a search away: a card found by hand shows "Your pick".
    func testRenderPickedByHandLight() async throws {
        let h = await loaded()
        h.model.useCard(itemId: 1, cardId: "sv03.5-025", language: "en")
        await h.idle()
        await waitFor("the picked card is chosen") { h.model.state.draft.rank == PreviewReviewRepository.pickedRank }
        try render("picked-light", h, scheme: .light, height: 1280)
    }

    /// The queue is empty.
    func testRenderEmptyLight() async throws {
        let h = await loaded(.empty)
        try render("empty-light", h, scheme: .light)
        try render("empty-dark", h, scheme: .dark)
    }

    /// A pass is done: three scans, two added and one skipped; the skipped one waits.
    func testRenderDoneLight() async throws {
        let h = await loaded()
        h.model.confirm()
        await h.idle()
        await waitFor("the second item is in front") { h.model.state.current?.id == 2 }
        h.model.skip()
        await h.idle()
        await waitFor("the third item is in front") { h.model.state.current?.id == 3 }
        h.model.confirm()
        await h.idle()
        await waitFor("the pass is over") { h.model.state.current == nil }
        try render("done-light", h, scheme: .light)
        try render("done-dark", h, scheme: .dark)
        try render("done-ipad-light", h, scheme: .light, device: .iPad)
    }
}
