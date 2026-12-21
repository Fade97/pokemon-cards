// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import os

/// Demo and screenshot mode: the launch argument `-FoilarkDemo` starts the app on a populated, offline copy of itself,
/// so every screen shows real UI in the simulator (UI tests, App Store screenshots) without network or camera.
///
/// - an in-memory database with `DebugTools`' sample collection (three sets, three languages, every finish, a slab,
///   a binder), prices from today with three months of history, a wishlist, three review items and two price alerts;
/// - a pack state with English and German installed and a stored catalog (the catalog request is answered with
///   "not modified" on the device, nothing leaves it);
/// - the camera replaced by `StillImageFrameSource` and recognition by a scripted engine that "sees" Charizard ex;
/// - Pro on (debug builds) with a token that never reaches the network, since every month counts as fetched; with
///   `-FoilarkDemoFree` as well, Pro stays off, for the screens as most people see them.
///
/// Nothing is written outside a temporary directory and the `foilark.demo` defaults suite, which starts empty.
enum DemoMode {
    static let launchArgument = "-FoilarkDemo"
    static let freeArgument = "-FoilarkDemoFree"
    static let defaultsSuite = "foilark.demo"

    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "Demo")

    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(launchArgument) }

    /// Pro is on in the demo unless `-FoilarkDemoFree` asks for the free app.
    static var isPro: Bool { !ProcessInfo.processInfo.arguments.contains(freeArgument) }

    /// The card the scripted engine recognizes on the Scan screen.
    static let scanCard = RefCard(
        key: "en/sv03.5-006", cardId: "sv03.5-006", lang: "en", setId: "sv03.5", setName: "151", localId: "006",
        official: 165, name: "Charizard ex", imageUrl: "https://assets.tcgdex.net/en/sv/sv03.5/006",
        printingVariants: Printings.ofKeys(["holo"])
    )

    @MainActor
    static func makeContainer() -> AppContainer {
        let defaults = UserDefaults(suiteName: defaultsSuite) ?? .standard
        defaults.removePersistentDomain(forName: defaultsSuite)
        let files = FileManager.default.temporaryDirectory
            .appendingPathComponent("foilark-demo-\(UUID().uuidString)", isDirectory: true)

        let settings = AppSettingsStore(defaults: defaults)
        settings.priceSource = .cardmarket
        #if DEBUG
        settings.debugPro = isPro
        #endif
        let preferences = PackPreferences(defaults: defaults)
        preferences.pickerDone = true
        preferences.wanted = ["en", "de"]
        preferences.lastPolledAt = Date()

        let packs: PackManager?
        do {
            packs = try makePacks(root: files.appendingPathComponent("packs", isDirectory: true), preferences: preferences)
        } catch {
            log.error("demo packs failed: \(String(describing: error), privacy: .public)")
            packs = nil
        }
        let container = AppContainer(defaults: defaults, packs: packs, settings: settings, packPreferences: preferences)
        let pro = isPro
        let database = try? AppDatabase.inMemory()
        let images = CardImageService(
            disk: DiskImageCache(directory: files.appendingPathComponent("card_images", isDirectory: true)),
            scans: ScanImageStore(directory: files.appendingPathComponent("scans", isDirectory: true))
        )
        AppBootstrap.install(
            into: container, database: database, importer: nil, defaults: defaults, filesDirectory: files, images: images,
            uploader: HTTPContributionUploader(baseURL: AppBootstrap.apiBaseURL),
            entitlements: DebugEntitlements(
                current: { pro }, changes: { AsyncStream { $0.yield(pro) } }, testToken: "demo"
            ),
            priceApi: OfflinePriceApi(), historyApi: OfflinePriceApi()
        )
        container.scanPacks = PreviewScanPacks(load: .loaded(PreviewScanEngine(shot: PreviewScanEngine.held(scanCard))))
        container.makeFrameSource = { _, urls in FrameSourceFactory.make(mode: .demo, stillImageURLs: urls) }

        if let database {
            let queue = container.reviewQueue
            Task {
                do {
                    try await seed(database: database, reviewQueue: queue)
                } catch {
                    log.error("demo data failed: \(String(describing: error), privacy: .public)")
                }
            }
        }
        return container
    }

    // MARK: Data

    /// The sample collection plus what the demo shows beyond it: a wishlist, price history, alerts, review items.
    static func seed(database: AppDatabase, reviewQueue: ReviewQueueRepository?, now: Instant = .now()) async throws {
        try await DebugTools.addSampleData(database: database, pricesAt: now.minus(days: 1), now: now)
        try await database.write { db in
            let wishlist = WishlistDao(db)
            for (cardId, language) in [("sv03.5-151", "de"), ("sv03.5-009", "de"), ("sv08-057", "de"), ("sv03.5-002", "en")] {
                _ = try wishlist.insert(WantedCardEntity(cardId: cardId, cardLanguage: language, createdAt: now))
            }

            let alerts = PriceAlertDao(db)
            try alerts.upsert(PriceAlertEntity(
                uuid: "demo-alert-charizard", cardId: "sv03.5-006", cardLanguage: "de", source: .cardmarket, variant: .normal,
                direction: .above, thresholdMinor: 4500, currency: "EUR", createdAt: now.minus(days: 20), triggeredAt: nil,
                armed: true
            ))
            try alerts.upsert(PriceAlertEntity(
                uuid: "demo-alert-mew", cardId: "sv03.5-151", cardLanguage: "en", source: .cardmarket, variant: .normal,
                direction: .below, thresholdMinor: 1800, currency: "EUR", createdAt: now.minus(days: 40),
                triggeredAt: now.minus(days: 3), armed: false
            ))

            let history = PriceHistoryDao(db)
            let (rows, fetches) = historyRows(today: now.utcDate, fetchedAt: now)
            try history.insertHistory(rows)
            try history.insertFetches(fetches)
        }
        if let reviewQueue { try await DebugTools.addSampleReviewItems(queue: reviewQueue) }
    }

    /// Daily prices for the last three months, ending at today's cached price: a gentle drift with a little noise, the
    /// same series for both finishes a card is priced in. Every month counts as fetched, so no chart asks the network.
    static func historyRows(today: LocalDate, fetchedAt: Instant) -> ([PriceHistoryEntity], [PriceHistoryFetchEntity]) {
        let series: [(cardId: String, end: Int64, start: Int64)] = [
            ("sv03.5-006", 3890, 3120), ("sv03.5-151", 1760, 1980), ("sv03.5-003", 420, 360), ("sv03.5-009", 590, 610),
            ("sv03.5-025", 110, 95), ("sv03.5-001", 35, 40), ("sv03.5-004", 25, 22), ("sv08-057", 590, 640),
        ]
        let days = 95
        let first = today.minus(days: Int64(days - 1))
        var rows: [PriceHistoryEntity] = []
        var fetches: [PriceHistoryFetchEntity] = []
        var months: [String] = []
        for item in series {
            // Month → (days, amounts), in order.
            var byMonth: [String: (days: [String], amounts: [String])] = [:]
            for offset in 0..<days {
                let date = first.plus(days: Int64(offset))
                let month = String(format: "%04d-%02d", date.year, date.month)
                if !months.contains(month) { months.append(month) }
                let t = Double(offset) / Double(days - 1)
                // Two slow waves of different length, so the line looks like a market, not a metronome.
                let phase = Double(item.end % 7)
                let wobble = sin(Double(offset) * 0.21 + phase) * 0.02 + sin(Double(offset) * 0.057 + phase * 2) * 0.03
                let amount = Double(item.start) + (Double(item.end) - Double(item.start)) * t
                let value = offset == days - 1 ? item.end : Int64((amount * (1 + wobble)).rounded())
                byMonth[month, default: ([], [])].days.append(String(date.day))
                byMonth[month, default: ([], [])].amounts.append(String(value))
            }
            for (month, values) in byMonth {
                for variant in [PriceVariant.normal, .holo, .reverseHolo] {
                    rows.append(PriceHistoryEntity(
                        cardId: item.cardId, source: .cardmarket, variant: variant, month: month,
                        days: values.days.joined(separator: ","), amounts: values.amounts.joined(separator: ",")
                    ))
                }
            }
        }
        // Every sample card counts as fetched, with history or without (the JP cards), so no chart asks the network.
        for cardId in Set(DebugTools.sampleCards.map(\.id)).sorted() {
            for month in months { fetches.append(PriceHistoryFetchEntity(cardId: cardId, month: month, fetchedAt: fetchedAt)) }
        }
        return (rows, fetches)
    }

    // MARK: Packs

    private static let demoHash = String(repeating: "d", count: 64)

    /// A pack manager with English and German installed on demo files and a stored catalog that also offers French
    /// and Japanese. Its HTTP client answers every request with 304, so opening the languages finds the catalog
    /// current without a network.
    @MainActor
    static func makePacks(root: URL, preferences: PackPreferences) throws -> PackManager {
        let store = PackStore(root: root)
        var dirs: [String: URL] = [:]
        for lang in ["en", "de"] {
            let dir = try store.newPackDir(lang: lang, version: 1)
            try store.writePack(
                dir: dir, cardsData: Data(count: 2_048), indexData: Data(count: 4_096),
                meta: PackMeta(
                    lang: lang, version: 1, model: "demo", dim: 4, cards: 21, modelSha256: demoHash, indexSha256: demoHash,
                    keysSha256: demoHash, metadataCards: 21, sets: 3
                )
            )
            dirs[lang] = dir
        }
        let modelDir = try store.newModelDir(id: "demo")
        let embedder = root.appendingPathComponent("demo-embedder.tflite")
        try Data(count: 1_024).write(to: embedder)
        try store.writeModel(
            dir: modelDir,
            model: InstalledModel(id: "demo", dir: modelDir, dim: 4, embedderSha256: demoHash, cornersSha256: nil),
            embedder: embedder, corners: nil
        )
        try store.commit { change in
            change.model = modelDir
            change.packs = dirs
            change.catalogFilled = dirs.mapValues(\.lastPathComponent)
        }
        try store.saveCatalog(body: catalogJSON(), etag: "\"demo\"")
        let http = PackHttp(downloadDir: store.downloadDir, configuration: {
            let configuration = PackHttp.defaultConfiguration()
            configuration.protocolClasses = [DemoNotModifiedURLProtocol.self]
            return configuration
        })
        return PackManager(store: store, prefs: preferences, http: http)
    }

    static func catalogJSON() throws -> Data {
        func file(_ path: String, _ size: Int64) -> [String: Any] { ["path": path, "size": size, "sha256": demoHash] }
        let sizes: [String: Int64] = ["en": 41_800_000, "de": 39_200_000, "fr": 38_600_000, "ja": 52_300_000]
        var packs: [String: Any] = [:]
        for (lang, size) in sizes {
            let files: [String: Any] = [
                "cards": file("\(lang)/cards-1.json.gz", size / 4), "index": file("\(lang)/index-1.bin", size - size / 4),
            ]
            packs[lang] = [
                "version": 1, "model": "demo", "dim": 4, "cards": 21, "modelSha256": demoHash, "indexSha256": demoHash,
                "keysSha256": demoHash, "metadataCards": 21, "sets": 3, "size": size, "files": files,
            ] as [String: Any]
        }
        let document: [String: Any] = [
            "formatVersion": 1,
            "models": ["demo": ["embedder": file("models/demo.tflite", 18_400_000), "dim": 4] as [String: Any]],
            "packs": packs,
        ]
        return try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys])
    }
}

/// Demo mode's price backend: never reached, the cached prices and history are all there is.
struct OfflinePriceApi: PriceApi, PriceHistoryApi {
    func fetch(ids: [String]) async throws -> PriceBatch { throw URLError(.notConnectedToInternet) }

    func fetchMonth(_ month: YearMonth, sets: [String], token: String) async throws -> [String: HistoryMonth] {
        throw URLError(.notConnectedToInternet)
    }
}

/// Answers every request with `304 Not Modified`: demo mode's pack catalog is current without a network.
final class DemoNotModifiedURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url ?? URL(string: "https://localhost/")!
        if let response = HTTPURLResponse(url: url, statusCode: 304, httpVersion: "HTTP/1.1", headerFields: [:]) {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
