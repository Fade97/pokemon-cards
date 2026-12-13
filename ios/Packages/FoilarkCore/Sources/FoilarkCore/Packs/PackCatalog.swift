// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

public struct UnsupportedPackFormatException: Error, Equatable, Sendable {
    public let version: Int?
}

public struct PackFile: Decodable, Equatable, Sendable {
    public let path: String
    public let size: Int64
    public let sha256: String

    private enum CodingKeys: String, CodingKey { case path, size, sha256 }

    public init(path: String, size: Int64, sha256: String) throws {
        let hash = sha256.lowercased()
        guard !path.isEmpty, !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else {
            throw PackIntegrityException("bad pack path \(path)")
        }
        guard hash.utf8.count == 64, hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw PackIntegrityException("bad sha256 for \(path)")
        }
        guard size >= 0 else { throw PackIntegrityException("bad size for \(path)") }
        self.path = path
        self.size = size
        self.sha256 = hash
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            path: fields.decode(String.self, forKey: .path),
            size: fields.decode(Int64.self, forKey: .size),
            sha256: fields.decode(String.self, forKey: .sha256)
        )
    }

    public func verify(_ bytes: Data) throws {
        guard bytes.count == size else { throw PackIntegrityException("\(path): expected \(size) bytes, got \(bytes.count)") }
        try PackChecksums.verify(file: path, bytes: bytes, expected: sha256)
    }
}

public struct PackModel: Equatable, Sendable {
    public let id: String
    public let embedder: PackFile
    public let corners: PackFile?
    public let dim: Int
    public let inputSize: Int

    public var size: Int64 { packDownloadSize([embedder.size, corners?.size ?? 0]) }

    fileprivate struct Document: Decodable {
        let embedder: PackFile
        let corners: PackFile?
        let dim: Int
        let inputSize: Int?

        func model(id: String) -> PackModel {
            PackModel(id: id, embedder: embedder, corners: corners, dim: dim, inputSize: inputSize ?? 224)
        }
    }
}

public struct DeltaResult: Decodable, Equatable, Sendable {
    public let indexSha256: String?
    public let keysSha256: String
    public let cards: Int
    public let metadataCards: Int
}

private struct PackFiles: Decodable {
    let cards: PackFile
    let index: PackFile?
}

public struct PackDelta: Decodable, Equatable, Sendable {
    public let from: Int
    public let to: Int
    public let cards: PackFile
    public let index: PackFile?
    public let size: Int64
    public let result: DeltaResult

    private enum CodingKeys: String, CodingKey { case from, to, files, size, result }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let files = try fields.decode(PackFiles.self, forKey: .files)
        from = try fields.decode(Int.self, forKey: .from)
        to = try fields.decode(Int.self, forKey: .to)
        cards = files.cards
        index = files.index
        size = try fields.decode(Int64.self, forKey: .size)
        result = try fields.decode(DeltaResult.self, forKey: .result)
        guard size >= 0 else { throw PackIntegrityException("bad delta size for \(cards.path)") }
    }
}

public struct PackEntry: Equatable, Sendable {
    public let lang: String
    public let version: Int
    public let model: String?
    public let dim: Int
    public let cards: Int
    public let modelSha256: String?
    public let indexSha256: String?
    public let keysSha256: String
    public let metadataCards: Int
    public let sets: Int
    public let cardsFile: PackFile
    public let indexFile: PackFile?
    public let size: Int64
    public let deltas: [PackDelta]

    public var usable: Bool {
        model != nil && modelSha256 != nil && indexSha256 != nil && indexFile != nil && cards > 0
    }

    fileprivate struct Document: Decodable {
        let version: Int
        let model: String?
        let dim: Int?
        let cards: Int?
        let modelSha256: String?
        let indexSha256: String?
        let keysSha256: String
        let metadataCards: Int?
        let sets: Int?
        fileprivate let files: PackFiles
        let size: Int64
        let deltas: [PackDelta]?

        func entry(lang: String) throws -> PackEntry {
            guard size >= 0 else { throw PackIntegrityException("bad pack size for \(lang)") }
            return PackEntry(
                lang: lang, version: version, model: model, dim: dim ?? 0, cards: cards ?? 0,
                modelSha256: modelSha256, indexSha256: indexSha256, keysSha256: keysSha256,
                metadataCards: metadataCards ?? 0, sets: sets ?? 0, cardsFile: files.cards,
                indexFile: files.index, size: size, deltas: deltas ?? []
            )
        }
    }
}

public struct PackCatalog: Decodable, Equatable, Sendable {
    public static let formatVersion = 1

    public let generatedAt: String?
    public let models: [String: PackModel]
    public let packs: [String: PackEntry]

    private enum CodingKeys: String, CodingKey { case formatVersion, generatedAt, models, packs }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try Self.checkFormat(fields.decodeIfPresent(Int.self, forKey: .formatVersion))
        generatedAt = try fields.decodeIfPresent(String.self, forKey: .generatedAt)
        let modelDocuments = try fields.decodeIfPresent([String: PackModel.Document].self, forKey: .models) ?? [:]
        let packDocuments = try fields.decodeIfPresent([String: PackEntry.Document].self, forKey: .packs) ?? [:]
        models = Dictionary(uniqueKeysWithValues: modelDocuments.map { ($0.key, $0.value.model(id: $0.key)) })
        packs = try Dictionary(uniqueKeysWithValues: packDocuments.map { try ($0.key, $0.value.entry(lang: $0.key)) })
    }

    public static func parse(_ json: Data) throws -> PackCatalog {
        try JSONDecoder().decode(Self.self, from: json)
    }

    public func packSize(lang: String) -> Int64? { packs[lang]?.size }

    public func modelOf(lang: String) -> PackModel? {
        packs[lang]?.model.flatMap { models[$0] }
    }

    static func checkFormat(_ format: Int?) throws {
        guard format == formatVersion else { throw UnsupportedPackFormatException(version: format) }
    }
}

func packDownloadSize(_ sizes: [Int64]) -> Int64 {
    sizes.reduce(0) { total, size in
        let (sum, overflow) = total.addingReportingOverflow(size)
        return overflow ? .max : sum
    }
}
