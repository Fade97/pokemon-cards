// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import CoreVideo
import FoilarkCore
import XCTest

@testable import Foilark

/// The Lab's view model with a fake engine: loading, the live gate and stability, photos (one pass, two-pass, the guide),
/// the switches, finish bursts, the CPU/GPU switch and the real-photo run.
@MainActor
final class LabViewModelTests: XCTestCase {
    private var engine: FakeLabEngine!
    private var loads = 0

    private func makeModel(
        engine: FakeLabEngine? = nil, step: Int64 = 100, failing: Bool = false, bursts: URL? = nil, photos: URL? = nil
    ) throws -> LabViewModel {
        self.engine = engine ?? FakeLabEngine()
        let clock = LabTestClock(step: step)
        loads = 0
        let temporary = try labTemporaryDirectory(self)
        return LabViewModel(
            loader: { [unowned self] in
                loads += 1
                if failing { throw LabEngineError.noPacks }
                return self.engine
            },
            photosDirectory: photos ?? temporary.appendingPathComponent("photos"),
            burstsDirectory: bursts ?? temporary.appendingPathComponent("bursts"),
            deviceName: "iPhone-test", appVersion: "0.1.0 (1)",
            clock: { clock.tick() }
        )
    }

    private func started(
        engine: FakeLabEngine? = nil, step: Int64 = 100, bursts: URL? = nil, photos: URL? = nil
    ) async throws -> LabViewModel {
        let model = try makeModel(engine: engine, step: step, bursts: bursts, photos: photos)
        await model.start()
        return model
    }

    private func frame(_ model: LabViewModel, area: PixelRect? = nil) async {
        let buffer = ScanPixelBuffer(value: ScanPixelBuffer.make(width: 640, height: 480)!)
        await model.analyze(buffer, area: area ?? PixelRect(x: 40, y: 20, width: 560, height: 440))
    }

    // MARK: Loading

    func testLoadsTheEngineOnceAndReadsTheLanguages() async throws {
        let model = try makeModel()
        XCTAssertEqual(model.engineState, .loading)
        await model.start()
        await model.start()
        XCTAssertEqual(loads, 1)
        XCTAssertEqual(model.engineState, .ready(LabFixtures.info()))
        XCTAssertEqual(model.availableLanguages, ["de", "en"])
        XCTAssertEqual(model.languages, ["de", "en"])
        XCTAssertNil(model.languageFilter())
        XCTAssertEqual(model.detector, .learned)
        XCTAssertEqual(model.minScore, 0.10, accuracy: 1e-9)
    }

    func testWithoutTheLearnedDetectorTheClassicOneIsUsed() async throws {
        let model = try await started(engine: FakeLabEngine(info: LabFixtures.info(learned: false)))
        XCTAssertEqual(model.detector, .classic)
        XCTAssertEqual(model.minScore, defaultMinOutlineScore, accuracy: 1e-9)
    }

    func testANewPackSnapshotLoadsTheEngineAgain() async throws {
        let model = try makeModel()
        await model.start(packsKey: "en-1")
        await model.start(packsKey: "en-1")
        XCTAssertEqual(loads, 1)
        // A language added while the Lab is open.
        await model.start(packsKey: "en-1,de-1")
        XCTAssertEqual(loads, 2)
    }

    func testAFailedLoadIsShown() async throws {
        let model = try makeModel(failing: true)
        await model.start()
        XCTAssertEqual(model.engineState, .failed("no usable language pack"))
        await frame(model) // nothing to run on: no crash, no state
        XCTAssertNil(model.live.result)
    }

    // MARK: Switches

    func testDetectorSwitchResetsTheMinimumScoreToItsScale() async throws {
        let model = try await started()
        model.minScore = 0.2
        model.setDetector(.classic)
        XCTAssertEqual(model.minScore, defaultMinOutlineScore, accuracy: 1e-9)
        model.setDetector(.learned)
        XCTAssertEqual(model.minScore, 0.10, accuracy: 1e-9)
    }

    func testAtLeastOneLanguageStaysOn() async throws {
        let model = try await started()
        model.toggleLanguage("en")
        XCTAssertEqual(model.languages, ["de"])
        XCTAssertEqual(model.languageFilter(), ["de"])
        model.toggleLanguage("de") // the last one stays
        XCTAssertEqual(model.languages, ["de"])
        model.toggleLanguage("en")
        XCTAssertEqual(model.languages, ["de", "en"])
        XCTAssertNil(model.languageFilter())
    }

    // MARK: Live

    func testLiveFrameIsGatedThenIdentifiedAndBecomesStable() async throws {
        let model = try await started()
        await frame(model)
        // The first outline has no earlier one to compare with.
        XCTAssertEqual(model.live.gate, .moving)
        XCTAssertNil(model.live.result)
        XCTAssertEqual(model.live.frameWidth, 640)
        XCTAssertNotNil(model.live.outline)
        XCTAssertTrue(model.live.outdated)
        XCTAssertTrue(engine.identifyCalls.isEmpty)

        await frame(model)
        XCTAssertEqual(model.live.gate, .accepted)
        XCTAssertEqual(model.live.result?.best.card.key, "de/30th-008")
        XCTAssertFalse(model.live.stable, "one identified frame is not stable yet")
        XCTAssertFalse(model.live.outdated)
        XCTAssertGreaterThan(model.live.framesPerSecond, 0)
        XCTAssertEqual(engine.identifyCalls.last?.twoPass, false, "live never runs two passes")

        await frame(model)
        await frame(model)
        XCTAssertTrue(model.live.stable)
    }

    func testLiveSearchesTheGivenAreaWithTheChosenDetectorAndSwitches() async throws {
        let model = try await started()
        let area = PixelRect(x: 10, y: 20, width: 300, height: 400)
        model.setDetector(.classic)
        model.readNumber = false
        model.toggleLanguage("en")
        await frame(model, area: area)
        await frame(model, area: area)
        XCTAssertEqual(engine.detectCalls.last, FakeLabEngine.Detect(width: 640, area: area, kind: .classic))
        let call = try XCTUnwrap(engine.identifyCalls.last)
        XCTAssertFalse(call.readNumber)
        XCTAssertEqual(call.languages, ["de"])
    }

    func testALowOutlineScoreIsGated() async throws {
        let engine = FakeLabEngine()
        engine.detection = { _, _ in LabFixtures.detection(score: 0.05) }
        let model = try await started(engine: engine)
        await frame(model)
        XCTAssertEqual(model.live.gate, .lowScore(0.05))
        XCTAssertTrue(model.live.outdated)
        XCTAssertEqual(
            LabText.status(engine: model.engineState, live: model.live, still: nil, paused: false, minSimilarity: 0.45),
            "Outline unsure (score 0.05): place one card in the frame, filling most of it"
        )
    }

    func testNoOutlineFoundIsShown() async throws {
        let engine = FakeLabEngine()
        engine.detection = { _, _ in nil }
        let model = try await started(engine: engine)
        await frame(model)
        XCTAssertEqual(model.live.gate, .noOutline)
        XCTAssertNil(model.live.outline)
    }

    func testAWeakMatchKeepsTheLastCardAndSaysSo() async throws {
        let engine = FakeLabEngine()
        let tooWeak = LockedFlag()
        engine.resolve = { frame, _ in
            LabFixtures.result(similarity: tooWeak.value ? 0.3 : 0.9, width: frame.width, height: frame.height)
        }
        let model = try await started(engine: engine)
        await frame(model)
        await frame(model)
        XCTAssertNotNil(model.live.result)
        tooWeak.value = true
        await frame(model)
        XCTAssertEqual(try XCTUnwrap(model.live.noMatchSimilarity), 0.3, accuracy: 1e-6)
        XCTAssertNotNil(model.live.result, "the last identified card stays, dimmed")
        XCTAssertTrue(model.live.outdated)
        XCTAssertEqual(
            LabText.status(engine: model.engineState, live: model.live, still: nil, paused: false, minSimilarity: 0.45),
            "No match (best 0.30, needs 0.45)"
        )
    }

    func testALowerMinimumSimilarityShowsTheWeakMatch() async throws {
        let engine = FakeLabEngine()
        engine.resolve = { frame, _ in LabFixtures.result(similarity: 0.3, width: frame.width, height: frame.height) }
        let model = try await started(engine: engine)
        model.minSimilarity = 0.2
        await frame(model)
        await frame(model)
        XCTAssertEqual(model.live.result?.best.card.key, "de/30th-008")
        XCTAssertNil(model.live.noMatchSimilarity)
    }

    func testPausedAndStillFramesAreNotAnalysed() async throws {
        let model = try await started()
        model.setPaused(true)
        await frame(model)
        XCTAssertTrue(engine.detectCalls.isEmpty)
        model.setPaused(false)
        model.present(still: LabStillState(photo: LabFixtures.image(width: 64, height: 48), result: nil, savedTo: nil, error: nil, usedGuide: false))
        await frame(model)
        XCTAssertTrue(engine.detectCalls.isEmpty)
        model.backToLive()
        await frame(model)
        XCTAssertEqual(engine.detectCalls.count, 1)
    }

    // MARK: Photos

    func testAPhotoRunsOnePassWithoutAGuide() async throws {
        let model = try await started()
        model.twoPass = false
        await model.recognize(image: LabFixtures.image(width: 800, height: 600))
        let still = try XCTUnwrap(model.still)
        XCTAssertNil(still.error)
        XCTAssertFalse(still.usedGuide)
        XCTAssertEqual(still.result?.frameWidth, 800)
        XCTAssertEqual(engine.detectCalls, [FakeLabEngine.Detect(width: 800, area: nil, kind: .learned)])
        XCTAssertEqual(engine.identifyCalls.map(\.twoPass), [false])
        XCTAssertEqual(engine.identifyCalls.first?.readNumber, true)
    }

    func testAPhotoGetsTwoPassesWithTheLearnedOutline() async throws {
        let model = try await started()
        await model.recognize(image: LabFixtures.image(width: 800, height: 600))
        XCTAssertEqual(engine.identifyCalls.map(\.twoPass), [true])
        XCTAssertEqual(model.still?.result?.secondPass, true)
    }

    func testTheClassicOutlineKeepsAPhotoOnOnePass() async throws {
        let model = try await started()
        model.setDetector(.classic)
        XCTAssertTrue(model.twoPass)
        await model.recognize(image: LabFixtures.image(width: 800, height: 600))
        XCTAssertEqual(engine.identifyCalls.map(\.twoPass), [false])
    }

    func testAPhotoFromBytesIsDecodedAndShrunk() async throws {
        let model = try await started()
        let data = try XCTUnwrap(LabJPEG.data(LabFixtures.image(width: 3_000, height: 2_000), quality: 0.8))
        await model.recognize(imageData: data)
        XCTAssertEqual(model.still?.photo.width, 2_048)
        await model.recognize(imageData: Data("nope".utf8)) // not an image: the photo before stays
        XCTAssertEqual(model.still?.photo.width, 2_048)
    }

    func testAnEngineErrorOnAPhotoIsShownAsTheMessage() async throws {
        let engine = FakeLabEngine()
        engine.failIdentify = true
        let model = try await started(engine: engine)
        await model.recognize(image: LabFixtures.image(width: 800, height: 600))
        let still = try XCTUnwrap(model.still)
        XCTAssertNil(still.result)
        XCTAssertNotNil(still.error)
    }

    func testBackToLiveDropsThePhoto() async throws {
        let model = try await started()
        await model.recognize(image: LabFixtures.image(width: 800, height: 600))
        XCTAssertNotNil(model.still)
        model.backToLive()
        XCTAssertNil(model.still)
    }

    func testTheShutterUsesTheLiveFrameAndItsGuideAndCanSaveIt() async throws {
        let directory = try labTemporaryDirectory(self)
        let photos = directory.appendingPathComponent("LabPhotos")
        let model = try await started(photos: photos)
        await model.capture() // no live frame yet
        XCTAssertNil(model.still)

        await frame(model)
        model.saveCaptures = true
        await model.capture()
        let still = try XCTUnwrap(model.still)
        XCTAssertTrue(still.usedGuide)
        XCTAssertEqual(
            engine.detectCalls.last,
            FakeLabEngine.Detect(width: 640, area: ScanGuide.forFrame(width: 640, height: 480).searchArea, kind: .learned)
        )
        let saved = try XCTUnwrap(still.savedTo)
        XCTAssertTrue(saved.hasPrefix("LabPhotos/card-") && saved.hasSuffix(".jpg"), saved)
        let files = try FileManager.default.contentsOfDirectory(atPath: photos.path)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(LabText.format("scan_lab_saved", saved), "Saved to \(saved)")
    }

    // MARK: Finish bursts

    /// Frames of one stable card, 250 ms apart (the recorder wants 200 ms between frames).
    private func stableCard(_ model: LabViewModel) async {
        for _ in 0..<5 { await frame(model) }
    }

    func testABurstNeedsAStableCard() async throws {
        let model = try await started(step: 250, bursts: try labTemporaryDirectory(self).appendingPathComponent("bursts"))
        model.startBurst()
        XCTAssertNil(model.burst.recording)
        await frame(model)
        model.startBurst()
        XCTAssertNil(model.burst.recording, "one frame is not stable")
    }

    func testABurstRecordsTheFramesAndWritesBurstJson() async throws {
        let bursts = try labTemporaryDirectory(self).appendingPathComponent("bursts")
        let model = try await started(step: 250, bursts: bursts)
        model.setBurstLabels(BurstLabels(finish: .holo, holder: .toploader, light: .daylight))
        model.setTorch(true)
        await stableCard(model)
        XCTAssertTrue(model.live.stable)
        model.startBurst()
        XCTAssertEqual(model.burst.recording, 0)
        XCTAssertEqual(model.burst.card, "de/30th-008")

        for _ in 0..<12 where model.burst.recording != nil { await frame(model) }
        XCTAssertNil(model.burst.recording)
        XCTAssertEqual(model.burst.saved, 1)
        XCTAssertNil(model.burst.error)

        let folders = try FileManager.default.contentsOfDirectory(atPath: bursts.path)
        XCTAssertEqual(folders.count, 1)
        let folder = try XCTUnwrap(folders.first)
        XCTAssertTrue(folder.hasSuffix("-de-30th-008"), folder)
        let files = try FileManager.default.contentsOfDirectory(atPath: bursts.appendingPathComponent(folder).path).sorted()
        XCTAssertEqual(files.count, 1 + 2 * BurstRecorder.defaultFrames)
        XCTAssertTrue(files.contains("burst.json") && files.contains("frame-07.jpg") && files.contains("crop-07.jpg"))
        XCTAssertEqual(model.lastBurstFiles.map(\.lastPathComponent), files)

        let data = try Data(contentsOf: bursts.appendingPathComponent(folder).appendingPathComponent("burst.json"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["format"] as? Int, 1)
        XCTAssertEqual(json["cardId"] as? String, "30th-008")
        XCTAssertEqual(json["lang"] as? String, "de")
        XCTAssertEqual(["finish", "holder", "light"].compactMap { json[$0] as? String }, ["holo", "toploader", "daylight"])
        XCTAssertEqual(json["torch"] as? Bool, true)
        XCTAssertEqual(json["device"] as? String, "iPhone-test")
        XCTAssertEqual(json["app"] as? String, "0.1.0 (1)")
        XCTAssertEqual(json["id"] as? String, folder)
        let frames = try XCTUnwrap(json["frames"] as? [[String: Any]])
        XCTAssertEqual(frames.count, BurstRecorder.defaultFrames)
        XCTAssertEqual(frames.first?["atMs"] as? Int, 0)
        XCTAssertEqual(frames.first?["width"] as? Int, 640)
        XCTAssertEqual(
            frames.first?["quad"] as? [[Double]], [[200, 60], [420, 60], [420, 360], [200, 360]]
        )
    }

    func testBurstFolderNamesKeepOnlySafeCharacters() {
        XCTAssertEqual(LabViewModel.fileSafe("sv03.5-006"), "sv03.5-006")
        XCTAssertEqual(LabViewModel.fileSafe("SV-P 001/x"), "SV-P_001_x")
        XCTAssertEqual(LabViewModel.fileSafe("é_1"), "__1")
    }

    func testCancellingABurstRemovesItsFiles() async throws {
        let bursts = try labTemporaryDirectory(self).appendingPathComponent("bursts")
        let model = try await started(step: 250, bursts: bursts)
        await stableCard(model)
        model.startBurst()
        await frame(model)
        XCTAssertGreaterThan(model.burst.recording ?? 0, 0)
        model.cancelBurst()
        XCTAssertNil(model.burst.recording)
        XCTAssertEqual(model.burst.saved, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: bursts.path), [])
        // The next frames record nothing.
        await frame(model)
        XCTAssertNil(model.burst.recording)
    }

    // MARK: CPU and GPU

    func testGpuStartsTheMetalUpgradeAndShowsTheBackendOnceItIsSettled() async throws {
        let model = try await started()
        XCTAssertEqual(model.backendPreference, .gpu)
        try await labEventually("the Metal upgrade did not settle") { model.backend == .metal && !model.metalPending }
        XCTAssertEqual(engine.upgradeStarted, 1)
        XCTAssertEqual(
            LabText.backendLine(backend: model.backend, preference: model.backendPreference, pending: false, reason: nil),
            "Running on Metal"
        )
    }

    func testAMetalUpgradeThatWasNotUsedSaysWhy() async throws {
        let engine = FakeLabEngine()
        engine.backend = .cpu
        engine.metalReason = "ops not supported"
        let model = try await started(engine: engine)
        try await labEventually { !model.metalPending }
        XCTAssertEqual(model.backend, .cpu)
        XCTAssertEqual(
            LabText.backendLine(backend: .cpu, preference: .gpu, pending: false, reason: model.metalReason),
            "Metal not used: ops not supported"
        )
        XCTAssertEqual(
            LabText.backendLine(backend: .cpu, preference: .gpu, pending: true, reason: nil),
            "Compiling the Metal embedder, running on CPU meanwhile"
        )
    }

    func testSwitchingToTheCpuLoadsAFreshEngine() async throws {
        let model = try await started()
        try await labEventually { model.backend == .metal }
        await model.setBackendPreference(.cpu)
        XCTAssertEqual(loads, 2, "an engine cannot go back from Metal")
        XCTAssertEqual(model.backendPreference, .cpu)
        XCTAssertEqual(model.backend, .cpu)
        XCTAssertFalse(model.metalPending)
        XCTAssertEqual(engine.upgradeStarted, 1, "no second upgrade on the CPU choice")

        await model.setBackendPreference(.gpu)
        XCTAssertEqual(loads, 2)
        try await labEventually { model.backend == .metal }
        XCTAssertEqual(engine.upgradeStarted, 2)
    }

    // MARK: Real photos

    func testTheRealPhotoRunWritesTheResultsFile() async throws {
        let model = try await started()
        let directory = try labTemporaryDirectory(self)
        try labWritePhotos(
            [("a.jpg", 640, 480, ["de/30th:008"]), ("b.jpg", 800, 600, ["de/30th:008"])], into: directory
        )
        model.chooseFolder(directory)
        XCTAssertEqual(model.evalFolder?.labels.map(\.file), ["a.jpg", "b.jpg"])
        XCTAssertNil(model.evalError)
        model.twoPass = false
        model.runEvaluation()
        XCTAssertTrue(model.evalState.isRunning)
        try await labEventually("the run did not finish") {
            if case .finished = model.evalState { return true }
            return false
        }
        guard case let .finished(report) = model.evalState else { return XCTFail("not finished") }
        XCTAssertEqual(report.fileName, "results.json")
        XCTAssertEqual(report.meta.device, "iPhone-test")
        XCTAssertEqual(report.meta.model, "mnv3_256_prod_f16-test")
        XCTAssertTrue(["CPU", "Metal"].contains(report.meta.backend), report.meta.backend)
        XCTAssertEqual(report.configs, ["LEARNED", "LEARNED+de", "CLASSIC", "CLASSIC+de"])
        XCTAssertEqual(report.summary["CLASSIC"]?.right, 2)

        // Shared from a temporary file, and kept next to the photos like Android's `results.json`.
        let file = try XCTUnwrap(model.resultsFile)
        XCTAssertEqual(file.lastPathComponent, "results.json")
        XCTAssertEqual(try Data(contentsOf: file), try report.jsonData())
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("results.json").path))
    }

    func testAFolderWithoutLabelsIsRefused() async throws {
        let model = try await started()
        model.chooseFolder(try labTemporaryDirectory(self))
        XCTAssertNil(model.evalFolder)
        XCTAssertEqual(model.evalError, "the folder has no labels.json")
        model.runEvaluation()
        XCTAssertFalse(model.evalState.isRunning)
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false

    var value: Bool {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
