// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The metadata persisted alongside a verified language pack.
public struct PackMeta: Codable, Equatable, Sendable {
    public let lang: String
    public let version: Int
    public let model: String
    public let dim: Int
    public let cards: Int
    public let modelSha256: String
    public let indexSha256: String
    public let keysSha256: String
    public let metadataCards: Int
    public let sets: Int
    public let printingsKept: Bool

    private enum CodingKeys: String, CodingKey {
        case lang, version, model, dim, cards, modelSha256, indexSha256, keysSha256, metadataCards, sets, printingsKept
    }

    public init(
        lang: String, version: Int, model: String, dim: Int, cards: Int, modelSha256: String,
        indexSha256: String, keysSha256: String, metadataCards: Int, sets: Int, printingsKept: Bool = true
    ) {
        self.lang = lang
        self.version = version
        self.model = model
        self.dim = dim
        self.cards = cards
        self.modelSha256 = modelSha256
        self.indexSha256 = indexSha256
        self.keysSha256 = keysSha256
        self.metadataCards = metadataCards
        self.sets = sets
        self.printingsKept = printingsKept
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        lang = try fields.decode(String.self, forKey: .lang)
        version = try fields.decode(Int.self, forKey: .version)
        model = try fields.decode(String.self, forKey: .model)
        dim = try fields.decode(Int.self, forKey: .dim)
        cards = try fields.decode(Int.self, forKey: .cards)
        modelSha256 = try fields.decode(String.self, forKey: .modelSha256)
        indexSha256 = try fields.decode(String.self, forKey: .indexSha256)
        keysSha256 = try fields.decode(String.self, forKey: .keysSha256)
        metadataCards = try fields.decode(Int.self, forKey: .metadataCards)
        sets = try fields.decode(Int.self, forKey: .sets)
        printingsKept = try fields.decodeIfPresent(Bool.self, forKey: .printingsKept) ?? false
    }
}

public enum PackDownload: Equatable, Sendable {
    case full(PackEntry)
    case deltas(PackEntry, chain: [PackDelta])

    public var entry: PackEntry {
        switch self {
        case let .full(entry), let .deltas(entry, _): entry
        }
    }

    public var size: Int64 {
        switch self {
        case let .full(entry): entry.size
        case let .deltas(_, chain): packDownloadSize(chain.map(\.size))
        }
    }
}

public struct SyncPlan: Equatable, Sendable {
    public let model: PackModel?
    public let downloadModel: Bool
    public let modelChange: Bool
    public let downloads: [String: PackDownload]
    public let remove: Set<String>
    public let unavailable: Set<String>

    public var isEmpty: Bool { !downloadModel && downloads.isEmpty && remove.isEmpty }
}

public enum PackPlanner {
    public static func pick(installed: PackMeta?, entry: PackEntry) -> PackDownload? {
        guard let installed, installed.modelSha256.lowercased() == entry.modelSha256?.lowercased(),
              installed.printingsKept else { return .full(entry) }
        if installed.version == entry.version { return nil }
        guard let chain = deltaChain(from: installed.version, entry: entry) else { return .full(entry) }
        let download = PackDownload.deltas(entry, chain: chain)
        return download.size < entry.size ? download : .full(entry)
    }

    public static func deltaChain(from: Int, entry: PackEntry) -> [PackDelta]? {
        let byFrom = Dictionary(entry.deltas.map { ($0.from, $0) }, uniquingKeysWith: { _, latest in latest })
        var chain: [PackDelta] = []
        var version = from
        while version < entry.version {
            guard let next = byFrom[version], next.to > version else { return nil }
            chain.append(next)
            version = next.to
        }
        return version == entry.version ? chain : nil
    }

    public static func plan(
        catalog: PackCatalog, activeModel: String?, modelOk: Bool, installed: [String: PackMeta],
        wanted: Set<String>, forceFull: Set<String> = []
    ) -> SyncPlan {
        let candidates = wanted.compactMap { lang in
            catalog.packs[lang].flatMap { entry in
                entry.usable && catalog.modelOf(lang: lang) != nil ? entry : nil
            }
        }
        let frequencies = candidates.compactMap(\.model).reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        let target: String?
        if let activeModel, frequencies[activeModel] != nil {
            target = activeModel
        } else {
            target = frequencies.keys.sorted {
                let left = frequencies[$0, default: 0]
                let right = frequencies[$1, default: 0]
                return left == right ? utf16Less($0, $1) : left > right
            }.first
        }
        let usable = candidates.filter { $0.model == target }
        let modelChange = activeModel != nil && target != nil && target != activeModel
        var downloads: [String: PackDownload] = [:]
        for entry in usable {
            downloads[entry.lang] = modelChange || forceFull.contains(entry.lang)
                ? .full(entry)
                : pick(installed: installed[entry.lang], entry: entry)
        }
        return SyncPlan(
            model: target.flatMap { catalog.models[$0] },
            downloadModel: target != nil && (target != activeModel || !modelOk),
            modelChange: modelChange, downloads: downloads, remove: Set(installed.keys).subtracting(wanted),
            unavailable: wanted.subtracting(usable.map(\.lang))
        )
    }
}
