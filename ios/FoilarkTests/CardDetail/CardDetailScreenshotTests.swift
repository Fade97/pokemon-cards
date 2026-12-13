// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import XCTest

@testable import Foilark

/// Renders the card detail screen and the price alert form in light and dark to PNG files, which the CI job uploads
/// with the design gallery as the `design-gallery` artifact, to compare with `design/screenshots/pearl-101/
/// {light-2-card-sheets,dark-2-detail-sheets}.png` of the Android app. The folder is `$FOILARK_SHOTS_DIR` (CI passes
/// it as `TEST_RUNNER_FOILARK_SHOTS_DIR`), else `$TMPDIR/foilark-shots`.
///
/// `ImageRenderer` draws no scroll views, so the page is laid out at its full height (`CardDetailScreen.scrollable =
/// false`): the phone-sized shots show what is on screen first, the `-full` ones the whole page.
@MainActor
final class CardDetailScreenshotTests: XCTestCase {
    private enum Device {
        case iPhone, iPhoneFull, iPad

        var size: CGSize {
            switch self {
            case .iPhone: CGSize(width: 393, height: 852)
            case .iPhoneFull: CGSize(width: 393, height: 2_300)
            case .iPad: CGSize(width: 834, height: 1_900)
            }
        }
    }

    private let now = PreviewPrices.today.startOfDayUTC.plus(hours: 12)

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

    /// A model that has loaded its card, prices and, with Pro, its history and alerts.
    private func loadedModel(
        _ services: CardDetailServices, cardId: String = PreviewCardDetail.cardId, isPro: Bool, source: PriceSource
    ) async throws -> CardDetailViewModel {
        let model = CardDetailViewModel(
            services: services, cardId: cardId, language: "en", isPro: isPro, source: source, clock: { [now] in now }
        )
        let task = Task { await model.run() }
        addTeardownBlock { task.cancel() }
        let deadline = ContinuousClock.now + .seconds(10)
        while true {
            let base = !model.state.loading && model.state.priceLoad != .loading
            let pro = !isPro || (model.history?.status == .ready && (model.history?.points.count ?? 0) > 2 && model.alerts != nil)
            if base && pro { break }
            if ContinuousClock.now > deadline { XCTFail("the card detail did not settle"); break }
            try await Task.sleep(for: .milliseconds(10))
        }
        return model
    }

    private func write(_ name: String, _ view: some View, scheme: ColorScheme, size: CGSize, textSize: DynamicTypeSize, regular: Bool) throws {
        let page = view
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipped()
            .background(Pearl.background)
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, textSize)
            .environment(\.horizontalSizeClass, regular ? .regular : .compact)
        let renderer = ImageRenderer(content: page)
        renderer.scale = 2
        renderer.proposedSize = ProposedViewSize(size)
        let image = try XCTUnwrap(renderer.uiImage, "\(name): nothing rendered")
        XCTAssertEqual(image.size.width, size.width, accuracy: 1)
        let data = try XCTUnwrap(image.pngData())
        let url = try shotsDirectory().appendingPathComponent("carddetail-\(name).png")
        try data.write(to: url)
        print("[carddetail] wrote \(url.path) (\(Int(image.size.width))x\(Int(image.size.height)) pt)")
    }

    private func render(
        _ name: String, model: CardDetailViewModel, scheme: ColorScheme, device: Device = .iPhone, textSize: DynamicTypeSize = .large
    ) throws {
        try write(
            name, CardDetailScreen(model: model, scrollable: false, now: now), scheme: scheme, size: device.size, textSize: textSize,
            regular: device == .iPad
        )
    }

    // MARK: The Android shot: an owned card, TCGplayer as the main market, Pro on

    func testRenderOwnedProLight() async throws {
        let model = try await loadedModel(PreviewCardDetail.services(), isPro: true, source: .tcgplayer)
        try render("owned-light", model: model, scheme: .light)
        try render("owned-full-light", model: model, scheme: .light, device: .iPhoneFull)
    }

    func testRenderOwnedProDark() async throws {
        let model = try await loadedModel(PreviewCardDetail.services(), isPro: true, source: .tcgplayer)
        try render("owned-dark", model: model, scheme: .dark)
        try render("owned-full-dark", model: model, scheme: .dark, device: .iPhoneFull)
    }

    // MARK: Other states

    func testRenderNotOwnedFreeLight() async throws {
        let model = try await loadedModel(PreviewCardDetail.services(owned: false, wanted: true), isPro: false, source: .cardmarket)
        try render("notowned-full-light", model: model, scheme: .light, device: .iPhoneFull)
    }

    func testRenderNotOwnedFreeDark() async throws {
        let model = try await loadedModel(PreviewCardDetail.services(owned: false), isPro: false, source: .cardmarket)
        try render("notowned-full-dark", model: model, scheme: .dark, device: .iPhoneFull)
    }

    func testRenderPriceFailedLight() async throws {
        let services = PreviewCardDetail.services(prices: false, refresh: .failed(cards: 0, reason: "offline"))
        let model = try await loadedModel(services, isPro: false, source: .tcgplayer)
        try render("pricefailed-full-light", model: model, scheme: .light, device: .iPhoneFull)
    }

    func testRenderUnknownCardDark() async throws {
        let model = try await loadedModel(PreviewCardDetail.services(), cardId: "nope-1", isPro: false, source: .cardmarket)
        try render("unknown-dark", model: model, scheme: .dark)
    }

    func testRenderPromoWithoutTotalLight() async throws {
        let model = CardDetailViewModel(services: PreviewCardDetail.services(), cardId: "SVP-101", language: "ja", source: .cardmarket)
        let task = Task { await model.run() }
        addTeardownBlock { task.cancel() }
        let deadline = ContinuousClock.now + .seconds(10)
        while model.state.detail == nil || model.state.priceLoad == .loading, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try render("promo-full-light", model: model, scheme: .light, device: .iPhoneFull)
    }

    func testRenderOwnedLargeText() async throws {
        let model = try await loadedModel(PreviewCardDetail.services(), isPro: true, source: .tcgplayer)
        try render("owned-full-light-xxl", model: model, scheme: .light, device: .iPhoneFull, textSize: .xxxLarge)
    }

    func testRenderOwnedIPad() async throws {
        let model = try await loadedModel(PreviewCardDetail.services(), isPro: true, source: .tcgplayer)
        try render("owned-ipad-light", model: model, scheme: .light, device: .iPad)
    }

    // MARK: Alert form

    private func alertForm() throws -> PriceAlertForm {
        let quotes = PriceSelection.pair(
            PreviewPrices.prices(cardId: PreviewCardDetail.cardId), primary: .tcgplayer, finish: .holo, edition: .unlimited, cardLanguage: "en"
        )
        let draft = try XCTUnwrap(PriceAlertDraft(quotes: [quotes.main, quotes.secondary].compactMap { $0 }))
        return PriceAlertForm(draft: draft, onDismiss: {}, onConfirm: { _, _, _ in })
    }

    func testRenderAlertFormLight() throws {
        try write("alertform-light", alertForm(), scheme: .light, size: CGSize(width: 393, height: 560), textSize: .large, regular: false)
    }

    func testRenderAlertFormDark() throws {
        try write("alertform-dark", alertForm(), scheme: .dark, size: CGSize(width: 393, height: 560), textSize: .large, regular: false)
    }
}
