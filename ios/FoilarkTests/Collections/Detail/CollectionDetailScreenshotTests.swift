// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import XCTest

@testable import Foilark

/// Renders the collection detail (a custom collection and All cards) to PNG files in light and dark, at 200 % text and on
/// an iPad, which the CI job uploads as the `design-gallery` artifact, to compare with `design/screenshots/pearl-101/
/// font20-stacked-binder.png` of the Android app. The folder is `$FOILARK_SHOTS_DIR` (CI passes it as
/// `TEST_RUNNER_FOILARK_SHOTS_DIR`), else `$TMPDIR/foilark-shots`.
///
/// `ImageRenderer` draws no scroll views, so the list is laid out at its full height
/// (`CollectionDetailScreen.scrollable = false`): the phone-sized shots show what is on screen first, the `-full` ones the
/// whole list.
@MainActor
final class CollectionDetailScreenshotTests: XCTestCase {
    private typealias Preview = PreviewCollectionDetail

    private enum Device {
        case iPhone, iPhoneFull, iPad

        var size: CGSize {
            switch self {
            case .iPhone: CGSize(width: 393, height: 852)
            case .iPhoneFull: CGSize(width: 393, height: 1_300)
            case .iPad: CGSize(width: 834, height: 1_112)
            }
        }
    }

    private func shotsDirectory() throws -> URL {
        let environment = ProcessInfo.processInfo.environment
        let directory: URL
        if let custom = environment["FOILARK_SHOTS_DIR"], !custom.isEmpty {
            directory = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("foilark-shots")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// A model that has loaded its copies and, with `priced`, the prices and weekly changes.
    private func loadedModel(
        _ collectionId: Int64, services: CollectionDetailServices = Preview.services(), isPro: Bool = false,
        source: PriceSource = .tcgplayer, priced: Bool = true, settled: (CollectionDetailViewModel) -> Bool = { _ in true }
    ) async throws -> CollectionDetailViewModel {
        let model = CollectionDetailViewModel(
            services: services, collectionId: collectionId, isPro: isPro, source: source,
            clock: { Preview.today.startOfDayUTC.plus(hours: 12) }
        )
        let task = Task { await model.run() }
        addTeardownBlock { task.cancel() }
        let deadline = ContinuousClock.now + .seconds(10)
        while true {
            let state = model.state
            let base = !state.loading && (!priced || state.value?.pricedCopies ?? 0 > 0)
            let changes = !priced || !model.weeklyChanges.isEmpty
            if base && changes && settled(model) { break }
            if ContinuousClock.now > deadline { XCTFail("the collection detail did not settle"); break }
            try await Task.sleep(for: .milliseconds(10))
        }
        return model
    }

    private func render(
        _ name: String, model: CollectionDetailViewModel, scheme: ColorScheme, device: Device = .iPhone,
        textSize: DynamicTypeSize = .large
    ) throws {
        let page = CollectionDetailScreen(model: model, scrollable: false)
            .frame(width: device.size.width, height: device.size.height, alignment: .top)
            .clipped()
            .background(Pearl.background)
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, textSize)
            .environment(\.horizontalSizeClass, device == .iPad ? .regular : .compact)
        let renderer = ImageRenderer(content: page)
        renderer.scale = 2
        renderer.proposedSize = ProposedViewSize(device.size)
        let image = try XCTUnwrap(renderer.uiImage, "\(name): nothing rendered")
        XCTAssertEqual(image.size.width, device.size.width, accuracy: 1)
        let data = try XCTUnwrap(image.pngData())
        let url = try shotsDirectory().appendingPathComponent("collectiondetail-\(name).png")
        try data.write(to: url)
        print("[collectiondetail] wrote \(url.path) (\(Int(image.size.width))x\(Int(image.size.height)) pt)")
    }

    // MARK: The Android shot: the Trade binder in dollars, a euro copy outside the total

    func testRenderBinderLight() async throws {
        let model = try await loadedModel(Preview.tradeBinderId)
        try render("binder-light", model: model, scheme: .light)
    }

    func testRenderBinderDark() async throws {
        let model = try await loadedModel(Preview.tradeBinderId)
        try render("binder-dark", model: model, scheme: .dark)
    }

    func testRenderBinderAt200PercentText() async throws {
        let model = try await loadedModel(Preview.tradeBinderId)
        try render("binder-font200-light", model: model, scheme: .light, device: .iPhoneFull, textSize: .accessibility2)
        try render("binder-font200-dark", model: model, scheme: .dark, device: .iPhoneFull, textSize: .accessibility2)
    }

    func testRenderBinderWithAPickedCoverAndNumberSort() async throws {
        let store = Preview.store(binders: [Preview.binder(Preview.tradeBinderId, "Trade binder", description: "What I would swap this month.", cover: "copy-2")])
        let model = try await loadedModel(Preview.tradeBinderId, services: Preview.services(store: store))
        model.setSort(.number)
        try render("binder-description-number-light", model: model, scheme: .light)
    }

    // MARK: All cards

    func testRenderAllCardsLight() async throws {
        let model = try await loadedModel(AppRoute.allCards)
        try render("allcards-light", model: model, scheme: .light, device: .iPhoneFull)
    }

    func testRenderAllCardsDark() async throws {
        let model = try await loadedModel(AppRoute.allCards)
        try render("allcards-dark", model: model, scheme: .dark, device: .iPhoneFull)
    }

    func testRenderAllCardsProLight() async throws {
        // Pro: the weekly change with its amounts instead of the direction alone.
        let model = try await loadedModel(AppRoute.allCards, isPro: true) { $0.weeklyChanges.values.contains { $0 is WeeklyChange } }
        try render("allcards-pro-light", model: model, scheme: .light, device: .iPhoneFull)
    }

    func testRenderAllCardsEuroMarketDark() async throws {
        let model = try await loadedModel(AppRoute.allCards, source: .cardmarket)
        try render("allcards-cardmarket-dark", model: model, scheme: .dark)
    }

    func testRenderAllCardsOnIPad() async throws {
        let model = try await loadedModel(AppRoute.allCards)
        try render("allcards-ipad-light", model: model, scheme: .light, device: .iPad)
        try render("allcards-ipad-dark", model: model, scheme: .dark, device: .iPad)
    }

    // MARK: Empty and unknown

    func testRenderEmptyBinderAndEmptyAllCards() async throws {
        let binder = try await loadedModel(Preview.emptyBinderId, priced: false)
        try render("empty-binder-light", model: binder, scheme: .light)
        let all = try await loadedModel(AppRoute.allCards, services: Preview.services(store: Preview.store(copies: [])), priced: false)
        try render("empty-allcards-dark", model: all, scheme: .dark)
    }

    func testRenderWithoutPricesLight() async throws {
        let model = try await loadedModel(AppRoute.allCards, services: Preview.services(prices: []), priced: false)
        try render("noprices-light", model: model, scheme: .light, device: .iPhoneFull)
    }

    func testRenderUnknownCollection() async throws {
        let model = try await loadedModel(999, priced: false)
        try render("unknown-light", model: model, scheme: .light)
    }
}
