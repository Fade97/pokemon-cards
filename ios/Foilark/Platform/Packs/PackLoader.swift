// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore
import os

/// The installed packs, checked and loaded for the recognition engine (the index rows memory-mapped).
/// Port of `LoadedPacks`.
struct LoadedPacks: Sendable {
    let model: InstalledModel
    /// Keeps the snapshot's directories from garbage collection; `index.keepAlive` holds it too, so an engine built
    /// from `index` keeps the files alive until it is released.
    let lease: PackLease?
    let modelBytes: Data
    /// The index rows of every usable language, one mapped segment per language, in card order.
    let index: ReferenceIndex
    let languages: Set<String>
    var dim: Int { index.dim }
}

/// `loaded` is nil when no language is usable; `broken` and `modelBroken` go back to the `PackManager`. `from` is the
/// snapshot that was loaded: a sync may have replaced its directories since, and their failures say nothing about the
/// new ones. Port of `PackLoad`.
struct PackLoad: Sendable {
    let loaded: LoadedPacks?
    let broken: Set<String>
    let modelBroken: Bool
    let from: InstalledPacks
}

/// The checks on load (docs/packs.md, "Checks"): SHA-256 of the model = `modelSha256`, SHA-256 of `index.bin` =
/// `indexSha256`, its size = `cards × dim × 4`, and the card file's indexed ids = `keysSha256`. A pack that fails is
/// reported broken and left out; the others still load. Hashing tens of megabytes on every start is wasted work, so a
/// passed check is remembered with the file's size and modification time and repeated when either changes.
/// Port of `PackLoader.kt`.
enum PackLoader {
    private static let verified = "verified"
    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "PackLoader")

    static func load(_ installed: InstalledPacks) -> PackLoad {
        // Taken before the first file is read: a commit from here on deletes none of these directories.
        let lease = PackLease(installed)
        guard let model = installed.model, !installed.modelBroken else {
            return PackLoad(loaded: nil, broken: [], modelBroken: installed.model != nil, from: installed)
        }
        let candidates = installed.packs.filter { !installed.broken.contains($0.key) }
        let modelBytes: Data
        do {
            modelBytes = try Data(contentsOf: model.embedderFile, options: .mappedIfSafe)
            if !isVerified(dir: model.dir, file: model.embedderFile) {
                try check(modelBytes, expected: model.embedderSha256, what: "model \(model.id)")
                markVerified(dir: model.dir, file: model.embedderFile)
            }
            if let corners = model.cornersFile, let sha = model.cornersSha256 {
                try check(file: corners, expected: sha, what: "corner model")
            }
        } catch {
            log.warning("model \(model.id, privacy: .public) failed its check: \(String(describing: error), privacy: .public)")
            return PackLoad(loaded: nil, broken: [], modelBroken: true, from: installed)
        }

        var broken = Set<String>()
        var cards: [RefCard] = []
        var segments: [Data] = []
        // Each index.bin is mapped, not read: the pages are clean and outside the heap.
        for (lang, pack) in candidates.sorted(by: { $0.key < $1.key }) {
            do {
                let meta = pack.meta
                guard meta.modelSha256.lowercased() == model.embedderSha256.lowercased() else {
                    throw PackIntegrityException("\(lang) was built for another model")
                }
                guard meta.dim == model.dim else {
                    throw PackIntegrityException("\(lang) has dim \(meta.dim), the model \(model.dim)")
                }
                let expectedSize = Int64(meta.cards) * Int64(meta.dim) * 4
                let actualSize = PackFileSystem.size(of: pack.indexFile)
                guard actualSize == expectedSize else {
                    throw PackIntegrityException("\(lang) index.bin has \(actualSize) bytes, expected \(expectedSize)")
                }
                if !isVerified(dir: pack.dir, file: pack.indexFile) {
                    try check(file: pack.indexFile, expected: meta.indexSha256, what: "\(lang) index.bin")
                    markVerified(dir: pack.dir, file: pack.indexFile)
                }
                let content = try PackCards.parse(cardsJsonGz: Data(contentsOf: pack.cardsFile))
                guard content.indexedIds.count == meta.cards, content.keysSha256() == meta.keysSha256.lowercased() else {
                    throw PackIntegrityException("\(lang) card file does not match its index")
                }
                let sets = Dictionary(content.sets.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
                let rows = try ReferenceIndex.mapVectors(file: pack.indexFile)
                guard Int64(rows.count) == expectedSize else { throw PackIntegrityException("\(lang) index.bin changed while loading") }
                let langCards = content.cards.filter { content.indexed.contains($0.id) }.map { card in
                    let set = sets[card.setId]
                    return RefCard(
                        key: "\(lang)/\(card.id)", cardId: card.id, lang: lang, setId: card.setId,
                        setName: set?.name ?? card.setId, localId: card.localId, official: set?.official ?? set?.total ?? 0,
                        name: card.name, imageUrl: card.image ?? "", unseen: false, printings: card.printings
                    )
                }
                segments.append(rows)
                cards.append(contentsOf: langCards)
            } catch {
                log.warning("language pack \(lang, privacy: .public) failed its check: \(String(describing: error), privacy: .public)")
                broken.insert(lang)
            }
        }
        guard cards.count >= 2, var index = try? ReferenceIndex(cards: cards, segments: segments, dim: model.dim) else {
            return PackLoad(loaded: nil, broken: broken, modelBroken: false, from: installed)
        }
        index.keepAlive = lease
        let languages = Set(candidates.keys).subtracting(broken)
        return PackLoad(
            loaded: LoadedPacks(model: model, lease: lease, modelBytes: modelBytes, index: index, languages: languages),
            broken: broken, modelBroken: false, from: installed
        )
    }

    private static func check(_ bytes: Data, expected: String, what: String) throws {
        let actual = PackChecksums.sha256Hex(bytes)
        guard actual == expected.lowercased() else {
            throw PackIntegrityException("\(what): SHA-256 \(actual), expected \(expected)")
        }
    }

    private static func check(file: URL, expected: String, what: String) throws {
        let actual = try PackChecksums.sha256Hex(file: file)
        guard actual == expected.lowercased() else {
            throw PackIntegrityException("\(what): SHA-256 \(actual), expected \(expected)")
        }
    }

    /// `name:size:modification time in ms`, as Android's `stamp`.
    private static func stamp(_ file: URL) -> String {
        let stamp = PackFileSystem.stamp(of: file)
        return "\(file.lastPathComponent):\(stamp.size):\(stamp.modifiedMilliseconds)"
    }

    private static func lines(of marker: URL) -> [String] {
        ((try? String(contentsOf: marker, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    private static func isVerified(dir: URL, file: URL) -> Bool {
        let marker = dir.appendingPathComponent(verified)
        return PackFileSystem.exists(marker) && lines(of: marker).contains(stamp(file))
    }

    private static func markVerified(dir: URL, file: URL) {
        let marker = dir.appendingPathComponent(verified)
        let kept = PackFileSystem.exists(marker) ? lines(of: marker).filter { !$0.hasPrefix("\(file.lastPathComponent):") } : []
        try? (kept + [stamp(file)]).joined(separator: "\n").write(to: marker, atomically: true, encoding: .utf8)
    }
}
