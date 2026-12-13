// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

public struct PackSet: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let serieId: String?
    public let serieName: String?
    public let releaseDate: String?
    public let official: Int?
    public let total: Int?
    public let abbreviation: String?
    public let logo: String?
    public let symbol: String?

    private enum CodingKeys: String, CodingKey {
        case id, name, serieId, serieName, releaseDate, official, total, abbreviation, logo, symbol
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        name = try fields.decodeIfPresent(String.self, forKey: .name) ?? id
        serieId = try fields.decodeIfPresent(String.self, forKey: .serieId)
        serieName = try fields.decodeIfPresent(String.self, forKey: .serieName)
        releaseDate = try fields.decodeIfPresent(String.self, forKey: .releaseDate)
        official = try fields.decodeIfPresent(Int.self, forKey: .official)
        total = try fields.decodeIfPresent(Int.self, forKey: .total)
        abbreviation = try fields.decodeIfPresent(String.self, forKey: .abbreviation)
        logo = try fields.decodeIfPresent(String.self, forKey: .logo)
        symbol = try fields.decodeIfPresent(String.self, forKey: .symbol)
    }
}

public struct PackCard: Codable, Equatable, Sendable {
    public let id: String
    public let setId: String
    public let localId: String
    public let name: String
    public let image: String?
    /// Nil means the pack has no known printing for the card.
    public let printingVariants: Printings?

    @available(*, deprecated, message: "Use printingVariants for typed printings.")
    public var printings: [String]? { printingVariants?.keys() }

    private enum CodingKeys: String, CodingKey { case id, setId, localId, name, image, printings }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        setId = try fields.decode(String.self, forKey: .setId)
        localId = try fields.decode(String.self, forKey: .localId)
        name = try fields.decodeIfPresent(String.self, forKey: .name) ?? ""
        image = try fields.decodeIfPresent(String.self, forKey: .image)
        printingVariants = try fields.decodeIfPresent([String].self, forKey: .printings).flatMap(Printings.ofKeys)
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id, forKey: .id)
        try fields.encode(setId, forKey: .setId)
        try fields.encode(localId, forKey: .localId)
        try fields.encode(name, forKey: .name)
        try fields.encodeIfPresent(image, forKey: .image)
        try fields.encodeIfPresent(printingVariants?.keys(), forKey: .printings)
    }
}

/// Metadata and indexed card IDs from cards-<version>.json.gz.
public struct PackCards: Equatable, Sendable {
    public let lang: String
    public let version: Int
    public let sets: [PackSet]
    public let cards: [PackCard]
    public let indexed: Set<String>
    public let indexedIds: [String]

    private init(lang: String, version: Int, sets: [PackSet], cards: [IndexedCard]) throws {
        let sortedCards = cards.sorted { utf16Less($0.card.id, $1.card.id) }
        guard Set(sortedCards.map(\.card.id)).count == cards.count else {
            throw PackIntegrityException("\(lang): duplicate card ids")
        }
        self.lang = lang
        self.version = version
        self.sets = sets.sorted {
            let left = $0.releaseDate ?? "9999"
            let right = $1.releaseDate ?? "9999"
            return left == right ? utf16Less($0.id, $1.id) : utf16Less(left, right)
        }
        self.cards = sortedCards.map(\.card)
        indexedIds = sortedCards.filter(\.indexed).map(\.card.id)
        indexed = Set(indexedIds)
    }

    public static func parse(cardsJsonGz: Data) throws -> PackCards {
        try parseJSON(Gzip.decode(cardsJsonGz))
    }

    public static func parseJSON(_ bytes: Data) throws -> PackCards {
        let document = try JSONDecoder().decode(PackCardsDocument.self, from: bytes)
        return try PackCards(lang: document.lang, version: document.version, sets: document.sets, cards: document.cards)
    }

    public func keysSha256() -> String {
        PackChecksums.sha256Hex(Data(indexedIds.joined(separator: "\n").utf8))
    }

    public func cardsJsonGz() throws -> Data {
        let document = PackCardsDocument(
            lang: lang, version: version, sets: sets,
            cards: cards.map { IndexedCard(card: $0, indexed: indexed.contains($0.id)) }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return Gzip.encodeStored(try encoder.encode(document))
    }

    fileprivate func applying(_ delta: DeltaDocument) throws -> PackCards {
        var sets = Dictionary(self.sets.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for id in delta.removeSets { sets.removeValue(forKey: id) }
        for set in delta.upsertSets { sets[set.id] = set }

        var cards = Dictionary(uniqueKeysWithValues: self.cards.map {
            ($0.id, IndexedCard(card: $0, indexed: indexed.contains($0.id)))
        })
        for id in delta.remove { cards.removeValue(forKey: id) }
        for entry in delta.upsert { cards[entry.card.id] = entry }
        return try PackCards(lang: lang, version: delta.to, sets: Array(sets.values), cards: Array(cards.values))
    }
}

private struct IndexedCard: Codable {
    let card: PackCard
    let indexed: Bool

    private enum CodingKeys: String, CodingKey { case indexed }

    init(card: PackCard, indexed: Bool) {
        self.card = card
        self.indexed = indexed
    }

    init(from decoder: Decoder) throws {
        card = try PackCard(from: decoder)
        indexed = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(Bool.self, forKey: .indexed) ?? false
    }

    func encode(to encoder: Encoder) throws {
        try card.encode(to: encoder)
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(indexed, forKey: .indexed)
    }
}

private struct PackCardsDocument: Codable {
    let formatVersion: Int
    let lang: String
    let version: Int
    let sets: [PackSet]
    let cards: [IndexedCard]

    private enum CodingKeys: String, CodingKey { case formatVersion, lang, version, sets, cards }

    init(lang: String, version: Int, sets: [PackSet], cards: [IndexedCard]) {
        formatVersion = PackCatalog.formatVersion
        self.lang = lang
        self.version = version
        self.sets = sets
        self.cards = cards
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try PackCatalog.checkFormat(fields.decodeIfPresent(Int.self, forKey: .formatVersion))
        formatVersion = PackCatalog.formatVersion
        lang = try fields.decode(String.self, forKey: .lang)
        version = try fields.decode(Int.self, forKey: .version)
        sets = try fields.decode([PackSet].self, forKey: .sets)
        cards = try fields.decode([IndexedCard].self, forKey: .cards)
    }
}

private struct DeltaDocument: Decodable {
    let lang: String
    let from: Int
    let to: Int
    let upsertSets: [PackSet]
    let removeSets: [String]
    let upsert: [IndexedCard]
    let remove: [String]

    private enum CodingKeys: String, CodingKey { case formatVersion, lang, from, to, upsertSets, removeSets, upsert, remove }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try PackCatalog.checkFormat(fields.decodeIfPresent(Int.self, forKey: .formatVersion))
        lang = try fields.decode(String.self, forKey: .lang)
        from = try fields.decode(Int.self, forKey: .from)
        to = try fields.decode(Int.self, forKey: .to)
        upsertSets = try fields.decode([PackSet].self, forKey: .upsertSets)
        removeSets = try fields.decode([String].self, forKey: .removeSets)
        upsert = try fields.decode([IndexedCard].self, forKey: .upsert)
        remove = try fields.decode([String].self, forKey: .remove)
    }
}

/// Keeps one buffer of original little-endian index bytes, in canonical indexed-ID order.
public struct PackContent: Equatable, Sendable {
    public let cardFile: PackCards
    public let index: Data
    public let dim: Int

    public var lang: String { cardFile.lang }
    public var version: Int { cardFile.version }
    public var indexedIds: [String] { cardFile.indexedIds }

    public init(cardFile: PackCards, index: Data?, dim: Int) throws {
        let bytes = index ?? Data()
        _ = try Self.rowWidth(dim: dim, count: cardFile.indexedIds.count, bytes: bytes.count)
        self.cardFile = cardFile
        self.index = bytes
        self.dim = cardFile.indexedIds.isEmpty ? 0 : dim
    }

    public static func parse(cardsJsonGz: Data, index: Data?, dim: Int) throws -> PackContent {
        try PackContent(cardFile: PackCards.parse(cardsJsonGz: cardsJsonGz), index: index, dim: dim)
    }

    /// Verifies the downloaded file bytes and the metadata/index pairing before use.
    public static func load(entry: PackEntry, cardsJsonGz: Data, index: Data?) throws -> PackContent {
        try entry.cardsFile.verify(cardsJsonGz)
        try verifyIndexFile(entry.indexFile, bytes: index)
        let content = try parse(cardsJsonGz: cardsJsonGz, index: index, dim: entry.dim)
        guard content.lang == entry.lang, content.version == entry.version else {
            throw PackIntegrityException("pack language or version differs from catalog")
        }
        try content.verify(DeltaResult(
            indexSha256: entry.indexSha256, keysSha256: entry.keysSha256, cards: entry.cards, metadataCards: entry.metadataCards
        ))
        return content
    }

    public func verify(_ result: DeltaResult) throws {
        guard cardFile.cards.count == result.metadataCards, indexedIds.count == result.cards else {
            throw PackIntegrityException("\(lang): unexpected metadata or index row count")
        }
        guard cardFile.keysSha256() == result.keysSha256.lowercased() else {
            throw PackIntegrityException("\(lang): indexed card ids differ")
        }
        if let expected = result.indexSha256 {
            guard !index.isEmpty else { throw PackIntegrityException("\(lang): missing index") }
            try PackChecksums.verify(file: "\(lang)/index.bin", bytes: index, expected: expected)
        } else if !index.isEmpty {
            throw PackIntegrityException("\(lang): missing index checksum")
        }
    }

    /// Checks the delta files and resulting pack before returning a replacement for the installed content.
    public func applyDelta(_ delta: PackDelta, cardsJsonGz: Data, rows: Data?) throws -> PackContent {
        try delta.cards.verify(cardsJsonGz)
        try Self.verifyIndexFile(delta.index, bytes: rows)
        let document = try JSONDecoder().decode(DeltaDocument.self, from: Gzip.decode(cardsJsonGz))
        guard document.from == delta.from, document.to == delta.to else {
            throw PackIntegrityException("delta versions differ from catalog")
        }
        let next = try applying(document, rows: rows ?? Data())
        try next.verify(delta.result)
        return next
    }

    /// Applies raw delta files in memory. Use the catalog overload to verify the result for installation.
    public func applyDelta(cardsJsonGz: Data, rows: Data?) throws -> PackContent {
        let delta = try JSONDecoder().decode(DeltaDocument.self, from: Gzip.decode(cardsJsonGz))
        return try applying(delta, rows: rows ?? Data())
    }

    private func applying(_ delta: DeltaDocument, rows: Data) throws -> PackContent {
        guard delta.lang == lang, delta.from == version, delta.to > version else {
            throw PackIntegrityException("delta \(delta.lang) \(delta.from)→\(delta.to) does not apply to \(lang) \(version)")
        }
        let rowCount = delta.upsert.count(where: \.indexed)
        let nextDim = dim > 0 || rowCount == 0 ? dim : rows.count / rowCount / 4
        let deltaWidth = try Self.rowWidth(dim: nextDim, count: rowCount, bytes: rows.count)
        let next = try cardFile.applying(delta)
        var oldRows = Dictionary(uniqueKeysWithValues: indexedIds.enumerated().map { ($0.element, $0.offset) })
        for id in delta.remove { oldRows.removeValue(forKey: id) }

        // Delta row n belongs to the n-th indexed upsert, even if the upserts are out of canonical order.
        var deltaRows: [String: Int] = [:]
        var row = 0
        for upsert in delta.upsert {
            if upsert.indexed {
                deltaRows[upsert.card.id] = row
                row += 1
            } else {
                deltaRows.removeValue(forKey: upsert.card.id)
            }
        }
        let (width, widthOverflow) = nextDim.multipliedReportingOverflow(by: 4)
        let (size, sizeOverflow) = width.multipliedReportingOverflow(by: next.indexedIds.count)
        guard !widthOverflow, !sizeOverflow else { throw PackIntegrityException("delta output is too large") }
        var result = Data(capacity: size)
        for id in next.indexedIds {
            if let offset = deltaRows[id] {
                let start = rows.startIndex + offset * deltaWidth
                result.append(contentsOf: rows[start..<(start + deltaWidth)])
            } else if let offset = oldRows[id] {
                let start = index.startIndex + offset * width
                result.append(contentsOf: index[start..<(start + width)])
            } else {
                throw PackIntegrityException("\(lang): \(id) has no index row")
            }
        }
        return try PackContent(cardFile: next, index: result, dim: nextDim)
    }

    private static func rowWidth(dim: Int, count: Int, bytes: Int) throws -> Int {
        if count == 0 && bytes == 0 { return 0 }
        let (width, widthOverflow) = dim.multipliedReportingOverflow(by: 4)
        let (size, sizeOverflow) = count.multipliedReportingOverflow(by: width)
        guard dim > 0, count > 0, !widthOverflow, !sizeOverflow, size == bytes else {
            throw PackIntegrityException("index has \(bytes) bytes for \(count) rows of \(dim) float32 values")
        }
        return width
    }

    private static func verifyIndexFile(_ file: PackFile?, bytes: Data?) throws {
        if let file, let bytes {
            try file.verify(bytes)
        } else if file != nil || bytes?.isEmpty == false {
            throw PackIntegrityException("index file presence differs from catalog")
        }
    }
}

func utf16Less(_ left: String, _ right: String) -> Bool {
    left.utf16.lexicographicallyPrecedes(right.utf16)
}
