// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import XCTest

@testable import Foilark

/// Renders the first-run language picker and the languages screen in light and dark, at a large text size and on an
/// iPad, with a downloading and a failed language, to PNG files that CI uploads with the other screenshots. There is
/// no Android shot of these screens in `design/screenshots/pearl-101`: compare with `LanguageScreens.kt`. The folder is
/// `$FOILARK_SHOTS_DIR` (CI passes it as `TEST_RUNNER_FOILARK_SHOTS_DIR`), else `$TMPDIR/foilark-shots`.
@MainActor
final class LanguagePickerScreenshotTests: XCTestCase {
    private enum Device {
        case iPhone, iPad

        var size: CGSize {
            switch self {
            case .iPhone: CGSize(width: 393, height: 852)
            case .iPad: CGSize(width: 834, height: 1112)
            }
        }
    }

    // MARK: States

    private func available(_ code: String, _ size: Int64, wanted: Bool = false, version: Int? = nil, storage: Int64 = 0,
                           broken: Bool = false, progress: LanguageProgress? = nil) -> LanguageRow {
        LanguageRow(
            code: code, wanted: wanted, installedVersion: version, storage: storage, broken: broken, progress: progress,
            downloadSize: size, available: true
        )
    }

    private func unavailable(_ code: String) -> LanguageRow {
        LanguageRow(code: code, wanted: false, installedVersion: nil, storage: 0, broken: false, progress: nil, downloadSize: nil, available: false)
    }

    /// The catalog as the backend has it today: every language of the picker but Dutch, which has no pack yet.
    private var pickerState: LanguagesUiState {
        LanguagesUiState(
            rows: [
                available("en", 31_400_000), available("de", 28_900_000), available("fr", 27_300_000),
                available("it", 25_100_000), available("es", 25_800_000), available("pt", 24_200_000), unavailable("nl"),
                available("pl", 11_600_000), available("ja", 26_700_000), available("zh-tw", 9_400_000),
                available("ko", 8_800_000),
            ],
            modelDownload: 4_200_000, catalog: .ready
        )
    }

    private var loadingState: LanguagesUiState {
        LanguagesUiState(rows: pickerState.rows.map { unavailable($0.code) }, catalog: .loading)
    }

    private var offlineState: LanguagesUiState {
        LanguagesUiState(rows: pickerState.rows.map { unavailable($0.code) }, catalog: .unavailable(reason: "offline"))
    }

    /// English installed, German on its way, French failed, Japanese waiting for Wi-Fi, Korean damaged.
    private var manageState: LanguagesUiState {
        LanguagesUiState(
            rows: [
                available("en", 31_400_000, wanted: true, version: 12, storage: 33_100_000),
                available("de", 28_900_000, wanted: true, progress: .downloading(done: 11_800_000, total: 28_900_000)),
                available("fr", 27_300_000, wanted: true, progress: .failed(reason: "No space left on the device")),
                available("it", 25_100_000), available("es", 25_800_000), available("pt", 24_200_000), unavailable("nl"),
                available("pl", 11_600_000),
                available("ja", 26_700_000, wanted: true),
                available("zh-tw", 9_400_000),
                available("ko", 8_800_000, wanted: true, version: 3, storage: 8_500_000, broken: true),
            ],
            modelDownload: nil, modelStorage: 4_200_000, catalog: .ready, syncing: false, syncError: "No connection"
        )
    }

    private var emptyManageState: LanguagesUiState {
        var state = pickerState
        state.mobileData = true
        return state
    }

    private var allInstalledState: LanguagesUiState {
        LanguagesUiState(
            rows: [
                available("en", 31_400_000, wanted: true, version: 12, storage: 33_100_000),
                available("de", 28_900_000, wanted: true, version: 12, storage: 30_000_000),
                unavailable("nl"),
            ],
            modelStorage: 4_200_000, catalog: .ready
        )
    }

    // MARK: Rendering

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

    private func render(
        _ name: String, scheme: ColorScheme, device: Device = .iPhone, textSize: DynamicTypeSize = .large,
        height: CGFloat? = nil, @ViewBuilder _ content: () -> some View
    ) throws {
        let size = CGSize(width: device.size.width, height: height ?? device.size.height)
        let page = content()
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
        let url = try shotsDirectory().appendingPathComponent("languages-\(name).png")
        try data.write(to: url)
        print("[languages] wrote \(url.path) (\(Int(image.size.width))x\(Int(image.size.height)) pt)")
    }

    private func picker(_ state: LanguagesUiState, device: String = "en", touched: Set<String>? = nil) -> some View {
        LanguagePickerScreen(state: state, deviceLanguage: device, touched: touched, scrollable: false)
    }

    private func manage(_ state: LanguagesUiState) -> some View {
        LanguagesScreen(state: state, onBack: {}, scrollable: false)
    }

    // MARK: First run

    func testRenderPickerLight() throws {
        try render("picker-light", scheme: .light, height: 1000) { picker(pickerState) }
    }

    func testRenderPickerDark() throws {
        try render("picker-dark", scheme: .dark, height: 1000) { picker(pickerState, device: "de", touched: ["de", "ja"]) }
    }

    func testRenderPickerLargeText() throws {
        try render("picker-light-xxl", scheme: .light, textSize: .xxxLarge, height: 1700) { picker(pickerState) }
    }

    func testRenderPickerIPad() throws {
        try render("picker-ipad-light", scheme: .light, device: .iPad, height: 900) { picker(pickerState, device: "fr") }
    }

    func testRenderPickerLoading() throws {
        try render("picker-loading-light", scheme: .light, height: 1000) { picker(loadingState) }
    }

    func testRenderPickerOfflineDark() throws {
        try render("picker-offline-dark", scheme: .dark, height: 1000) { picker(offlineState) }
    }

    func testRenderPickerDutchPhoneFallsBackToEnglish() throws {
        try render("picker-dutch-light", scheme: .light, height: 1000) { picker(pickerState, device: "nl") }
    }

    // MARK: Settings

    func testRenderManageLight() throws {
        try render("manage-light", scheme: .light, height: 900) { manage(manageState) }
    }

    func testRenderManageDark() throws {
        try render("manage-dark", scheme: .dark, height: 900) { manage(manageState) }
    }

    func testRenderManageLargeText() throws {
        try render("manage-light-xxl", scheme: .light, textSize: .xxxLarge, height: 2200) { manage(manageState) }
    }

    func testRenderManageIPad() throws {
        try render("manage-ipad-light", scheme: .light, device: .iPad, height: 900) { manage(manageState) }
    }

    func testRenderManageEmptyDark() throws {
        try render("manage-empty-dark", scheme: .dark, height: 700) { manage(emptyManageState) }
    }

    func testRenderManageAllInstalledLight() throws {
        try render("manage-all-installed-light", scheme: .light, height: 700) { manage(allInstalledState) }
    }

    func testRenderManageOfflineLight() throws {
        var state = manageState
        state.catalog = .unavailable(reason: "offline")
        try render("manage-offline-light", scheme: .light, height: 900) { manage(state) }
    }

    func testRenderAddLanguagesLight() throws {
        try render("add-light", scheme: .light, height: 640) {
            AddLanguagesSheet(state: manageState, picked: ["it", "pl"], scrollable: false)
        }
    }

    func testRenderAddLanguagesDark() throws {
        try render("add-dark", scheme: .dark, height: 640) {
            AddLanguagesSheet(state: manageState, picked: [], scrollable: false)
        }
    }
}
