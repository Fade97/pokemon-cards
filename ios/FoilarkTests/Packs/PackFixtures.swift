// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore

@testable import Foilark

/// Small packs (dim 4) and a fake pack service, built the way ml/packs.py builds the real ones.
/// Port of `PackFixtures.kt`.
struct FxSet: Equatable {
    let id: String
    var name: String
    var official = 10
    var abbreviation: String?

    init(_ id: String, name: String? = nil, official: Int = 10, abbreviation: String? = nil) {
        self.id = id
        self.name = name ?? "Set \(id)"
        self.official = official
        self.abbreviation = abbreviation
    }
}

struct FxCard: Equatable {
    let id: String
    var name: String
    var image: String?
    var printings: [String]?

    init(_ id: String, name: String? = nil, image: String? = "default", printings: [String]? = nil) {
        self.id = id
        self.name = name ?? "Card \(id)"
        self.image = image == "default" ? "https://assets.tcgdex.net/x/\(id)" : image
        self.printings = printings
    }

    var setId: String { String(id.split(separator: "-").first ?? "") }
    var localId: String { String(id.split(separator: "-").last ?? "") }
}

/// A pack with `cards`; every card with an image gets an index row (seeded by its id).
struct FxPack {
    static let dim = 4

    let lang: String
    let version: Int
    let sets: [FxSet]
    let cards: [FxCard]
    let content: PackContent

    init(_ lang: String, _ version: Int, sets: [FxSet], cards: [FxCard]) {
        self.lang = lang
        self.version = version
        self.sets = sets
        self.cards = cards
        let setsJSON: [[String: Any]] = sets.map { set in
            var fields: [String: Any] = [
                "id": set.id, "name": set.name, "serieId": "sv", "serieName": "Scarlet & Violet",
                "releaseDate": "2023-01-01", "official": set.official, "total": set.official + 2,
            ]
            if let abbreviation = set.abbreviation { fields["abbreviation"] = abbreviation }
            return fields
        }
        let cardsJSON: [[String: Any]] = cards.map { card in
            var fields: [String: Any] = [
                "id": card.id, "setId": card.setId, "localId": card.localId, "name": card.name, "indexed": card.image != nil,
            ]
            if let image = card.image { fields["image"] = image }
            if let printings = card.printings { fields["printings"] = printings }
            return fields
        }
        let document: [String: Any] = ["formatVersion": 1, "lang": lang, "version": version, "sets": setsJSON, "cards": cardsJSON]
        // swiftlint:disable:next force_try
        let cardFile = try! PackCards.parseJSON(JSONSerialization.data(withJSONObject: document))
        var index = Data()
        for id in cardFile.indexedIds { index.append(Self.row(for: id)) }
        // swiftlint:disable:next force_try
        content = try! PackContent(cardFile: cardFile, index: index, dim: Self.dim)
    }

    var cardsJsonGz: Data {
        // swiftlint:disable:next force_try
        try! content.cardFile.cardsJsonGz()
    }

    var index: Data { content.index }

    /// The index rows by card id.
    var rows: [String: Data] {
        var rows: [String: Data] = [:]
        let width = Self.dim * 4
        for (offset, id) in content.indexedIds.enumerated() {
            rows[id] = content.index.subdata(in: offset * width..<(offset + 1) * width)
        }
        return rows
    }

    /// A deterministic float32 row for `id`.
    static func row(for id: String) -> Data {
        var seed: UInt64 = 1_469_598_103_934_665_603
        for byte in id.utf8 { seed = (seed ^ UInt64(byte)) &* 1_099_511_628_211 }
        var bytes = Data()
        for i in 0..<dim {
            let value = Float((seed % 1000 &+ UInt64(i) &* 7) % 97) / 97
            withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
        }
        return bytes
    }

    /// compute_delta + delta_document of ml/packs.py: the delta's card file and its rows.
    static func delta(from old: FxPack, to new: FxPack) -> (doc: Data, rows: Data) {
        let oldSets = Dictionary(old.content.cardFile.sets.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let newSets = new.content.cardFile.sets
        let oldCards = Dictionary(old.content.cardFile.cards.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let oldRows = old.rows
        let newRows = new.rows
        let upsert = new.content.cardFile.cards.filter { card in oldCards[card.id] != card || oldRows[card.id] != newRows[card.id] }
        let document: [String: Any] = [
            "formatVersion": 1, "lang": new.lang, "from": old.version, "to": new.version,
            "upsertSets": newSets.filter { oldSets[$0.id] != $0 }.map(json),
            "removeSets": Set(oldSets.keys).subtracting(newSets.map(\.id)).sorted(),
            "upsert": upsert.map { card -> [String: Any] in
                var fields = json(card)
                fields["indexed"] = newRows[card.id] != nil
                return fields
            },
            "remove": Set(oldCards.keys).subtracting(new.content.cardFile.cards.map(\.id)).sorted(),
        ]
        var rows = Data()
        for card in upsert { if let row = newRows[card.id] { rows.append(row) } }
        // swiftlint:disable:next force_try
        return (FixtureGzip.stored(try! JSONSerialization.data(withJSONObject: document)), rows)
    }

    private static func json<T: Encodable>(_ value: T) -> [String: Any] {
        // swiftlint:disable:next force_try
        let data = try! JSONEncoder().encode(value)
        // swiftlint:disable:next force_try
        return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    }

    /// `PackContent.verify` takes what the catalog promises for the finished pack.
    static func result(of pack: FxPack) -> DeltaResult {
        let fields: [String: Any] = [
            "indexSha256": PackChecksums.sha256Hex(pack.index), "keysSha256": pack.content.cardFile.keysSha256(),
            "cards": pack.content.indexedIds.count, "metadataCards": pack.content.cardFile.cards.count,
        ]
        // swiftlint:disable:next force_try
        return try! JSONDecoder().decode(DeltaResult.self, from: JSONSerialization.data(withJSONObject: fields))
    }
}

/// A gzip file of stored blocks, what `PackCards.cardsJsonGz` writes too.
enum FixtureGzip {
    static func stored(_ data: Data) -> Data {
        var out = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 255])
        var offset = 0
        repeat {
            let size = min(data.count - offset, 65_535)
            out.append(offset + size >= data.count ? 1 : 0)
            out.append(contentsOf: [
                UInt8(truncatingIfNeeded: size), UInt8(truncatingIfNeeded: size >> 8),
                UInt8(truncatingIfNeeded: ~size), UInt8(truncatingIfNeeded: ~size >> 8),
            ])
            out.append(data.subdata(in: offset..<offset + size))
            offset += size
        } while offset < data.count
        for value in [crc32(data), UInt32(truncatingIfNeeded: data.count)] {
            out.append(contentsOf: (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * UInt32($0))) })
        }
        return out
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffff_ffff
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xedb8_8320 : crc >> 1 }
        }
        return ~crc
    }
}

/// What the fake server saw of one request.
struct RecordedRequest: Equatable {
    let path: String
    let range: String?
    let ifNoneMatch: String?
    let allowsExpensiveNetworkAccess: Bool
    let allowsConstrainedNetworkAccess: Bool
}

/// The backend's pack routes in memory: ETag/`If-None-Match` on the catalog, a single `Range` → `206`. `corrupt` serves
/// other bytes for a path than the catalog promises; `dropAfter` cuts a download off after that many bytes, once.
final class FakePackServer: @unchecked Sendable {
    private struct State {
        var files: [String: Data] = [:]
        var corrupt: [String: Data] = [:]
        var dropAfter: [String: Int] = [:]
        var status: [String: Int] = [:]
        var requests: [RecordedRequest] = []
        var models: [String: Any] = [:]
        var packs: [String: Any] = [:]
        var generation = 0
        var catalogOverride: String?
    }

    struct Reply {
        let status: Int
        let headers: [String: String]
        let body: Data
        let dropAfter: Int?
    }

    private let lock = NSLock()
    private var state = State()

    private func with<T>(_ body: (inout State) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&state)
    }

    var files: [String: Data] {
        get { with { $0.files } }
        set { with { $0.files = newValue } }
    }

    var corrupt: [String: Data] {
        get { with { $0.corrupt } }
        set { with { $0.corrupt = newValue } }
    }

    var dropAfter: [String: Int] {
        get { with { $0.dropAfter } }
        set { with { $0.dropAfter = newValue } }
    }

    /// A status for a path instead of its file (404, 429, 500).
    var status: [String: Int] {
        get { with { $0.status } }
        set { with { $0.status = newValue } }
    }

    var catalogOverride: String? {
        get { with { $0.catalogOverride } }
        set { with { $0.catalogOverride = newValue } }
    }

    var requests: [RecordedRequest] { with { $0.requests } }

    func clearRequests() { with { $0.requests = [] } }

    func paths() -> [String] { requests.map(\.path) }

    func removeFile(_ path: String) { with { $0.files[path] = nil } }

    private static func fileJSON(_ path: String, _ bytes: Data) -> [String: Any] {
        ["path": path, "size": bytes.count, "sha256": PackChecksums.sha256Hex(bytes)]
    }

    private func catalogJSON(_ state: State) -> String {
        if let override = state.catalogOverride { return override }
        let document: [String: Any] = [
            "formatVersion": 1, "generatedAt": "2026-11-17T03:00:00Z", "models": state.models, "packs": state.packs,
        ]
        // swiftlint:disable:next force_try
        return String(decoding: try! JSONSerialization.data(withJSONObject: document, options: [.sortedKeys]), as: UTF8.self)
    }

    private func etagValue(_ state: State) -> String {
        var hash: UInt64 = 1_469_598_103_934_665_603
        for byte in catalogJSON(state).utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        return "\"c\(state.generation)-\(hash)\""
    }

    /// Publishes a model; returns its id.
    func publishModel(_ name: String, _ bytes: Data, corners: Data? = nil) -> String {
        let id = "\(name)-\(PackChecksums.sha256Hex(bytes).prefix(12))"
        with { state in
            state.files["models/\(id).tflite"] = bytes
            var entry: [String: Any] = [
                "embedder": Self.fileJSON("models/\(id).tflite", bytes), "dim": FxPack.dim, "inputSize": 224,
            ]
            if let corners {
                state.files["models/corners-\(id).tflite"] = corners
                entry["corners"] = Self.fileJSON("models/corners-\(id).tflite", corners)
            }
            state.models[id] = entry
            state.generation += 1
        }
        return id
    }

    /// Publishes `pack` for `modelId`, with deltas from each of `bases` (oldest first).
    func publish(
        _ pack: FxPack, model modelId: String, bases: [FxPack] = [],
        /// Changes a delta's rows after the result hashes were taken (its file checksum still matches).
        tamperDeltaRows: (Data) -> Data = { $0 }
    ) {
        let lang = pack.lang
        let version = pack.version
        let cards = pack.cardsJsonGz
        let index = pack.index
        with { state in
            state.files["\(lang)/cards-\(version).json.gz"] = cards
            state.files["\(lang)/index-\(version).bin"] = index
            let modelSha = PackChecksums.sha256Hex(state.files["models/\(modelId).tflite"] ?? Data())
            var deltas: [[String: Any]] = []
            for base in bases {
                let (doc, cleanRows) = FxPack.delta(from: base, to: pack)
                let rows = tamperDeltaRows(cleanRows)
                let name = "\(lang)/delta-\(base.version)-\(version)"
                state.files["\(name).json.gz"] = doc
                var files: [String: Any] = ["cards": Self.fileJSON("\(name).json.gz", doc)]
                if !rows.isEmpty {
                    state.files["\(name).bin"] = rows
                    files["index"] = Self.fileJSON("\(name).bin", rows)
                }
                deltas.append([
                    "from": base.version, "to": version, "files": files, "size": doc.count + rows.count,
                    "result": [
                        "indexSha256": PackChecksums.sha256Hex(index), "keysSha256": pack.content.cardFile.keysSha256(),
                        "cards": pack.content.indexedIds.count, "metadataCards": pack.content.cardFile.cards.count,
                    ] as [String: Any],
                ])
            }
            state.packs[lang] = [
                "version": version, "builtAt": "2026-11-17T03:00:00Z", "model": modelId, "dim": FxPack.dim,
                "cards": pack.content.indexedIds.count, "modelSha256": modelSha, "indexSha256": PackChecksums.sha256Hex(index),
                "keysSha256": pack.content.cardFile.keysSha256(), "metadataCards": pack.content.cardFile.cards.count,
                "sets": pack.sets.count,
                "files": [
                    "cards": Self.fileJSON("\(lang)/cards-\(version).json.gz", cards),
                    "index": Self.fileJSON("\(lang)/index-\(version).bin", index),
                ],
                "size": cards.count + index.count, "deltas": deltas,
            ] as [String: Any]
            state.generation += 1
        }
    }

    func handle(_ request: URLRequest) -> Reply {
        let path = (request.url?.path ?? "").replacingOccurrences(of: "/v1/packs/", with: "")
        let range = request.value(forHTTPHeaderField: "Range")
        let ifNoneMatch = request.value(forHTTPHeaderField: "If-None-Match")
        return with { state in
            state.requests.append(RecordedRequest(
                path: path, range: range, ifNoneMatch: ifNoneMatch,
                allowsExpensiveNetworkAccess: request.allowsExpensiveNetworkAccess,
                allowsConstrainedNetworkAccess: request.allowsConstrainedNetworkAccess
            ))
            if let code = state.status[path] { return Reply(status: code, headers: ["Retry-After": "7"], body: Data(), dropAfter: nil) }
            if path == "catalog.json" {
                let current = etagValue(state)
                if ifNoneMatch == current { return Reply(status: 304, headers: [:], body: Data(), dropAfter: nil) }
                return Reply(status: 200, headers: ["ETag": current], body: Data(catalogJSON(state).utf8), dropAfter: nil)
            }
            guard let bytes = state.corrupt[path] ?? state.files[path] else {
                return Reply(status: 404, headers: [:], body: Data(), dropAfter: nil)
            }
            if let range {
                let start = Int(range.replacingOccurrences(of: "bytes=", with: "").replacingOccurrences(of: "-", with: "")) ?? 0
                if start >= bytes.count { return Reply(status: 416, headers: [:], body: Data(), dropAfter: nil) }
                return Reply(
                    status: 206, headers: ["Content-Range": "bytes \(start)-\(bytes.count - 1)/\(bytes.count)"],
                    body: bytes.subdata(in: start..<bytes.count), dropAfter: nil
                )
            }
            return Reply(status: 200, headers: [:], body: bytes, dropAfter: state.dropAfter.removeValue(forKey: path))
        }
    }
}

/// Serves `FakePackServer` to a `URLSession` configured with it.
final class MockPackProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var server: FakePackServer?

    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockPackProtocol.self]
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 10
        return configuration
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let server = Self.server else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let reply = server.handle(request)
        guard let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let body = reply.dropAfter.map { reply.body.prefix($0) }.map { Data($0) } ?? reply.body
        var offset = 0
        while offset < body.count {
            let end = min(offset + 16 * 1024, body.count)
            client?.urlProtocol(self, didLoad: body.subdata(in: offset..<end))
            offset = end
        }
        if reply.dropAfter != nil {
            // The connection breaks a moment after the first bytes, as on a phone leaving the Wi-Fi: the head and the
            // data are processed before the error arrives.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { [self] in
                self.client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            }
        } else {
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

/// Records what a pack import was given.
final class RecordingImporter: PackCatalogImporting, @unchecked Sendable {
    struct Import: Equatable {
        let lang: String
        let setIds: [String]
        let cardIds: [String]
        let cards: [PackCard]
    }

    struct Failure: Error {}

    private let lock = NSLock()
    private var recorded: [Import] = []
    private var failingLanguages: Set<String> = []

    /// Imports of these languages throw (the database refused the write).
    var failing: Set<String> {
        get { lock.withLock { failingLanguages } }
        set { lock.withLock { failingLanguages = newValue } }
    }

    var imports: [Import] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func importPack(lang: String, sets: [PackSet], cards: [PackCard]) async throws {
        if failing.contains(lang) { throw Failure() }
        let record = Import(lang: lang, setIds: sets.map(\.id), cardIds: cards.map(\.id), cards: cards)
        lock.withLock { recorded.append(record) }
    }
}
