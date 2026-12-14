// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import FoilarkCore
import Foundation
import Observation
import os

enum LabEngineState: Equatable, Sendable {
    case loading
    case ready(LabEngineInfo)
    case failed(String)
}

/// Live camera recognition: the current outline, the gate, and the last identified card (Android `LiveState`).
struct LabLiveState: @unchecked Sendable {
    /// The last frame that identified a card (similarity above the minimum); kept while later frames don't.
    var result: LabResult?
    /// The same card was identified in every identified frame of the last ~1 s (`MatchStability`).
    var stable = false
    var framesPerSecond: Float = 0
    /// The current frame's outline (nil = none) and frame size, drawn even when the gate rejects it.
    var outline: Detection?
    var frameWidth = 0
    var frameHeight = 0
    var gate: GateResult = .noOutline
    /// Best similarity of the current frame when it was identified but below the minimum; nil otherwise.
    var noMatchSimilarity: Float?

    /// The shown card is not the current frame's: the gate rejected it or the match was too weak.
    var outdated: Bool { gate != .accepted || noMatchSimilarity != nil }
}

/// A captured or picked photo and its result. `usedGuide`: only the guide area was searched (frames of the camera).
struct LabStillState: @unchecked Sendable {
    let photo: CGImage
    var result: LabResult?
    var savedTo: String?
    var error: String?
    let usedGuide: Bool
}

/// The finish-burst recorder (#144): the labels for the next burst, the one being recorded, the last result.
struct BurstState: Equatable, Sendable {
    var labels = BurstLabels()
    /// Frames saved of the burst being recorded, nil when none is.
    var recording: Int?
    var frames = BurstRecorder.defaultFrames
    /// Card of the burst being recorded or the last saved one.
    var card: String?
    /// Bursts saved in this Lab session.
    var saved = 0
    /// Where the bursts go (Documents, shared from the Lab).
    var folder: String?
    var error: String?
}

/// Where the embedder should run: the Metal upgrade (GPU) or the CPU only.
enum LabBackendPreference: Equatable, Sendable {
    case gpu, cpu
}

enum LabEvalState: Sendable {
    case idle
    case running(done: Int, total: Int)
    case finished(LabEvalReport)
    case failed(String)

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

/// Where the Lab keeps what it saves, in Documents so Files and the share sheet reach it.
enum LabStorage {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
    }

    /// Photos taken with "Save photos" (Android: `Pictures/CardIndexLab`).
    static var photos: URL { documents.appendingPathComponent("LabPhotos", isDirectory: true) }
    /// Finish bursts (Android: `finish-bursts` in the app's external files dir).
    static var bursts: URL { documents.appendingPathComponent("finish-bursts", isDirectory: true) }
}

/// Port of `LabViewModel`. Runs the recognition engine for camera frames (latest only: the frame source admits the next
/// one only after the previous returned), captured and picked photos and the real-photo evaluation, and holds every
/// switch of the Lab. The engine is an actor, so it is never used concurrently.
@MainActor
@Observable
final class LabViewModel {
    private(set) var engineState: LabEngineState = .loading
    private(set) var live = LabLiveState()
    private(set) var still: LabStillState?
    var paused = false
    var readNumber = true
    var saveCaptures = false
    /// Two-pass detection for photos (issue #78); learned outline only, never live.
    var twoPass = true
    private(set) var detector: LabDetector = .learned
    var minScore = LabDetector.learned.defaultMinScoreFallback
    /// Languages searched (all until the engine loads).
    private(set) var languages: Set<String> = []
    private(set) var availableLanguages: [String] = []
    var minSimilarity: Float = defaultMinSimilarity
    /// "Details": candidates, timings and the lab settings under the result.
    var detailsExpanded = false

    private(set) var burst = BurstState()
    /// The files of the last saved burst, for the share sheet.
    private(set) var lastBurstFiles: [URL] = []

    private(set) var backendPreference: LabBackendPreference = .gpu
    /// Where the embedder runs now.
    private(set) var backend: LabBackend = .cpu
    /// The Metal upgrade is compiling in the background.
    private(set) var metalPending = false
    private(set) var metalReason: String?

    /// The frame the live view analysed last, as an image: the picture on a device without a camera preview.
    private(set) var liveImage: CGImage?
    /// Show `liveImage`: the frame source has no preview of its own (the simulator).
    var mirrorFrames = false

    private(set) var evalState: LabEvalState = .idle
    private(set) var evalFolder: LabPhotoFolder?
    private(set) var evalError: String?
    var evalReadNumber = false
    /// The results file of the last run, for the share sheet.
    private(set) var resultsFile: URL?

    @ObservationIgnored private let loader: LabEngineLoader
    @ObservationIgnored private let photosDirectory: URL
    @ObservationIgnored private let burstsDirectory: URL
    @ObservationIgnored private let deviceName: String
    @ObservationIgnored private let appVersion: String
    @ObservationIgnored private let clock: @MainActor @Sendable () -> Int64
    @ObservationIgnored private var engine: (any LabEngine)?
    @ObservationIgnored private var started = false
    /// The packs the engine was loaded from (`ScanPackSource.installedKey`), to load again when they change.
    @ObservationIgnored private var loadedPacksKey: String?
    @ObservationIgnored private var stability = MatchStability()
    @ObservationIgnored private var lastFrameAt: Int64 = 0
    @ObservationIgnored private var previousDetection: Detection?
    @ObservationIgnored private var lastFrame: LabFrame?
    @ObservationIgnored private var stillGeneration = 0
    @ObservationIgnored private var upgradeTask: Task<Void, Never>?
    @ObservationIgnored private var evalTask: Task<Void, Never>?
    @ObservationIgnored private var recorder: BurstRecorder?
    @ObservationIgnored private var burstDir: URL?
    @ObservationIgnored private var torchOn = false
    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "Lab")

    init(
        loader: @escaping LabEngineLoader,
        photosDirectory: URL = LabStorage.photos,
        burstsDirectory: URL = LabStorage.bursts,
        deviceName: String = LabDevice.model,
        appVersion: String = LabDevice.appVersion,
        clock: @escaping @MainActor @Sendable () -> Int64 = { LabTime.nowMs() }
    ) {
        self.loader = loader
        self.photosDirectory = photosDirectory
        self.burstsDirectory = burstsDirectory
        self.deviceName = deviceName
        self.appVersion = appVersion
        self.clock = clock
    }

    // MARK: Engine

    /// Loads the engine once (Android `init`): the bundled assets are not a thing on iOS, so the installed language
    /// packs; the Metal upgrade starts in the background when the GPU is wanted.
    func start() async {
        guard !started else { return }
        started = true
        await load()
    }

    /// `start` for the installed packs `packsKey`, and a fresh load whenever they change while the Lab is open (a
    /// language added, updated or removed), as the Scan screen does with `installedKey` (review d5b).
    func start(packsKey: String?) async {
        if started, packsKey == loadedPacksKey { return }
        started = true
        loadedPacksKey = packsKey
        await load()
    }

    private func load() async {
        engineState = .loading
        engine = nil
        metalPending = false
        metalReason = nil
        backend = .cpu
        do {
            let loaded = try await loader()
            let info = loaded.info
            engine = loaded
            availableLanguages = info.languages
            languages = Set(info.languages)
            if !info.hasLearnedDetector { setDetector(.classic) } else { minScore = info.defaultMinScore(for: detector) }
            engineState = .ready(info)
            if backendPreference == .gpu { beginMetalUpgrade(loaded) }
        } catch {
            Self.log.error("recognition engine failed to load: \(String(describing: error), privacy: .public)")
            engineState = .failed(String(describing: error))
        }
    }

    private func beginMetalUpgrade(_ engine: any LabEngine) {
        upgradeTask?.cancel()
        metalPending = true
        metalReason = nil
        upgradeTask = Task { [weak self] in
            await engine.startMetalUpgrade()
            let settled = await engine.settledBackend()
            let reason = await engine.metalUnavailableReason()
            guard !Task.isCancelled, let self, self.engine === engine else { return }
            backend = settled
            metalReason = reason
            metalPending = false
        }
    }

    /// The CPU/GPU switch: GPU starts the Metal upgrade (CPU serves while it compiles), CPU loads a fresh engine, since
    /// an engine cannot go back from Metal.
    func setBackendPreference(_ preference: LabBackendPreference) async {
        guard preference != backendPreference else { return }
        backendPreference = preference
        guard let engine else { return }
        switch preference {
        case .gpu:
            if backend == .cpu, !metalPending { beginMetalUpgrade(engine) }
        case .cpu:
            // A compile still running would switch this engine to Metal when it finishes: start over on a fresh one.
            let upgraded = backend == .metal || metalPending
            upgradeTask?.cancel()
            metalPending = false
            if upgraded { await load() }
        }
    }

    // MARK: Switches

    func setPaused(_ value: Bool) { paused = value }

    func setTorch(_ value: Bool) { torchOn = value }

    func setBurstLabels(_ labels: BurstLabels) { burst.labels = labels }

    /// Turns a language on or off; at least one stays on.
    func toggleLanguage(_ lang: String) {
        if languages.contains(lang) {
            if languages.count > 1 { languages.remove(lang) }
        } else {
            languages.insert(lang)
        }
    }

    /// `nil` = all languages (the filter only applies when some are off).
    func languageFilter() -> Set<String>? {
        languages.count < availableLanguages.count ? languages : nil
    }

    /// Switches the outline detector; the minimum outline score resets to that detector's default (different scales).
    func setDetector(_ kind: LabDetector) {
        detector = kind
        if case let .ready(info) = engineState {
            minScore = info.defaultMinScore(for: kind)
        } else {
            minScore = kind.defaultMinScoreFallback
        }
        previousDetection = nil
    }

    func backToLive() {
        stillGeneration += 1
        still = nil
    }

    // MARK: Live

    /// A camera frame (upright BGRA) and the area of it to search (Android `analyze`); called for the latest frame only.
    func analyze(_ buffer: ScanPixelBuffer, area: PixelRect) async {
        guard let engine, !paused, still == nil, let frame = engine.makeFrame(pixelBuffer: buffer) else { return }
        lastFrame = frame
        if mirrorFrames { liveImage = frame.render() }
        let kind = detector
        let wantNumber = readNumber
        let wantedLanguages = languageFilter()
        do {
            let started = ContinuousClock.now
            let detection = try await engine.detect(frame, area: area, kind: kind)
            let detectMs = LabTime.ms(since: started)
            guard still == nil, !paused, self.engine === engine else { return }
            let gate = outlineGate(current: detection, previous: previousDetection, minScore: minScore)
            previousDetection = detection
            let now = clock()
            let fps = lastFrameAt == 0 ? 0 : 1000 / Float(max(1, now - lastFrameAt))
            lastFrameAt = now
            var next = live
            next.framesPerSecond = fps
            next.outline = detection
            next.frameWidth = frame.width
            next.frameHeight = frame.height
            next.gate = gate
            guard gate == .accepted else {
                next.stable = stability.isStable(timeMs: now)
                next.noMatchSimilarity = nil
                live = next
                return
            }
            let result = try await engine.identify(
                frame, detection: detection, readNumber: wantNumber, detectMs: detectMs, languages: wantedLanguages
            )
            guard still == nil, !paused, self.engine === engine else { return }
            if result.best.similarity < minSimilarity {
                next.stable = stability.isStable(timeMs: now)
                next.noMatchSimilarity = result.best.similarity
                live = next
                return
            }
            next.result = result
            next.stable = stability.add(timeMs: now, key: result.best.card.key)
            next.noMatchSimilarity = nil
            live = next
            await recordBurstFrame(engine: engine, frame: frame, result: result, now: now)
        } catch {
            Self.log.error("frame failed: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: Photos

    /// The shutter button: freezes the live frame as a photo and runs the photo pipeline on it (guide area, two-pass).
    /// The iOS camera delivers video frames (1280×960), not full-resolution stills as Android's `takePicture`.
    func capture() async {
        guard let frame = lastFrame, let image = frame.render() else { return }
        let saved = saveCaptures ? save(image) : nil
        await recognizeStill(frame: frame, photo: image, savedTo: saved, useGuide: true)
    }

    /// A photo picked from the library (Android `recognizeUri`).
    func recognize(imageData: Data) async {
        guard let image = LabImageDecoder.decode(data: imageData) else {
            Self.log.error("decode failed")
            return
        }
        await recognize(image: image)
    }

    func recognize(image: CGImage) async {
        guard let engine, let frame = engine.makeFrame(cgImage: image) else { return }
        await recognizeStill(frame: frame, photo: image, savedTo: nil, useGuide: false)
    }

    private func recognizeStill(frame: LabFrame, photo: CGImage, savedTo: String?, useGuide: Bool) async {
        guard let engine else { return }
        stillGeneration += 1
        let generation = stillGeneration
        still = LabStillState(photo: photo, result: nil, savedTo: savedTo, error: nil, usedGuide: useGuide)
        let kind = detector
        let wantNumber = readNumber
        let wantedLanguages = languageFilter()
        let onePass = !(twoPass && kind == .learned)
        var done = still!
        do {
            let started = ContinuousClock.now
            let area = useGuide ? ScanGuide.forFrame(width: frame.width, height: frame.height).searchArea : nil
            let detection = try await engine.detect(frame, area: area, kind: kind)
            let detectMs = LabTime.ms(since: started)
            // The second pass runs the learned detector, so with the classic outline chosen the photo stays one pass.
            if onePass {
                done.result = try await engine.identify(
                    frame, detection: detection, readNumber: wantNumber, detectMs: detectMs, languages: wantedLanguages
                )
            } else {
                done.result = try await engine.identifyTwoPass(
                    frame, first: detection, readNumber: wantNumber, detectMs: detectMs, languages: wantedLanguages
                )
            }
        } catch {
            done.error = String(describing: error)
        }
        // Back to live (or another photo) meanwhile: this result is not wanted any more.
        guard generation == stillGeneration else { return }
        still = done
    }

    /// Saves the original photo to Documents/LabPhotos, so it can join the real-photo evaluation (Android: Pictures).
    private func save(_ image: CGImage) -> String? {
        let name = "card-\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
        do {
            try FileManager.default.createDirectory(at: photosDirectory, withIntermediateDirectories: true)
            guard let data = LabJPEG.data(image, quality: 0.95) else { return nil }
            try data.write(to: photosDirectory.appendingPathComponent(name), options: .atomic)
            return "\(photosDirectory.lastPathComponent)/\(name)"
        } catch {
            Self.log.error("save failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    // MARK: Finish bursts (#144)

    private static let burstCropWidth = 504
    private static let burstCropHeight = 704

    /// Starts a finish burst of the card the live view shows: the next frames of that card are saved while the user
    /// tilts it. Does nothing without a stable live card.
    func startBurst() {
        guard let card = live.result?.best.card, live.stable, !live.outdated, recorder == nil else { return }
        let stamp = Self.stamp(Date())
        let dir = burstsDirectory.appendingPathComponent(
            "\(stamp)-\(card.lang)-\(Self.fileSafe(card.cardId))", isDirectory: true
        )
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            burst.error = "could not create \(dir.lastPathComponent)"
            return
        }
        burstDir = dir
        recorder = BurstRecorder(cardKey: card.key, labels: burst.labels)
        burst.recording = 0
        burst.card = card.key
        burst.folder = burstsDirectory.path
        burst.error = nil
    }

    /// Drops the burst being recorded and its files.
    func cancelBurst() {
        recorder = nil
        if let burstDir { try? FileManager.default.removeItem(at: burstDir) }
        burstDir = nil
        burst.recording = nil
    }

    /// Called for every identified live frame while a burst is recorded.
    private func recordBurstFrame(engine: any LabEngine, frame: LabFrame, result: LabResult, now: Int64) async {
        guard let current = recorder, burstDir != nil, current.accept(key: result.best.card.key, nowMs: now) else { return }
        let crop = await engine.rectifiedCrop(frame, quad: result.quad, width: Self.burstCropWidth, height: Self.burstCropHeight)
        // Cancelled or finished while the crop was cut.
        guard var r = recorder, let dir = burstDir, r.accept(key: result.best.card.key, nowMs: now) else { return }
        do {
            guard let full = frame.render(), let frameData = LabJPEG.data(full, quality: 0.92),
                  let crop, let cropData = LabJPEG.data(crop, quality: 0.92) else { throw LabBurstError.encode }
            try r.add(nowMs: now) { atMs, index in
                try frameData.write(to: dir.appendingPathComponent(BurstRecorder.frameName(index)), options: .atomic)
                try cropData.write(to: dir.appendingPathComponent(BurstRecorder.cropName(index)), options: .atomic)
                return BurstFrame(
                    frame: BurstRecorder.frameName(index), crop: BurstRecorder.cropName(index), quad: result.quad,
                    width: frame.width, height: frame.height, similarity: result.best.similarity, atMs: atMs
                )
            }
            recorder = r
            if r.done { try finishBurst(r, dir: dir, card: result.best.card) } else { burst.recording = r.saved.count }
        } catch {
            Self.log.error("burst frame failed: \(String(describing: error), privacy: .public)")
            recorder = nil
            try? FileManager.default.removeItem(at: dir)
            burstDir = nil
            burst.recording = nil
            burst.error = String(describing: error)
        }
    }

    private func finishBurst(_ r: BurstRecorder, dir: URL, card: RefCard) throws {
        let json = burstJson(
            id: dir.lastPathComponent, cardId: card.cardId, lang: card.lang, labels: r.labels, torch: torchOn,
            frames: r.saved, createdAt: ISO8601DateFormatter().string(from: Date()), device: deviceName, app: appVersion
        )
        try json.data().write(to: dir.appendingPathComponent("burst.json"), options: .atomic)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        lastBurstFiles = files.sorted { $0.lastPathComponent < $1.lastPathComponent }
        recorder = nil
        burstDir = nil
        burst.recording = nil
        burst.saved += 1
        burst.card = card.key
    }

    /// A card id as a folder name: everything but `A-Za-z0-9._-` becomes `_` (Android: `replace(Regex("[^A-Za-z0-9._-]"), "_")`).
    static func fileSafe(_ id: String) -> String {
        let punctuation = Set(".-_".unicodeScalars)
        var safe = String.UnicodeScalarView()
        for scalar in id.unicodeScalars {
            let alphanumeric = scalar.isASCII && (scalar.properties.isAlphabetic || scalar.properties.numericType == .decimal)
            safe.append(alphanumeric || punctuation.contains(scalar) ? scalar : "_")
        }
        return String(safe)
    }

    /// `yyyyMMdd-HHmmss` in the device's time zone, as Android's `SimpleDateFormat`.
    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    // MARK: Real photos (Android `RealPhotoTest`)

    /// A folder picked in Files: reads its `labels.json`. `url` is the security-scoped URL the picker returned.
    func chooseFolder(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            evalFolder = try LabPhotoFolder.load(url: url)
            evalError = nil
            evalState = .idle
        } catch {
            evalFolder = nil
            evalError = String(describing: error)
        }
    }

    func failFolder(_ error: Error) {
        evalFolder = nil
        evalError = error.localizedDescription
    }

    /// Runs every photo of the chosen folder under every configuration, then writes the results file for the share sheet.
    func runEvaluation() {
        guard let engine, let folder = evalFolder, !evalState.isRunning else { return }
        let options = LabEvaluator.Options(twoPass: twoPass, readNumber: evalReadNumber, minSimilarity: minSimilarity)
        evalState = .running(done: 0, total: folder.labels.count)
        resultsFile = nil
        let backendNow = backend
        let info = engine.info
        let meta = LabEvalMeta(
            device: deviceName, os: LabDevice.os, app: appVersion, model: info.model, cards: info.cards,
            backend: backendNow.rawValue, twoPass: twoPass, readNumber: evalReadNumber, folder: folder.name,
            photos: folder.labels.count, createdAt: ISO8601DateFormatter().string(from: Date())
        )
        evalTask = Task {
            let scoped = folder.url.startAccessingSecurityScopedResource()
            defer { if scoped { folder.url.stopAccessingSecurityScopedResource() } }
            do {
                let report = try await LabEvaluator.run(
                    engine: engine, folder: folder, options: options, meta: meta,
                    progress: { done, total in self.evalProgress(done, total) }
                )
                self.resultsFile = Self.writeResults(report, besides: folder)
                self.evalState = .finished(report)
            } catch is CancellationError {
                self.evalState = .idle
            } catch {
                self.evalState = .failed(String(describing: error))
            }
        }
    }

    private func evalProgress(_ done: Int, _ total: Int) {
        if evalState.isRunning { evalState = .running(done: done, total: total) }
    }

    func cancelEvaluation() {
        evalTask?.cancel()
        evalTask = nil
    }

    /// The results file in a temporary folder (for the share sheet) and, when the picked folder allows it, next to the
    /// photos like Android's `results.json`.
    private static func writeResults(_ report: LabEvalReport, besides folder: LabPhotoFolder) -> URL? {
        guard let data = try? report.jsonData() else { return nil }
        try? data.write(to: folder.url.appendingPathComponent(report.fileName), options: .atomic)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LabResults", isDirectory: true)
        let file = directory.appendingPathComponent(report.fileName)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            return file
        } catch {
            Self.log.error("results file failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    // MARK: Test and preview access

    /// Shows a photo with its result, as after a capture.
    func present(still state: LabStillState?) {
        stillGeneration += 1
        still = state
    }

    /// Shows a live state, as after some frames.
    func present(live state: LabLiveState) { live = state }

    func present(engine state: LabEngineState) { engineState = state }

    func present(evalFolder folder: LabPhotoFolder?, state: LabEvalState) {
        evalFolder = folder
        evalState = state
    }
}

enum LabBurstError: Error, CustomStringConvertible {
    case encode

    var description: String {
        switch self {
        case .encode: "could not encode the burst frame"
        }
    }
}

extension LabDetector {
    /// The default minimum outline score before an engine says otherwise (`DEFAULT_MIN_SCORE` 0.10 / 0.30).
    var defaultMinScoreFallback: Double { self == .learned ? 0.10 : defaultMinOutlineScore }
}

/// The device and the app, for the results file.
enum LabDevice {
    /// The hardware identifier, `iPhone16,2`; the simulator reports its host's model in `SIMULATOR_MODEL_IDENTIFIER`.
    static var model: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var system = utsname()
        uname(&system)
        return withUnsafePointer(to: &system.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
    }

    static var os: String { ProcessInfo.processInfo.operatingSystemVersionString }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(version) (\(build))"
    }
}
