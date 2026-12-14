// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import FoilarkCore
import XCTest

@testable import Foilark

/// `labels.json`, the accuracy aggregation, the results JSON and a whole run through the Lab pipeline with a fake engine
/// on synthetic images (the iOS counterpart of Android's `RealPhotoTest`, without a model).
final class LabEvaluationTests: XCTestCase {
    // MARK: labels.json

    func testKeyFormat() throws {
        let key = try XCTUnwrap(LabLabelKey("de/30th:008"))
        XCTAssertEqual([key.lang, key.setId, key.localId], ["de", "30th", "008"])
        XCTAssertEqual(key.key, "de/30th:008")
        let dotted = try XCTUnwrap(LabLabelKey("en/sv03.5:006"))
        XCTAssertEqual([dotted.lang, dotted.setId, dotted.localId], ["en", "sv03.5", "006"])
        // Collector numbers of promos and trainer galleries keep what they have.
        XCTAssertEqual(LabLabelKey("en/swsh12tg:TG05")?.localId, "TG05")
        XCTAssertEqual(LabLabelKey("en/svp:SV-P 001")?.localId, "SV-P 001")
        XCTAssertEqual(LabLabelKey(" de/30th:008\n")?.key, "de/30th:008")
        for bad in ["", "de-30th:008", "de/30th", "de/30th:", "de/:008", "/30th:008", ":", "de/30th-008"] {
            XCTAssertNil(LabLabelKey(bad), bad)
        }
    }

    func testKeyOfACardIsLanguageSetAndLocalId() {
        // The collector number as printed in the pack, not normalized: "008" is not "8" (Android compares as written).
        XCTAssertEqual(LabLabelKey.key(of: LabFixtures.card(lang: "de", setId: "30th", localId: "008")), "de/30th:008")
    }

    func testParsesALabelsFile() throws {
        let json = """
        {"b.jpg": ["de/30th:009", "en/30th:009"], "a.jpg": ["de/30th:008"], "c.jpg": "fr/base1:4"}
        """
        let entries = try LabPhotoFolder.parseLabels(Data(json.utf8))
        // Sorted by file name, so a run is the same on every start; one key instead of a list is fine.
        XCTAssertEqual(entries.map(\.file), ["a.jpg", "b.jpg", "c.jpg"])
        XCTAssertEqual(entries[0].accepted, ["de/30th:008"])
        XCTAssertEqual(entries[1].accepted, ["de/30th:009", "en/30th:009"])
        XCTAssertEqual(entries[2].accepted, ["fr/base1:4"])
    }

    func testRejectsALabelsFileThatWouldSilentlyCountEverythingWrong() {
        func parse(_ json: String) -> LabLabelsError? {
            do {
                _ = try LabPhotoFolder.parseLabels(Data(json.utf8))
                return nil
            } catch {
                return error as? LabLabelsError
            }
        }
        XCTAssertEqual(parse("not json"), .notJson)
        XCTAssertEqual(parse("[\"de/30th:008\"]"), .notAnObject)
        XCTAssertEqual(parse("{}"), .noPhotos)
        XCTAssertEqual(parse("{\"a.jpg\": []}"), .badEntry(file: "a.jpg"))
        XCTAssertEqual(parse("{\"a.jpg\": 7}"), .badEntry(file: "a.jpg"))
        XCTAssertEqual(parse("{\"a.jpg\": [\"de-30th-008\"]}"), .badKey(file: "a.jpg", key: "de-30th-008"))
    }

    /// `labels.json` comes from the user's Files: it may only name images directly in the picked folder (review d5b).
    func testOnlyImagesDirectlyInTheFolderAreAccepted() {
        func parse(_ name: String) -> LabLabelsError? {
            let json = try! JSONSerialization.data(withJSONObject: [name: "de/30th:008"])
            do {
                _ = try LabPhotoFolder.parseLabels(json)
                return nil
            } catch {
                return error as? LabLabelsError
            }
        }
        XCTAssertNil(parse("IMG_0001.JPG"))
        XCTAssertNil(parse("photo 2.heic"))
        for name in ["../secret.jpg", "sub/a.jpg", "/etc/a.png", ".hidden.jpg", "..", "notes.txt", "a.jpg/..", "a\\b.jpg", "noextension"] {
            XCTAssertEqual(parse(name), .badFileName(file: name), name)
        }
        let folder = LabPhotoFolder(url: URL(fileURLWithPath: "/tmp/photos"), labels: [], missing: [])
        XCTAssertEqual(folder.fileURL("a.jpg")?.path, "/tmp/photos/a.jpg")
        XCTAssertNil(folder.fileURL("../a.jpg"))
    }

    func testFolderListsWhatIsMissing() throws {
        let directory = try labTemporaryDirectory(self)
        try Data("x".utf8).write(to: directory.appendingPathComponent("a.jpg"))
        try JSONSerialization.data(withJSONObject: ["a.jpg": ["de/30th:008"], "gone.jpg": ["de/30th:009"]])
            .write(to: directory.appendingPathComponent("labels.json"))
        let folder = try LabPhotoFolder.load(url: directory)
        XCTAssertEqual(folder.labels.map(\.file), ["a.jpg", "gone.jpg"])
        XCTAssertEqual(folder.missing, ["gone.jpg"])
        XCTAssertEqual(folder.name, directory.lastPathComponent)

        let empty = try labTemporaryDirectory(self)
        XCTAssertThrowsError(try LabPhotoFolder.load(url: empty)) {
            XCTAssertEqual($0 as? LabLabelsError, .missingLabels)
        }
    }

    // MARK: Aggregation

    private func row(
        _ file: String, correct: Bool, top3: Bool? = nil, similarity: Double = 0.8, secondPass: Bool = false,
        detect: Int = 10, total: Int = 100, error: String? = nil
    ) -> LabEvalRow {
        LabEvalRow(
            detector: "LEARNED", file: file, best: "de/x", bestLabel: "de/x:1", similarity: similarity, correct: correct,
            top3: top3 ?? correct, score: 0.5, secondPass: secondPass, totalMs: total, detectMs: detect, embedMs: 30,
            knnMs: 5, ocrMs: 0, number: nil, error: error
        )
    }

    func testAggregatesTop1Top3AndShown() {
        let rows = [
            row("a", correct: true, similarity: 0.9),
            row("b", correct: false, top3: true, similarity: 0.7),
            row("c", correct: false, top3: false, similarity: 0.6),
            row("d", correct: true, similarity: 0.3), // right, but below the minimum: not shown
        ]
        let summary = LabEvalSummary.aggregate(rows, photos: 5)
        XCTAssertEqual(summary.n, 5) // one photo of labels.json could not be decoded
        XCTAssertEqual(summary.evaluated, 4)
        XCTAssertEqual(summary.right, 2)
        XCTAssertEqual(summary.top3, 3)
        XCTAssertEqual(summary.shown, 3)
        XCTAssertEqual(summary.shownWrong, 2)
        XCTAssertEqual(summary.top1Rate, 0.5, accuracy: 1e-9)
        XCTAssertEqual(summary.top3Rate, 0.75, accuracy: 1e-9)
    }

    func testMediansAreTheUpperMedianLikeAndroid() {
        let rows = [10, 40, 20, 30].enumerated().map { index, ms in
            row("p\(index)", correct: true, detect: ms, total: ms * 10)
        }
        let summary = LabEvalSummary.aggregate(rows, photos: 4)
        // sorted()[size / 2]: [10, 20, 30, 40] → index 2.
        XCTAssertEqual(summary.medianDetectMs, 30)
        XCTAssertEqual(summary.medianTotalMs, 300)
        XCTAssertEqual(summary.medianEmbedMs, 30)
        XCTAssertEqual(summary.medianKnnMs, 5)
    }

    func testFailedPhotosAreLeftOutOfTheRatesAndNoPhotosIsAllZero() {
        let failed = row("x", correct: false, similarity: 0, error: "boom")
        let summary = LabEvalSummary.aggregate([row("a", correct: true), failed], photos: 2)
        XCTAssertEqual(summary.evaluated, 1)
        XCTAssertEqual(summary.top1Rate, 1, accuracy: 1e-9)
        let none = LabEvalSummary.aggregate([], photos: 3)
        XCTAssertEqual([none.right, none.shown, none.medianTotalMs, none.evaluated], [0, 0, 0, 0])
        XCTAssertEqual(none.top1Rate, 0)
        XCTAssertEqual(none.n, 3)
    }

    func testSecondPassKeptIsCounted() {
        let rows = [row("a", correct: true, secondPass: true), row("b", correct: true), row("c", correct: false, secondPass: true)]
        XCTAssertEqual(LabEvalSummary.aggregate(rows, photos: 3).secondPassKept, 2)
    }

    func testConfigurationNamesAndSets() {
        let both = LabEvaluator.configs(info: LabFixtures.info(languages: ["de", "en"]), twoPass: true)
        XCTAssertEqual(both.map(\.name), ["LEARNED+TWOPASS", "LEARNED+TWOPASS+de", "CLASSIC", "CLASSIC+de"])
        let onePass = LabEvaluator.configs(info: LabFixtures.info(languages: ["de", "en"]), twoPass: false)
        XCTAssertEqual(onePass.map(\.name), ["LEARNED", "LEARNED+de", "CLASSIC", "CLASSIC+de"])
        // Without the learned corner model only the classic outline; without German no German-only pass.
        let classicOnly = LabEvaluator.configs(info: LabFixtures.info(languages: ["en"], learned: false), twoPass: true)
        XCTAssertEqual(classicOnly.map(\.name), ["CLASSIC"])
        XCTAssertEqual(LabEvalConfig(detector: .learned, twoPass: false, languages: ["de", "en"]).name, "LEARNED+de+en")
    }

    // MARK: A run

    /// Three photos told apart by their width: 640 → right with a strong match; 800 → the wrong best card with the right
    /// one second; 1000 → right but too weak to be shown.
    private func fakeEngine(languages: [String] = ["de", "en"], learned: Bool = true) -> FakeLabEngine {
        let engine = FakeLabEngine(info: LabFixtures.info(languages: languages, learned: learned))
        engine.resolve = { frame, twoPass in
            let right = LabFixtures.card(localId: "008")
            let other = LabFixtures.card(localId: "009")
            switch frame.width {
            case 640: return LabFixtures.result(best: right, similarity: 0.9, width: frame.width, height: frame.height, secondPass: twoPass)
            case 800:
                return LabFixtures.result(
                    best: other, similarity: 0.8, others: [right, LabFixtures.card(localId: "010")], width: frame.width,
                    height: frame.height, secondPass: twoPass
                )
            default:
                return LabFixtures.result(
                    best: LabFixtures.card(lang: "en", setId: "sv", localId: "001"), similarity: 0.3, width: frame.width,
                    height: frame.height, secondPass: twoPass
                )
            }
        }
        return engine
    }

    private func meta() -> LabEvalMeta {
        LabEvalMeta(
            device: "iPhone16,2", os: "iOS 26.1", app: "0.1.0 (7)", model: "mnv3-test", cards: 4_200, backend: "Metal",
            twoPass: true, readNumber: false, folder: "", photos: 0, createdAt: "2026-12-13T12:00:00Z"
        )
    }

    private func photos(in directory: URL) throws -> LabPhotoFolder {
        try labWritePhotos(
            [
                ("a.jpg", 640, 480, ["de/30th:008"]),
                ("b.jpg", 800, 600, ["de/30th:008"]),
                ("c.jpg", 1_000, 700, ["en/sv:001"]),
            ],
            into: directory
        )
    }

    func testRunsEveryPhotoUnderEveryConfiguration() async throws {
        let directory = try labTemporaryDirectory(self)
        let folder = try photos(in: directory)
        let engine = fakeEngine()
        let report = try await LabEvaluator.run(engine: engine, folder: folder, options: .init(), meta: meta())

        XCTAssertEqual(report.configs, ["LEARNED+TWOPASS", "LEARNED+TWOPASS+de", "CLASSIC", "CLASSIC+de"])
        XCTAssertEqual(report.rows.count, 3 * 4)
        XCTAssertEqual(report.skipped, [])
        XCTAssertEqual(report.fileName, "results-twopass.json")
        XCTAssertEqual(report.meta.photos, 3)
        XCTAssertEqual(report.meta.folder, directory.lastPathComponent)

        let classic = try XCTUnwrap(report.summary["CLASSIC"])
        XCTAssertEqual(classic.n, 3)
        XCTAssertEqual(classic.right, 2)
        XCTAssertEqual(classic.top3, 3, "the right card is second for the 800 px photo")
        XCTAssertEqual(classic.shown, 2)
        XCTAssertEqual(classic.shownWrong, 1)
        XCTAssertEqual(classic.secondPassKept, 0, "the classic outline stays one pass")
        XCTAssertEqual(classic.top1Rate, 2.0 / 3, accuracy: 1e-3)
        XCTAssertEqual(classic.top3Rate, 1, accuracy: 1e-9)
        let learned = try XCTUnwrap(report.summary["LEARNED+TWOPASS"])
        XCTAssertEqual(learned.right, 2)
        XCTAssertEqual(learned.secondPassKept, 3, "the fake keeps the second pass")

        let rows = report.rows.filter { $0.detector == "CLASSIC" }
        XCTAssertEqual(rows.map(\.file), ["a.jpg", "b.jpg", "c.jpg"])
        XCTAssertEqual(rows.map(\.correct), [true, false, true])
        XCTAssertEqual(rows.map { $0.similarity >= 0.45 }, [true, true, false], "the third is right but not shown")
        XCTAssertEqual(rows[0].bestLabel, "de/30th:008")
        XCTAssertEqual(rows[0].best, "de/30th-008")
        XCTAssertEqual(rows[1].bestLabel, "de/30th:009")
        XCTAssertEqual(rows[0].detectMs, 12)
        XCTAssertEqual(rows[0].embedMs, 34)
        XCTAssertEqual(rows[0].knnMs, 5)
    }

    func testTheEngineGetsTheAppsPhotoPipelineSettings() async throws {
        let directory = try labTemporaryDirectory(self)
        let folder = try photos(in: directory)
        let engine = fakeEngine()
        _ = try await LabEvaluator.run(engine: engine, folder: folder, options: .init(twoPass: true, readNumber: false), meta: meta())

        // The guide area of the photo (Android: `ScanGuide.forFrame(...).searchArea`), both outlines.
        let detects = engine.detectCalls
        XCTAssertEqual(Set(detects.map(\.kind)), [.learned, .classic])
        for call in detects {
            let height = call.width == 640 ? 480 : call.width == 800 ? 600 : 700
            XCTAssertEqual(call.area, ScanGuide.forFrame(width: call.width, height: height).searchArea)
        }
        let identifies = engine.identifyCalls
        XCTAssertTrue(identifies.allSatisfy { !$0.readNumber }, "Android's run reads no numbers")
        XCTAssertEqual(Set(identifies.map(\.languages)), [nil, ["de"]])
        // Two passes for the learned outline only.
        XCTAssertEqual(identifies.filter(\.twoPass).count, 6)
        XCTAssertEqual(identifies.filter { !$0.twoPass }.count, 6)
        XCTAssertEqual(Set(identifies.map(\.width)), [640, 800, 1_000])
    }

    func testOnePassAndNumbersWhenAsked() async throws {
        let directory = try labTemporaryDirectory(self)
        let folder = try photos(in: directory)
        let engine = fakeEngine(languages: ["en"], learned: false)
        let report = try await LabEvaluator.run(
            engine: engine, folder: folder, options: .init(twoPass: true, readNumber: true), meta: meta()
        )
        XCTAssertEqual(report.configs, ["CLASSIC"])
        XCTAssertTrue(engine.identifyCalls.allSatisfy { $0.readNumber && !$0.twoPass })
    }

    func testAPhotoThatCannotBeDecodedIsSkippedAndAPhotoThatFailsIsAWrongRow() async throws {
        let directory = try labTemporaryDirectory(self)
        _ = try photos(in: directory)
        try Data("not an image".utf8).write(to: directory.appendingPathComponent("broken.jpg"))
        var labels = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("labels.json"))) as? [String: [String]]
        )
        labels["broken.jpg"] = ["de/30th:008"]
        labels["absent.jpg"] = ["de/30th:008"]
        try JSONSerialization.data(withJSONObject: labels).write(to: directory.appendingPathComponent("labels.json"))
        let folder = try LabPhotoFolder.load(url: directory)
        XCTAssertEqual(folder.missing, ["absent.jpg"])

        let engine = fakeEngine(languages: ["en"], learned: false)
        var report = try await LabEvaluator.run(engine: engine, folder: folder, options: .init(), meta: meta())
        XCTAssertEqual(report.skipped, ["absent.jpg", "broken.jpg"])
        XCTAssertEqual(report.summary["CLASSIC"]?.n, 5)
        XCTAssertEqual(report.summary["CLASSIC"]?.evaluated, 3)

        engine.failIdentify = true
        report = try await LabEvaluator.run(engine: engine, folder: folder, options: .init(), meta: meta())
        let failed = report.rows.filter { $0.detector == "CLASSIC" }
        XCTAssertEqual(failed.count, 3)
        XCTAssertTrue(failed.allSatisfy { $0.error != nil && !$0.correct && $0.best.isEmpty })
        XCTAssertEqual(report.summary["CLASSIC"]?.evaluated, 0)
    }

    func testProgressCountsPhotosAndCancellationStops() async throws {
        let directory = try labTemporaryDirectory(self)
        let folder = try photos(in: directory)
        let seen = ProgressLog()
        _ = try await LabEvaluator.run(
            engine: fakeEngine(), folder: folder, options: .init(), meta: meta(), progress: { done, total in seen.add(done, total) }
        )
        XCTAssertEqual(seen.values, [[1, 3], [2, 3], [3, 3]])

        let engine = fakeEngine()
        let runMeta = meta()
        let task = Task {
            try await LabEvaluator.run(engine: engine, folder: folder, options: .init(), meta: runMeta)
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("a cancelled run must throw")
        } catch is CancellationError {
        }
    }

    // MARK: The results file

    func testResultsJsonHasAndroidsShapeAndMore() async throws {
        let directory = try labTemporaryDirectory(self)
        let folder = try photos(in: directory)
        let report = try await LabEvaluator.run(engine: fakeEngine(), folder: folder, options: .init(), meta: meta())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: report.jsonData()) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["meta", "summary", "rows", "skipped"])

        let summary = try XCTUnwrap(object["summary"] as? [String: [String: Any]])
        XCTAssertEqual(Set(summary.keys), ["LEARNED+TWOPASS", "LEARNED+TWOPASS+de", "CLASSIC", "CLASSIC+de"])
        let classic = try XCTUnwrap(summary["CLASSIC"])
        // Android's keys, so `results.json` readers keep working ...
        for key in ["n", "right", "shown", "shownWrong", "medianDetectMs", "medianTotalMs", "secondPassKept"] {
            XCTAssertNotNil(classic[key] as? Int, key)
        }
        // ... and what the iPhone run adds.
        for key in ["top3", "evaluated", "medianEmbedMs", "medianKnnMs", "medianOcrMs"] {
            XCTAssertNotNil(classic[key] as? Int, key)
        }
        XCTAssertNotNil(classic["top1Rate"] as? Double)
        XCTAssertNotNil(classic["top3Rate"] as? Double)

        let rows = try XCTUnwrap(object["rows"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 12)
        let first = rows[0]
        XCTAssertEqual(first["detector"] as? String, "LEARNED+TWOPASS")
        XCTAssertEqual(first["file"] as? String, "a.jpg")
        XCTAssertEqual(first["best"] as? String, "de/30th-008")
        XCTAssertEqual(first["correct"] as? Bool, true)
        XCTAssertEqual(first["top3"] as? Bool, true)
        XCTAssertEqual(first["secondPass"] as? Bool, true)
        XCTAssertNotNil(first["similarity"] as? Double)
        XCTAssertNotNil(first["score"] as? Double)
        for key in ["totalMs", "detectMs", "embedMs", "knnMs", "ocrMs"] { XCTAssertNotNil(first[key] as? Int, key) }
        XCTAssertNil(first["error"], "no error key for a photo that ran")

        let metaObject = try XCTUnwrap(object["meta"] as? [String: Any])
        XCTAssertEqual(metaObject["device"] as? String, "iPhone16,2")
        XCTAssertEqual(metaObject["backend"] as? String, "Metal")
        XCTAssertEqual(metaObject["photos"] as? Int, 3)
        XCTAssertEqual(metaObject["twoPass"] as? Bool, true)
        XCTAssertEqual(object["skipped"] as? [String], [])

        // The decoded file is the report again.
        let again = try JSONDecoder().decode(LabEvalSummary.self, from: JSONSerialization.data(withJSONObject: classic))
        XCTAssertEqual(again, report.summary["CLASSIC"])
    }

    func testResultsFileNameFollowsAndroid() {
        var current = meta()
        current.twoPass = false
        XCTAssertEqual(LabEvalReport(meta: current, configs: [], summary: [:], rows: [], skipped: []).fileName, "results.json")
        current.twoPass = true
        XCTAssertEqual(LabEvalReport(meta: current, configs: [], summary: [:], rows: [], skipped: []).fileName, "results-twopass.json")
    }

    // MARK: Decoding

    func testPhotosAreShrunkToTheLongSideAndNeverEnlarged() throws {
        let directory = try labTemporaryDirectory(self)
        let big = directory.appendingPathComponent("big.jpg")
        try XCTUnwrap(LabJPEG.data(LabFixtures.image(width: 3_000, height: 2_000), quality: 0.8)).write(to: big)
        let small = directory.appendingPathComponent("small.jpg")
        try XCTUnwrap(LabJPEG.data(LabFixtures.image(width: 640, height: 480), quality: 0.8)).write(to: small)

        let shrunk = try XCTUnwrap(LabImageDecoder.decode(url: big))
        XCTAssertEqual(max(shrunk.width, shrunk.height), 2_048)
        XCTAssertEqual(Double(shrunk.width) / Double(shrunk.height), 1.5, accuracy: 0.01)
        let kept = try XCTUnwrap(LabImageDecoder.decode(url: small))
        XCTAssertEqual([kept.width, kept.height], [640, 480])
        XCTAssertNil(LabImageDecoder.decode(url: directory.appendingPathComponent("absent.jpg")))
        XCTAssertNil(LabImageDecoder.decode(data: Data("nope".utf8)))
        let fromData = try XCTUnwrap(LabImageDecoder.decode(data: Data(contentsOf: small)))
        XCTAssertEqual(fromData.width, 640)
    }
}

/// Progress reports from a run, collected from its callback.
private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [[Int]] = []

    func add(_ done: Int, _ total: Int) { lock.withLock { stored.append([done, total]) } }
    var values: [[Int]] { lock.withLock { stored } }
}
