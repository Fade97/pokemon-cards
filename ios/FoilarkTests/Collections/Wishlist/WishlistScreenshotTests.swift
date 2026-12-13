// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import XCTest

@testable import Foilark

/// Renders the wishlist to PNG files in light and dark, at 200 % text and on an iPad, which the CI job uploads as the
/// `design-gallery` artifact, to compare with the wishlist of the Android app. The folder is `$FOILARK_SHOTS_DIR` (CI
/// passes it as `TEST_RUNNER_FOILARK_SHOTS_DIR`), else `$TMPDIR/foilark-shots`.
///
/// `ImageRenderer` draws no scroll views, so the list is laid out at its full height (`WishlistScreen.scrollable = false`).
@MainActor
final class WishlistScreenshotTests: XCTestCase {
    private enum Device {
        case iPhone, iPhoneFull, iPad

        var size: CGSize {
            switch self {
            case .iPhone: CGSize(width: 393, height: 852)
            case .iPhoneFull: CGSize(width: 393, height: 1_500)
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

    private func loadedModel(_ store: PreviewWishlistStore) async throws -> WishlistViewModel {
        let model = WishlistViewModel(store: store)
        let task = Task { await model.run() }
        addTeardownBlock { task.cancel() }
        let deadline = ContinuousClock.now + .seconds(10)
        while model.entries == nil {
            if ContinuousClock.now > deadline { XCTFail("the wishlist did not load"); break }
            try await Task.sleep(for: .milliseconds(10))
        }
        return model
    }

    private func render(
        _ name: String, model: WishlistViewModel, scheme: ColorScheme, device: Device = .iPhone, textSize: DynamicTypeSize = .large
    ) throws {
        let page = WishlistScreen(model: model, scrollable: false)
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
        let url = try shotsDirectory().appendingPathComponent("wishlist-\(name).png")
        try data.write(to: url)
        print("[wishlist] wrote \(url.path) (\(Int(image.size.width))x\(Int(image.size.height)) pt)")
    }

    func testRenderWishlistLight() async throws {
        let model = try await loadedModel(PreviewWishlist.store())
        try render("light", model: model, scheme: .light)
    }

    func testRenderWishlistDark() async throws {
        let model = try await loadedModel(PreviewWishlist.store())
        try render("dark", model: model, scheme: .dark)
    }

    func testRenderWishlistAt200PercentText() async throws {
        let model = try await loadedModel(PreviewWishlist.store())
        try render("font200-light", model: model, scheme: .light, device: .iPhoneFull, textSize: .accessibility2)
        try render("font200-dark", model: model, scheme: .dark, device: .iPhoneFull, textSize: .accessibility2)
    }

    func testRenderWishlistOnIPad() async throws {
        let model = try await loadedModel(PreviewWishlist.store())
        try render("ipad-light", model: model, scheme: .light, device: .iPad)
        try render("ipad-dark", model: model, scheme: .dark, device: .iPad)
    }

    func testRenderEmptyWishlist() async throws {
        let model = try await loadedModel(PreviewWishlist.store(empty: true))
        try render("empty-light", model: model, scheme: .light)
        try render("empty-dark", model: model, scheme: .dark)
    }

    /// A card added since: the print was wanted, now a copy of it is owned, so "You own it now" shows and it moves down.
    func testRenderAfterACopyWasAdded() async throws {
        let store = PreviewWishlist.store()
        let model = try await loadedModel(store)
        store.addCopy(of: PreviewWishlist.venusaur.key)
        let deadline = ContinuousClock.now + .seconds(10)
        while model.entries?.contains(where: { $0.card.name == "Venusaur ex" && $0.found }) != true {
            if ContinuousClock.now > deadline { XCTFail("the copy was not found"); break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try render("found-light", model: model, scheme: .light)
    }
}
