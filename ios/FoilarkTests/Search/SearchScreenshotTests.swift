// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import XCTest

@testable import Foilark

/// Renders the Search screen in light and dark to PNG files, which the CI job uploads with the design gallery as the
/// `design-gallery` artifact, to compare with `design/screenshots/pearl-101/*search*` of the Android app. The folder is
/// `$FOILARK_SHOTS_DIR` (CI passes it as `TEST_RUNNER_FOILARK_SHOTS_DIR`), else `$TMPDIR/foilark-shots`.
///
/// `ImageRenderer` draws no scroll views or text fields, so the screen is laid out at its full height with the field's
/// text as plain text (`SearchScreen.scrollable = false`).
@MainActor
final class SearchScreenshotTests: XCTestCase {
    private enum Device {
        case iPhone, iPad

        var size: CGSize {
            switch self {
            case .iPhone: CGSize(width: 393, height: 852)
            case .iPad: CGSize(width: 834, height: 1112)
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

    /// A model that has run its search: the results of `query` over `languages` of the sample catalog.
    private func loadedModel(query: String, languages: Set<String>, failing: Bool = false) async throws -> SearchViewModel {
        let source = PreviewSearchSource(languages: languages, failing: failing)
        let model = SearchViewModel(source: source, query: query, debounce: .zero)
        let task = Task { await model.run() }
        defer { task.cancel() }
        let deadline = ContinuousClock.now + .seconds(10)
        while true {
            let state = model.state
            let settled: Bool
            switch state.results {
            case .found, .failed: settled = true
            case .idle: settled = state.languages != nil && (query.isEmpty || languages.isEmpty)
            case .loading: settled = false
            }
            if settled { break }
            if ContinuousClock.now > deadline { XCTFail("the search did not settle"); break }
            try await Task.sleep(for: .milliseconds(10))
        }
        return model
    }

    private func render(
        _ name: String, model: SearchViewModel, scheme: ColorScheme, device: Device = .iPhone,
        textSize: DynamicTypeSize = .large, picker: Bool = false
    ) throws {
        let screen = SearchScreen(
            model: model,
            title: picker ? "Find the card" : nil,
            onBack: picker ? {} : nil,
            onOpenCard: { _, _ in },
            onOpenLanguages: {},
            onOpenScan: picker ? nil : {},
            scrollable: false,
            fieldHighlighted: !model.query.isEmpty
        )
        let page = screen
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
        let url = try shotsDirectory().appendingPathComponent("search-\(name).png")
        try data.write(to: url)
        print("[search] wrote \(url.path) (\(Int(image.size.width))x\(Int(image.size.height)) pt)")
    }

    // MARK: Results (the Android shot: "pika" with the English cards)

    func testRenderResultsLight() async throws {
        try render("results-light", model: try await loadedModel(query: "pika", languages: ["en"]), scheme: .light)
    }

    func testRenderResultsDark() async throws {
        try render("results-dark", model: try await loadedModel(query: "pika", languages: ["en"]), scheme: .dark)
    }

    // MARK: Other states

    func testRenderHintLight() async throws {
        try render("hint-light", model: try await loadedModel(query: "", languages: ["en", "de"]), scheme: .light)
    }

    func testRenderHintDark() async throws {
        try render("hint-dark", model: try await loadedModel(query: "", languages: ["de", "en", "ja"]), scheme: .dark)
    }

    func testRenderNoMatchLight() async throws {
        try render("nomatch-light", model: try await loadedModel(query: "pikachuu", languages: ["en"]), scheme: .light)
    }

    func testRenderNoMatchDark() async throws {
        try render("nomatch-dark", model: try await loadedModel(query: "pikachuu", languages: ["en"]), scheme: .dark)
    }

    func testRenderNoPacksLight() async throws {
        try render("nopacks-light", model: try await loadedModel(query: "", languages: []), scheme: .light)
    }

    func testRenderNoPacksDark() async throws {
        try render("nopacks-dark", model: try await loadedModel(query: "", languages: []), scheme: .dark)
    }

    func testRenderFailedLight() async throws {
        try render("failed-light", model: try await loadedModel(query: "pika", languages: ["en"], failing: true), scheme: .light)
    }

    func testRenderPickerDark() async throws {
        try render("picker-dark", model: try await loadedModel(query: "charizard", languages: ["en", "de"]), scheme: .dark, picker: true)
    }

    func testRenderResultsLargeText() async throws {
        try render(
            "results-light-xxl", model: try await loadedModel(query: "pika", languages: ["en"]), scheme: .light, textSize: .xxxLarge
        )
    }

    func testRenderResultsIPad() async throws {
        try render("results-ipad-light", model: try await loadedModel(query: "pika", languages: ["en", "de"]), scheme: .light, device: .iPad)
    }
}
