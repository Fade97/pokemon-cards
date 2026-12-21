// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import XCTest

@testable import Foilark

/// Renders the set detail screen in light and dark, at 200 % text and on an iPad, to PNG files, which the CI job
/// uploads with the design gallery as the `design-gallery` artifact, to compare with `design/screenshots/pearl-101/`
/// (`light-1-scan-collections.png`, `dark-1-collections.png`) of the Android app. The folder is `$FOILARK_SHOTS_DIR`
/// (CI passes it as `TEST_RUNNER_FOILARK_SHOTS_DIR`), else `$TMPDIR/foilark-shots`.
///
/// `ImageRenderer` draws no scroll views or lazy grids, so the screen is laid out at its full height (`layoutWidth`):
/// the image is as tall as the set is long. Card art needs the network, so the Cards view shows the numbered
/// placeholders.
@MainActor
final class SetDetailScreenshotTests: SetDetailTestCase {
    private enum Device {
        case iPhone, iPad

        var width: CGFloat {
            switch self {
            case .iPhone: 393
            case .iPad: 834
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

    /// The model of a loaded set: the sample "151" unless `library` says otherwise, the legend showing as on the first
    /// visits.
    private func loadedRig(
        library: SetDetailLibrary = .preview151,
        languages: Set<String> = [],
        settings: MemorySetDetailSettings = MemorySetDetailSettings(setLegendVisits: 0),
        arrange: (SetDetailViewModel) -> Void = { _ in },
        celebrate: @escaping @MainActor (String, String, [CopyWithCard]) async -> Milestone? = { _, _, _ in nil }
    ) async throws -> SetDetailViewModel {
        let rig = makeRig(library: library, languages: languages, settings: settings, celebrate: celebrate)
        try await loaded(rig)
        // Prices arrive after the set; the value is part of the shot.
        try await until("prices arrive") {
            guard let value = rig.model.value else { return rig.model.detail == nil }
            return value.pricedCopies > 0 || value.totalCopies == 0 || settings.primaryPriceSource != .tcgplayer
        }
        arrange(rig.model)
        return rig.model
    }

    private func render<Content: View>(
        _ name: String, scheme: ColorScheme, device: Device = .iPhone, textSize: DynamicTypeSize = .large,
        @ViewBuilder content: () -> Content
    ) throws {
        let page = content()
            .frame(width: device.width)
            .fixedSize(horizontal: false, vertical: true)
            .background(Pearl.background)
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, textSize)
            .environment(\.horizontalSizeClass, device == .iPad ? .regular : .compact)
        let renderer = ImageRenderer(content: page)
        renderer.scale = 2
        renderer.proposedSize = ProposedViewSize(width: device.width, height: nil)
        let image = try XCTUnwrap(renderer.uiImage, "\(name): nothing rendered")
        XCTAssertEqual(image.size.width, device.width, accuracy: 1)
        XCTAssertGreaterThan(image.size.height, 100, "\(name): the screen has no height")
        let data = try XCTUnwrap(image.pngData())
        let url = try shotsDirectory().appendingPathComponent("set-detail-\(name).png")
        try data.write(to: url)
        print("[set-detail] wrote \(url.path) (\(Int(image.size.width))x\(Int(image.size.height)) pt)")
    }

    private func screen(
        _ model: SetDetailViewModel, device: Device, share: Bool = true
    ) -> some View {
        var handler: (@MainActor @Sendable (SetDetailShare) -> Void)?
        if share { handler = { _ in } }
        return SetDetailScreen(
            model: model,
            onBack: {},
            onOpenCard: { _, _ in },
            onShare: handler,
            layoutWidth: device.width
        )
    }

    /// A short set (12 numbers, two secret rares) so shots with the bar or a banner stay phone-sized.
    private var smallLibrary: SetDetailLibrary {
        let set = CardSetEntity(
            id: SetDetailLibrary.setId, name: "Crown Zenith", series: "Sword & Shield", language: "en", printedTotal: 12,
            region: .international, code: "CRZ"
        )
        var library = SetDetailLibrary.preview151
        library.sets = [set]
        library.cards = (1...14).map { SetDetailLibrary.card($0) } + (1...12).map { SetDetailLibrary.card($0, language: "de") }
        library.copies = [1, 3, 4, 6, 9].map { SetDetailLibrary.copy($0) }
        return library
    }

    /// 24 numbers and four secret rares: the Cards view of the whole "151" is taller than a PNG can be.
    private var cardsLibrary: SetDetailLibrary {
        let set = CardSetEntity(
            id: SetDetailLibrary.setId, name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 24,
            region: .international, code: "MEW"
        )
        var library = SetDetailLibrary.preview151
        library.sets = [set]
        library.cards = (1...28).map { SetDetailLibrary.card($0) } + (1...24).map { SetDetailLibrary.card($0, language: "de") }
        library.copies = [1, 3, 4, 6, 9, 12, 20].map { SetDetailLibrary.copy($0) }
        for (number, cents) in [(12, Int64(120)), (20, Int64(95))] {
            let entry = SetDetailLibrary.price(number, cents: cents)
            library.prices[entry.cardId] = [entry]
        }
        return library
    }

    // MARK: The Android shots (Compact and Cards of "151")

    func testRenderCompactLight() async throws {
        let model = try await loadedRig { $0.setMode(.compact) }
        try render("compact-light", scheme: .light) { screen(model, device: .iPhone) }
    }

    func testRenderCompactDark() async throws {
        let model = try await loadedRig { $0.setMode(.compact) }
        try render("compact-dark", scheme: .dark) { screen(model, device: .iPhone) }
    }

    func testRenderCardsLight() async throws {
        let model = try await loadedRig(library: cardsLibrary) { $0.setMode(.cards) }
        try render("cards-light", scheme: .light) { screen(model, device: .iPhone) }
    }

    func testRenderCardsDark() async throws {
        let model = try await loadedRig(library: cardsLibrary) { $0.setMode(.cards) }
        try render("cards-dark", scheme: .dark) { screen(model, device: .iPhone) }
    }

    // MARK: Text size and iPad

    func testRenderCompactLargeText() async throws {
        let model = try await loadedRig(library: smallLibrary) { $0.setMode(.compact) }
        try render("compact-light-200", scheme: .light, textSize: .accessibility2) { screen(model, device: .iPhone) }
    }

    func testRenderCardsLargeTextDark() async throws {
        let model = try await loadedRig(library: smallLibrary) { $0.setMode(.cards) }
        try render("cards-dark-200", scheme: .dark, textSize: .accessibility2) { screen(model, device: .iPhone) }
    }

    func testRenderCompactIPad() async throws {
        let model = try await loadedRig { $0.setMode(.compact) }
        try render("compact-ipad-light", scheme: .light, device: .iPad) { screen(model, device: .iPad) }
    }

    func testRenderCardsIPadDark() async throws {
        let model = try await loadedRig(library: cardsLibrary) { $0.setMode(.cards) }
        try render("cards-ipad-dark", scheme: .dark, device: .iPad) { screen(model, device: .iPad) }
    }

    // MARK: States

    func testRenderMissingSlotBarLight() async throws {
        let model = try await loadedRig(library: smallLibrary) { model in
            model.setMode(.compact)
            if let slot = model.detail?.slots.first(where: { $0.localId == "002" }) { _ = model.tap(slot) }
        }
        XCTAssertEqual(model.selectedSlot?.localId, "002")
        try render("missing-bar-light", scheme: .light) { screen(model, device: .iPhone) }
    }

    func testRenderMissingSlotBarDark() async throws {
        let model = try await loadedRig(library: smallLibrary) { model in
            model.setMode(.cards)
            if let slot = model.detail?.slots.first(where: { $0.localId == "005" }) { _ = model.tap(slot) }
        }
        try render("missing-bar-cards-dark", scheme: .dark) { screen(model, device: .iPhone) }
    }

    func testRenderLanguageChosenDark() async throws {
        let rig = makeRig(languages: ["de"], settings: MemorySetDetailSettings(setLegendVisits: SetLegend.firstVisits))
        try await loaded(rig)
        try await until("German") { rig.model.selectedLanguages == ["de"] }
        // The full 151 set exceeds the PNG height limit in the default Cards view.
        rig.model.setMode(.compact)
        try render("german-dark", scheme: .dark) { screen(rig.model, device: .iPhone) }
    }

    func testRenderOwnedFilterLight() async throws {
        let model = try await loadedRig(settings: MemorySetDetailSettings(setLegendVisits: SetLegend.firstVisits)) {
            $0.setFilter(.owned)
        }
        try render("owned-light", scheme: .light) { screen(model, device: .iPhone) }
    }

    func testRenderNothingMissingLight() async throws {
        var library = smallLibrary
        library.copies = (1...14).map { SetDetailLibrary.copy($0) }
        let model = try await loadedRig(library: library) { $0.setFilter(.missing) }
        try render("nothing-missing-light", scheme: .light) { screen(model, device: .iPhone) }
    }

    func testRenderNoOwnedDark() async throws {
        var library = smallLibrary
        library.copies = []
        let model = try await loadedRig(library: library) { $0.setFilter(.owned) }
        try render("none-owned-dark", scheme: .dark) { screen(model, device: .iPhone) }
    }

    func testRenderMilestoneLight() async throws {
        let progress = SetProgress(base: 6, printedTotal: 12, secret: 0)
        let model = try await loadedRig(library: smallLibrary, celebrate: { _, language, _ in
            Milestone(set: SetDetailLibrary.set151, language: language, level: 50, progress: progress)
        })
        try await until("the milestone arrives") { model.milestone != nil }
        try render("milestone-light", scheme: .light) { screen(model, device: .iPhone) }
    }

    func testRenderCompleteMilestoneDark() async throws {
        var library = smallLibrary
        library.copies = (1...12).map { SetDetailLibrary.copy($0) }
        let progress = SetProgress(base: 12, printedTotal: 12, secret: 0)
        let model = try await loadedRig(library: library, celebrate: { _, language, _ in
            Milestone(set: SetDetailLibrary.set151, language: language, level: 100, progress: progress)
        })
        try await until("the milestone arrives") { model.milestone != nil }
        try render("milestone-complete-dark", scheme: .dark) { screen(model, device: .iPhone) }
    }

    func testRenderUnpricedLight() async throws {
        var library = smallLibrary
        library.prices = [:]
        let model = try await loadedRig(
            library: library, settings: MemorySetDetailSettings(setLegendVisits: SetLegend.firstVisits, primaryPriceSource: .cardmarket)
        )
        try render("unpriced-light", scheme: .light) { screen(model, device: .iPhone) }
    }

    func testRenderPartlyPricedAndPinnedDark() async throws {
        var library = smallLibrary
        library.copies.append(SetDetailLibrary.copy(11, language: "de"))
        let settings = MemorySetDetailSettings(featuredSet: SetDetailLibrary.setId, setLegendVisits: SetLegend.firstVisits)
        let model = try await loadedRig(library: library, settings: settings)
        try render("partly-priced-pinned-dark", scheme: .dark) { screen(model, device: .iPhone) }
    }

    func testRenderUnknownSetLight() async throws {
        let model = try await loadedRig(library: SetDetailLibrary())
        try render("unknown-light", scheme: .light) { screen(model, device: .iPhone) }
    }

    func testRenderLanguageSheetLight() throws {
        try render("language-sheet-light", scheme: .light) {
            SetDetailLanguageSheet(languages: ["de", "en", "fr", "ja"], selected: ["en"], onToggle: { _ in })
                .background(Pearl.surfaceContainerLow)
        }
    }
}
