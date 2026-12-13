// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore

/// One installed language pack: its verified metadata and the directory with its files. Port of `InstalledPack`.
struct InstalledPack: Equatable, Sendable {
    static let cardsName = "cards.json.gz"
    static let indexName = "index.bin"
    static let metaName = "pack.json"

    let meta: PackMeta
    let dir: URL

    var lang: String { meta.lang }
    var version: Int { meta.version }
    var cardsFile: URL { dir.appendingPathComponent(Self.cardsName) }
    var indexFile: URL { dir.appendingPathComponent(Self.indexName) }

    /// Bytes on disk.
    var size: Int64 { PackFileSystem.directorySize(dir) }
}

/// The shared embedder (and the optional learned corner detector). Port of `InstalledModel`.
struct InstalledModel: Equatable, Sendable {
    static let embedderName = "embedder.tflite"
    static let cornersName = "corners.tflite"
    static let metaName = "model.json"

    let id: String
    let dir: URL
    let dim: Int
    let embedderSha256: String
    let cornersSha256: String?

    var embedderFile: URL { dir.appendingPathComponent(Self.embedderName) }
    var cornersFile: URL? { cornersSha256 == nil ? nil : dir.appendingPathComponent(Self.cornersName) }
    var size: Int64 { PackFileSystem.directorySize(dir) }

    struct Document: Codable, Equatable {
        let id: String
        let dim: Int
        let embedderSha256: String
        let cornersSha256: String?
    }

    var document: Document { Document(id: id, dim: dim, embedderSha256: embedderSha256, cornersSha256: cornersSha256) }

    static func read(dir: URL) throws -> InstalledModel {
        let data = try Data(contentsOf: dir.appendingPathComponent(metaName))
        let document = try JSONDecoder().decode(Document.self, from: data)
        return InstalledModel(
            id: document.id, dir: dir, dim: document.dim,
            embedderSha256: document.embedderSha256, cornersSha256: document.cornersSha256
        )
    }
}

/// What is installed, as one consistent snapshot: the value the recognition engine loads from (model file, corner
/// model file, per language the index and cards file and the version). Port of `InstalledPacks`.
struct InstalledPacks: Equatable, Sendable {
    var model: InstalledModel?
    var packs: [String: InstalledPack]
    /// Languages whose pack failed a check; recognition skips them until a fresh download replaces them.
    var broken: Set<String> = []
    /// The model file failed its check: nothing can be recognized until it is downloaded again.
    var modelBroken = false
    /// Installed pack directory name per language whose cards are in the card catalog.
    var catalogFilled: [String: String] = [:]

    static let empty = InstalledPacks(model: nil, packs: [:])

    /// Languages recognition can use.
    var usable: Set<String> {
        guard model != nil, !modelBroken else { return [] }
        return Set(packs.keys).subtracting(broken)
    }

    var isEmpty: Bool { packs.isEmpty }

    /// Installed, usable languages whose cards are not in the card catalog yet (an import still to run, or one that
    /// failed): search and the collection don't know their cards until it succeeds (review d5a).
    var catalogPending: Set<String> {
        Set(packs.filter { lang, pack in catalogFilled[lang] != pack.dir.lastPathComponent && !broken.contains(lang) }.keys)
    }

    /// The embedder file recognition loads, nil without a model.
    var modelFileURL: URL? { model?.embedderFile }

    /// The learned corner detector, nil when the model has none.
    var cornerModelURL: URL? { model?.cornersFile }

    /// The installed version per language.
    var versions: [String: Int] { packs.mapValues(\.version) }

    /// The index file per usable language.
    var indexFileURLs: [String: URL] { packs.filter { usable.contains($0.key) }.mapValues(\.indexFile) }

    /// The cards file per usable language.
    var cardsFileURLs: [String: URL] { packs.filter { usable.contains($0.key) }.mapValues(\.cardsFile) }
}
