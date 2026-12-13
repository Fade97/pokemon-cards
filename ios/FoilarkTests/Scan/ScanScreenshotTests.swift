// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import XCTest

@testable import Foilark

/// Renders the Scan screen to PNG files, which the CI job uploads with the design gallery (`design-gallery` artifact),
/// to compare with `design/screenshots/pearl-101/light-1-scan-collections.png` of the Android app. The folder is
/// `$FOILARK_SHOTS_DIR` (CI passes it as `TEST_RUNNER_FOILARK_SHOTS_DIR`), else `$TMPDIR/foilark-shots`.
///
/// No card art is in the repository: the camera picture is `ScanSyntheticPicture`, and the scans come from the scripted
/// `PreviewScanEngine` through the real pipeline, decider and view model. `ImageRenderer` draws no scroll views, so the
/// tray is laid out at its full height (`scrollable: false`).
@MainActor
final class ScanScreenshotTests: XCTestCase {
    private enum Device {
        case iPhone, iPad

        var size: CGSize {
            switch self {
            case .iPhone: CGSize(width: 393, height: 852)
            case .iPad: CGSize(width: 834, height: 1112)
            }
        }
    }

    private var clock = ScanTestClock()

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

    private func settings(introSeen: Bool = false) -> AppSettingsStore {
        let settings = AppSettingsStore(defaults: UserDefaults(suiteName: "ScanScreenshotTests.\(UUID())")!)
        settings.priceSource = .cardmarket
        settings.scanIntroSeen = introSeen
        settings.firstGoalDone = true
        return settings
    }

    private func model(
        engine: PreviewScanEngine = PreviewScanEngine(), store: PreviewScanStore = PreviewScanStore(),
        packs: PreviewScanPacks? = nil, settings: AppSettingsStore? = nil
    ) async -> ScanViewModel {
        let clock = clock
        // A real (in-memory) collection store, so the "Scanning into" chip is on as in the app.
        let collections = (try? inMemoryDatabase()).map { GRDBCollectionStore(database: $0) }
        let model = ScanViewModel(
            services: ScanServices(scans: store, reviewQueue: store, collections: collections, prices: PreviewScanPrices(),
                                   milestones: store),
            settings: settings ?? self.settings(), packs: packs ?? PreviewScanPacks(load: .loaded(engine)),
            pipeline: ScanPipeline(clock: { clock.now }), sessionId: "shots"
        )
        await model.loadEngine()
        return model
    }

    private func frame(_ model: ScanViewModel, after milliseconds: Int64 = 100) async {
        clock.advance(milliseconds)
        await model.analyze(ScanFrame(width: ScanSamples.frameWidth, height: ScanSamples.frameHeight))
    }

    /// Scans `card`: the table empty for a moment, then the card held still until it is decided.
    private func scan(_ model: ScanViewModel, _ engine: PreviewScanEngine, _ card: RefCard, reading: Bool = true) async {
        engine.show(PreviewScanEngine.nothing)
        await frame(model, after: 1_000)
        var shot = PreviewScanEngine.held(card)
        if !reading { shot.reading = nil }
        engine.show(shot)
        await frame(model)
        for _ in 0..<(reading ? 2 : 3) { await frame(model, after: reading ? 100 : 1_000) }
        await model.settle()
    }

    private func render(
        _ name: String, model: ScanViewModel, scheme: ColorScheme, device: Device = .iPhone,
        textSize: DynamicTypeSize = .large, camera: ScanCameraStatus = ScanCameraStatus(hasTorch: true),
        picture: Quad? = ScanSamples.heldQuad, halo: Double? = nil
    ) throws {
        var actions = ScanActions()
        actions.openLab = {}
        let screen = ScanScreen(model: model, camera: camera, actions: actions, scrollable: false, staticHalo: halo) {
            ScanSyntheticPicture(quad: picture)
        }
        let page = screen
            .frame(width: device.size.width, height: device.size.height, alignment: .top)
            .clipped()
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, textSize)
            .environment(\.horizontalSizeClass, device == .iPad ? .regular : .compact)
        let renderer = ImageRenderer(content: page)
        renderer.scale = 2
        renderer.proposedSize = ProposedViewSize(device.size)
        let image = try XCTUnwrap(renderer.uiImage, "\(name): nothing rendered")
        XCTAssertEqual(image.size.width, device.size.width, accuracy: 1)
        let data = try XCTUnwrap(image.pngData())
        let url = try shotsDirectory().appendingPathComponent("scan-\(name).png")
        try data.write(to: url)
        print("[scan] wrote \(url.path) (\(Int(image.size.width))x\(Int(image.size.height)) pt)")
    }

    // MARK: The Android shot: the first visit, no card in the frame yet

    func testRenderFirstVisitLight() async throws {
        let engine = PreviewScanEngine(shot: PreviewScanEngine.nothing)
        let model = await model(engine: engine)
        await frame(model)
        XCTAssertEqual(.looking, model.viewfinder.hint)
        try render("intro-light", model: model, scheme: .light, picture: nil)
    }

    func testRenderFirstVisitDark() async throws {
        let engine = PreviewScanEngine(shot: PreviewScanEngine.nothing)
        let model = await model(engine: engine)
        await frame(model)
        try render("intro-dark", model: model, scheme: .dark, picture: nil)
    }

    // MARK: The €20 reveal (#168)

    private func revealModel() async -> ScanViewModel {
        let engine = PreviewScanEngine()
        let model = await model(engine: engine, settings: settings(introSeen: true))
        await scan(model, engine, ScanSamples.pikachu)
        await scan(model, engine, ScanSamples.charizard)
        return model
    }

    func testRenderRevealLight() async throws {
        let model = await revealModel()
        XCTAssertEqual(.done, model.viewfinder.hint)
        XCTAssertTrue(try XCTUnwrap(model.hit).isValuable(.cardmarket))
        try render("reveal-light", model: model, scheme: .light, halo: 0.8)
    }

    func testRenderRevealDark() async throws {
        try render("reveal-dark", model: await revealModel(), scheme: .dark, halo: 0.8)
    }

    func testRenderRevealLargeText() async throws {
        try render("reveal-light-xxxl", model: await revealModel(), scheme: .light, textSize: .xxxLarge)
    }

    func testRenderRevealIPad() async throws {
        try render("reveal-ipad-light", model: await revealModel(), scheme: .light, device: .iPad, halo: 0.8)
    }

    // MARK: A queued card, the review badge and the first goal

    func testRenderQueuedWithGoalLight() async throws {
        let engine = PreviewScanEngine()
        let store = PreviewScanStore(ownedBefore: 2)
        let settings = AppSettingsStore(defaults: UserDefaults(suiteName: "ScanScreenshotTests.\(UUID())")!)
        settings.priceSource = .cardmarket
        let model = await model(engine: engine, store: store, settings: settings)
        let task = Task { await model.run() }
        defer { task.cancel() }
        await scan(model, engine, ScanSamples.charizard)
        await scan(model, engine, ScanSamples.bulbasaur, reading: false)
        let deadline = ContinuousClock.now + .seconds(5)
        while model.reviewCount != 1 || model.firstGoal != .progress(cards: 3) {
            if ContinuousClock.now > deadline { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(.queued, model.viewfinder.hint)
        try render("queued-light", model: model, scheme: .light)
    }

    // MARK: States instead of the camera

    func testRenderPackWaitLight() async throws {
        let packs = PreviewScanPacks(load: .noLanguages(broken: []), pending: ["en"],
                                     sync: PackSyncState(running: true, progress: ["en": .downloading(done: 12_000_000, total: 38_000_000)]))
        try render("packs-light", model: await model(packs: packs), scheme: .light)
    }

    func testRenderPackWaitDark() async throws {
        let packs = PreviewScanPacks(load: .noLanguages(broken: ["de"]), pending: [], sync: PackSyncState())
        try render("nolanguages-dark", model: await model(packs: packs), scheme: .dark)
    }

    func testRenderPermissionLight() async throws {
        try render("permission-light", model: await model(), scheme: .light, camera: ScanCameraStatus(permission: .notDetermined))
    }

    func testRenderCameraProblemDark() async throws {
        let engine = PreviewScanEngine(shot: PreviewScanEngine.nothing)
        let model = await model(engine: engine)
        await frame(model)
        try render("camera-in-use-dark", model: model, scheme: .dark, camera: ScanCameraStatus(problem: .inUse, hasTorch: true), picture: nil)
    }
}
