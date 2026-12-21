// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import FoilarkCore
import Foundation

// The iOS counterpart of Android's `RealPhotoTest` (androidTest/recognition): runs the app's photo pipeline (long side
// 2048 px, guide area, both outline detectors) on labelled real photos and reports top-1 / top-3 accuracy and the
// per-stage timings. It reports, it does not assert. The photos are the user's own and stay off the repository: put
// them in one folder with a `labels.json` that maps file name → accepted keys `"<lang>/<set id>:<collector number>"`
// (`{"IMG_0001.jpg": ["de/30th:008"]}`), import the folder from Files in the Lab and share the results file.

/// One accepted answer of a labelled photo: `"de/30th:008"` = language `de`, set `30th`, collector number `008`.
struct LabLabelKey: Equatable, Hashable, Sendable {
    let lang: String
    let setId: String
    let localId: String

    var key: String { "\(lang)/\(setId):\(localId)" }

    /// `"<lang>/<set id>:<collector number>"`; nil for anything else. The collector number is compared as written,
    /// like Android does (`"008"` is not `"8"`).
    init?(_ text: String) {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let slash = key.firstIndex(of: "/"),
              let colon = key[key.index(after: slash)...].firstIndex(of: ":") else { return nil }
        let lang = String(key[..<slash])
        let setId = String(key[key.index(after: slash)..<colon])
        let localId = String(key[key.index(after: colon)...])
        guard !lang.isEmpty, !setId.isEmpty, !localId.isEmpty else { return nil }
        self.lang = lang
        self.setId = setId
        self.localId = localId
    }

    /// The key an identified card has in the labels (Android `"${best.lang}/${best.setId}:${best.localId}"`).
    static func key(of card: RefCard) -> String { "\(card.lang)/\(card.setId):\(card.localId)" }
}

/// A photo of the folder and its accepted cards.
struct LabLabelEntry: Equatable, Sendable {
    let file: String
    let accepted: Set<String>
}

enum LabLabelsError: Error, Equatable, CustomStringConvertible {
    case notJson
    case notAnObject
    case badEntry(file: String)
    case badKey(file: String, key: String)
    /// Not the name of an image directly in the folder: a path (`../x.jpg`, `sub/x.jpg`), a hidden file or no image.
    case badFileName(file: String)
    case noPhotos
    case missingLabels

    var description: String {
        switch self {
        case .notJson: "labels.json is not valid JSON"
        case .notAnObject: "labels.json must be an object: file name → [\"de/30th:008\", …]"
        case let .badEntry(file): "\(file): expected a key or a list of keys"
        case let .badKey(file, key): "\(file): \"\(key)\" is not <lang>/<set id>:<collector number>"
        case let .badFileName(file): "\(file): not the name of an image in this folder"
        case .noPhotos: "labels.json lists no photos"
        case .missingLabels: "the folder has no labels.json"
        }
    }
}

/// A folder of labelled photos (Android: `realphotos/` with its `labels.json`).
struct LabPhotoFolder: Equatable, Sendable {
    static let labelsName = "labels.json"

    let url: URL
    /// In file-name order.
    let labels: [LabLabelEntry]
    /// Listed in `labels.json` but not in the folder.
    let missing: [String]

    var name: String { url.lastPathComponent }

    /// `{"IMG_0001.jpg": ["de/30th:008", …]}` (a single key instead of a list is fine). Names are sorted, so a run
    /// is the same on every start. A key must be `<lang>/<set id>:<collector number>`: a typo would count as wrong.
    static func parseLabels(_ data: Data) throws -> [LabLabelEntry] {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw LabLabelsError.notJson
        }
        guard let dictionary = object as? [String: Any] else { throw LabLabelsError.notAnObject }
        var entries: [LabLabelEntry] = []
        for name in dictionary.keys.sorted() {
            guard isImageFileName(name) else { throw LabLabelsError.badFileName(file: name) }
            let raw: [String]
            switch dictionary[name] {
            case let list as [String]: raw = list
            case let single as String: raw = [single]
            default: throw LabLabelsError.badEntry(file: name)
            }
            guard !raw.isEmpty else { throw LabLabelsError.badEntry(file: name) }
            var accepted = Set<String>()
            for text in raw {
                guard let key = LabLabelKey(text) else { throw LabLabelsError.badKey(file: name, key: text) }
                accepted.insert(key.key)
            }
            entries.append(LabLabelEntry(file: name, accepted: accepted))
        }
        guard !entries.isEmpty else { throw LabLabelsError.noPhotos }
        return entries
    }

    /// Image types the decoder reads; `labels.json` may only name files of these.
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "bmp", "gif"]

    /// A file directly in the chosen folder (review d5b): no path separators, no `.`/`..`, not hidden, an image
    /// extension. `labels.json` comes from the user's Files; it must not reach outside the folder they picked.
    static func isImageFileName(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\\"), !name.contains("\0"),
              !name.contains(":") else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return imageExtensions.contains(ext)
    }

    /// The photo's file in the folder, or nil when `name` would leave it.
    func fileURL(_ name: String) -> URL? {
        guard Self.isImageFileName(name) else { return nil }
        let file = url.appendingPathComponent(name, isDirectory: false).standardizedFileURL
        guard file.deletingLastPathComponent().standardizedFileURL.path == url.standardizedFileURL.path else { return nil }
        return file
    }

    /// Reads `labels.json` of `url` (the caller holds the security scope of a folder picked in Files).
    static func load(url: URL) throws -> LabPhotoFolder {
        let labelsFile = url.appendingPathComponent(labelsName)
        guard let data = try? Data(contentsOf: labelsFile) else { throw LabLabelsError.missingLabels }
        let labels = try parseLabels(data)
        let present = Set((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [])
        return LabPhotoFolder(url: url, labels: labels, missing: labels.map(\.file).filter { !present.contains($0) })
    }
}

/// One photo under one configuration (Android's `rows` entry, plus top-3 and the stage timings).
struct LabEvalRow: Codable, Equatable, Sendable {
    /// The configuration: `LEARNED`, `CLASSIC+de`, `LEARNED+TWOPASS` … (Android key `detector`).
    let detector: String
    let file: String
    /// The best card's key (`de/sv03.5-006`), empty when the photo failed.
    let best: String
    /// The best card as `<lang>/<set id>:<collector number>`, the form `labels.json` uses.
    let bestLabel: String
    let similarity: Double
    /// The best card is one of the accepted ones (top-1).
    let correct: Bool
    /// One of the first three after the rerank is.
    let top3: Bool
    let score: Double
    let secondPass: Bool
    /// Detection plus identification wall time, ms.
    let totalMs: Int
    let detectMs: Int
    let embedMs: Int
    let knnMs: Int
    let ocrMs: Int
    /// The collector number the OCR read (`6/165`), when it ran and found one.
    let number: String?
    let error: String?
}

/// Per configuration (Android's `summary` entry).
struct LabEvalSummary: Codable, Equatable, Sendable {
    /// Photos in `labels.json`.
    var n: Int
    /// Photos that ran (decoded).
    var evaluated: Int
    var right: Int
    var top3: Int
    /// Photos whose best match reached the minimum similarity, i.e. that the app would show as identified.
    var shown: Int
    var shownWrong: Int
    var medianDetectMs: Int
    var medianEmbedMs: Int
    var medianKnnMs: Int
    var medianOcrMs: Int
    var medianTotalMs: Int
    var secondPassKept: Int
    /// `right / evaluated`, `top3 / evaluated`; 0 without photos.
    var top1Rate: Double
    var top3Rate: Double

    /// The medians are the upper median like Android's `sorted()[size / 2]`; 0 for no photos.
    static func aggregate(_ rows: [LabEvalRow], photos: Int, minSimilarity: Float = defaultMinSimilarity) -> LabEvalSummary {
        let ran = rows.filter { $0.error == nil }
        let right = ran.filter(\.correct).count
        let top3 = ran.filter(\.top3).count
        let shown = ran.filter { Float($0.similarity) >= minSimilarity }
        let evaluated = ran.count
        func median(_ values: [Int]) -> Int { values.isEmpty ? 0 : values.sorted()[values.count / 2] }
        func rate(_ count: Int) -> Double {
            evaluated == 0 ? 0 : (Double(count) / Double(evaluated) * 10_000).rounded() / 10_000
        }
        return LabEvalSummary(
            n: photos, evaluated: evaluated, right: right, top3: top3, shown: shown.count,
            shownWrong: shown.filter { !$0.correct }.count,
            medianDetectMs: median(ran.map(\.detectMs)), medianEmbedMs: median(ran.map(\.embedMs)),
            medianKnnMs: median(ran.map(\.knnMs)), medianOcrMs: median(ran.map(\.ocrMs)),
            medianTotalMs: median(ran.map(\.totalMs)), secondPassKept: ran.filter(\.secondPass).count,
            top1Rate: rate(right), top3Rate: rate(top3)
        )
    }
}

/// What the run was on, so two results files can be compared.
struct LabEvalMeta: Codable, Equatable, Sendable {
    var device: String
    var os: String
    var app: String
    var model: String
    var cards: Int
    /// The embedder backend while the run went.
    var backend: String
    var twoPass: Bool
    var readNumber: Bool
    var folder: String
    var photos: Int
    var createdAt: String
}

/// A finished run: `results.json` of Android's `RealPhotoTest` (`summary`, `rows`) with `meta` and `skipped` added.
struct LabEvalReport: Equatable, Sendable {
    let meta: LabEvalMeta
    /// Configuration names in the order they ran.
    let configs: [String]
    let summary: [String: LabEvalSummary]
    let rows: [LabEvalRow]
    /// Photos that could not be decoded.
    let skipped: [String]

    /// `results-twopass.json` for a two-pass run, else `results.json` (Android's names).
    var fileName: String { meta.twoPass ? "results-twopass.json" : "results.json" }

    func jsonData() throws -> Data {
        struct Document: Encodable {
            let meta: LabEvalMeta
            let summary: [String: LabEvalSummary]
            let rows: [LabEvalRow]
            let skipped: [String]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(Document(meta: meta, summary: summary, rows: rows, skipped: skipped))
    }
}

/// A configuration of the run: the outline detector, all languages or a subset.
struct LabEvalConfig: Equatable, Sendable {
    let detector: LabDetector
    let twoPass: Bool
    let languages: Set<String>?

    /// `LEARNED`, `LEARNED+TWOPASS`, `CLASSIC+de` … like Android's `config`.
    var name: String {
        detector.configName + (twoPass ? "+TWOPASS" : "") + (languages.map { "+" + $0.sorted().joined(separator: "+") } ?? "")
    }
}

enum LabEvaluator {
    struct Options: Sendable {
        /// Two-pass detection for the learned outline (the app's photo path); the classic outline stays one pass.
        var twoPass = true
        /// Number OCR on. Android's test runs without it (it only reranks and costs most of the time).
        var readNumber = false
        var maxSide = LabImageDecoder.maxSide
        var minSimilarity: Float = defaultMinSimilarity
    }

    /// Android: each detector once with every language, once German only (the photos are German prints). The learned
    /// detector only where the packs bring one, the German pass only when German is installed.
    static func configs(info: LabEngineInfo, twoPass: Bool) -> [LabEvalConfig] {
        let detectors: [LabDetector] = info.hasLearnedDetector ? [.learned, .classic] : [.classic]
        let subsets: [Set<String>?] = info.languages.contains("de") ? [nil, ["de"]] : [nil]
        return detectors.flatMap { detector in
            subsets.map { LabEvalConfig(detector: detector, twoPass: twoPass && detector == .learned, languages: $0) }
        }
    }

    /// Runs every labelled photo of `folder` under every configuration. `progress` gets (photos done, photos). A photo
    /// that cannot be decoded is listed in `skipped`; a photo the engine fails on is a wrong row with its `error`.
    static func run(
        engine: any LabEngine,
        folder: LabPhotoFolder,
        options: Options,
        meta: LabEvalMeta,
        decode: @Sendable (URL, Int) -> CGImage? = { LabImageDecoder.decode(url: $0, maxSide: $1) },
        progress: @MainActor @Sendable (Int, Int) -> Void = { _, _ in }
    ) async throws -> LabEvalReport {
        let configs = configs(info: engine.info, twoPass: options.twoPass)
        var rowsByConfig: [String: [LabEvalRow]] = [:]
        var skipped: [String] = []
        for (index, entry) in folder.labels.enumerated() {
            try Task.checkCancellation()
            if let url = folder.fileURL(entry.file), let image = decode(url, options.maxSide),
               let frame = engine.makeFrame(cgImage: image) {
                let area = ScanGuide.forFrame(width: frame.width, height: frame.height).searchArea
                for config in configs {
                    try Task.checkCancellation()
                    let row = await row(engine: engine, frame: frame, area: area, entry: entry, config: config, options: options)
                    rowsByConfig[config.name, default: []].append(row)
                }
            } else {
                skipped.append(entry.file)
            }
            await progress(index + 1, folder.labels.count)
        }
        var summary: [String: LabEvalSummary] = [:]
        for config in configs {
            summary[config.name] = .aggregate(
                rowsByConfig[config.name] ?? [], photos: folder.labels.count, minSimilarity: options.minSimilarity
            )
        }
        var meta = meta
        meta.photos = folder.labels.count
        meta.folder = folder.name
        return LabEvalReport(
            meta: meta, configs: configs.map(\.name), summary: summary,
            rows: configs.flatMap { rowsByConfig[$0.name] ?? [] }, skipped: skipped
        )
    }

    private static func row(
        engine: any LabEngine, frame: LabFrame, area: PixelRect, entry: LabLabelEntry, config: LabEvalConfig,
        options: Options
    ) async -> LabEvalRow {
        let started = ContinuousClock.now
        do {
            let detection = try await engine.detect(frame, area: area, kind: config.detector)
            let detectMs = LabTime.ms(since: started)
            let result: LabResult
            if config.twoPass {
                result = try await engine.identifyTwoPass(
                    frame, first: detection, readNumber: options.readNumber, detectMs: detectMs, languages: config.languages)
            } else {
                result = try await engine.identify(
                    frame, detection: detection, readNumber: options.readNumber, detectMs: detectMs, languages: config.languages)
            }
            let totalMs = LabTime.ms(since: started)
            let best = result.best.card
            let label = LabLabelKey.key(of: best)
            return LabEvalRow(
                detector: config.name, file: entry.file, best: best.key, bestLabel: label,
                similarity: Double(result.best.similarity), correct: entry.accepted.contains(label),
                top3: result.reranked.prefix(3).contains { entry.accepted.contains(LabLabelKey.key(of: $0.card)) },
                score: result.detectionScore, secondPass: result.secondPass, totalMs: Int(totalMs.rounded()),
                detectMs: Int(result.timings.detect.rounded()), embedMs: Int(result.timings.embed.rounded()),
                knnMs: Int(result.timings.knn.rounded()), ocrMs: Int(result.timings.ocr.rounded()),
                number: result.reading.map { reading in reading.total.map { "\(reading.number)/\($0)" } ?? reading.number },
                error: nil
            )
        } catch {
            return LabEvalRow(
                detector: config.name, file: entry.file, best: "", bestLabel: "", similarity: 0, correct: false, top3: false,
                score: 0, secondPass: false, totalMs: Int(LabTime.ms(since: started).rounded()), detectMs: 0, embedMs: 0,
                knnMs: 0, ocrMs: 0, number: nil, error: String(describing: error)
            )
        }
    }
}
