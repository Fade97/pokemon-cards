// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

public struct RefCard: Decodable, Equatable, Sendable {
    public let key: String
    public let cardId: String
    public let lang: String
    public let setId: String
    public let setName: String
    public let localId: String
    public let official: Int
    public let name: String
    public let imageUrl: String
    public let unseen: Bool
    public let printings: Printings?

    private enum CodingKeys: String, CodingKey {
        case key, cardId, lang, setId, setName, localId, official, name, imageUrl, unseen, printings
    }

    public init(
        key: String, cardId: String, lang: String, setId: String, setName: String, localId: String,
        official: Int, name: String, imageUrl: String, unseen: Bool = false, printingVariants: Printings? = nil
    ) {
        self.key = key
        self.cardId = cardId
        self.lang = lang
        self.setId = setId
        self.setName = setName
        self.localId = localId
        self.official = official
        self.name = name
        self.imageUrl = imageUrl
        self.unseen = unseen
        self.printings = printingVariants
    }

    @available(*, deprecated, message: "Pass typed printings with the printingVariants label.")
    public init(
        key: String, cardId: String, lang: String, setId: String, setName: String, localId: String,
        official: Int, name: String, imageUrl: String, unseen: Bool = false, printings: [String]?
    ) {
        self.init(key: key, cardId: cardId, lang: lang, setId: setId, setName: setName, localId: localId,
                  official: official, name: name, imageUrl: imageUrl, unseen: unseen,
                  printingVariants: printings.flatMap(Printings.ofKeys))
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            key: fields.decode(String.self, forKey: .key),
            cardId: fields.decode(String.self, forKey: .cardId),
            lang: fields.decode(String.self, forKey: .lang),
            setId: fields.decode(String.self, forKey: .setId),
            setName: fields.decode(String.self, forKey: .setName),
            localId: fields.decode(String.self, forKey: .localId),
            official: fields.decode(Int.self, forKey: .official),
            name: fields.decode(String.self, forKey: .name),
            imageUrl: fields.decode(String.self, forKey: .imageUrl),
            unseen: fields.decodeIfPresent(Bool.self, forKey: .unseen) ?? false,
            printingVariants: fields.decodeIfPresent([String].self, forKey: .printings).flatMap(Printings.ofKeys)
        )
    }

    public var thumbnailUrl: String? { cardImageUrl(imageUrl, quality: .low) }
}

public struct Match: Equatable, Sendable {
    public let index: Int
    public let card: RefCard
    public let similarity: Float

    public init(index: Int, card: RefCard, similarity: Float) {
        self.index = index
        self.card = card
        self.similarity = similarity
    }
}

/// One L2-normalized float32 little-endian embedding per card. Each language can retain its own mapped Data.
public struct ReferenceIndex: Sendable {
    public let cards: [RefCard]
    public let dim: Int
    public let languages: [String]
    /// Kept alive as long as this index (and every engine holding it) lives: the app hangs the lease on its pack files
    /// here, so a pack switch can't delete files an engine still reads, e.g. for a deferred Metal load (review d5a).
    public var keepAlive: (AnyObject & Sendable)?

    private let segments: [Data]
    private let rowWidth: Int

    public var size: Int { cards.count }

    public init(cards: [RefCard], segments: [Data], dim: Int) throws {
        let (width, overflow) = dim.multipliedReportingOverflow(by: 4)
        guard dim > 0, !overflow else { throw PackIntegrityException("invalid index dimension \(dim)") }
        guard cards.count >= 2 else { throw PackIntegrityException("index needs at least 2 cards, has \(cards.count)") }
        var rows = 0
        for segment in segments {
            let (count, remainder) = segment.count.quotientAndRemainder(dividingBy: width)
            guard remainder == 0, count <= cards.count - rows else {
                throw PackIntegrityException("index rows do not match its cards or dimension")
            }
            rows += count
        }
        guard rows == cards.count else { throw PackIntegrityException("index has \(rows) rows for \(cards.count) cards") }
        self.cards = cards
        self.segments = segments
        self.dim = dim
        self.rowWidth = width
        self.languages = Set(cards.map(\.lang)).sorted(by: utf16Less)
    }

    public init(cards: [RefCard], vectors: [Float], dim: Int) throws {
        let bits = vectors.map { $0.bitPattern.littleEndian }
        try self.init(cards: cards, segments: [bits.withUnsafeBytes { Data($0) }], dim: dim)
    }

    public init(packs: [PackContent]) throws {
        let sorted = packs.sorted { utf16Less($0.lang, $1.lang) }
        guard let dim = sorted.first(where: { !$0.index.isEmpty })?.dim,
              sorted.allSatisfy({ $0.index.isEmpty || $0.dim == dim }) else {
            throw PackIntegrityException("language packs do not share an index dimension")
        }
        let cards = sorted.flatMap { pack in
            let sets = Dictionary(pack.cardFile.sets.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            return pack.cardFile.cards.filter { pack.cardFile.indexed.contains($0.id) }.map { card in
                let set = sets[card.setId]
                return RefCard(
                    key: "\(pack.lang)/\(card.id)", cardId: card.id, lang: pack.lang, setId: card.setId,
                    setName: set?.name ?? card.setId, localId: card.localId, official: set?.official ?? set?.total ?? 0,
                    name: card.name, imageUrl: card.image ?? "", printingVariants: card.printingVariants
                )
            }
        }
        try self.init(cards: cards, segments: sorted.map(\.index), dim: dim)
    }

    public static func parseCards(_ json: Data) throws -> [RefCard] {
        try JSONDecoder().decode([RefCard].self, from: json)
    }

    public static func parseVectors(_ bytes: Data) throws -> [Float] {
        guard bytes.count.isMultiple(of: 4) else { throw PackIntegrityException("index bytes are not whole floats") }
        return bytes.withUnsafeBytes { buffer in
            stride(from: 0, to: buffer.count, by: 4).map { float(buffer, offset: $0) }
        }
    }

    public static func mapVectors(file: URL) throws -> Data {
        let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
        guard bytes.count.isMultiple(of: 4) else { throw PackIntegrityException("index bytes are not whole floats") }
        return bytes
    }

    @inline(__always)
    private static func float(_ buffer: UnsafeRawBufferPointer, offset: Int) -> Float {
        Float(bitPattern: UInt32(littleEndian: buffer.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
    }

    /// Cosine scores in row order. The query must already be L2-normalized.
    /// Rows outside the language filter receive Android's -2 sentinel.
    public func similarities(query: [Float], languages: Set<String>? = nil) throws -> [Float] {
        guard query.count == dim else { throw PackIntegrityException("query dimension \(query.count) does not match \(dim)") }
        #if canImport(Accelerate) && _endian(little)
        // Pack segments are little-endian bytes and may begin at an unaligned address.
        // Reuse a single aligned row buffer and copy only rows that pass the language filter.
        return withUnsafeTemporaryAllocation(of: Float.self, capacity: dim) { row in
            query.withUnsafeBufferPointer { query in
                let rowBytes = UnsafeMutableRawBufferPointer(row)
                return scoreRows(languages: languages) { buffer, offset in
                    rowBytes.copyMemory(from: UnsafeRawBufferPointer(rebasing: buffer[offset..<(offset + rowWidth)]))
                    var sum: Float = 0
                    vDSP_dotpr(row.baseAddress!, 1, query.baseAddress!, 1, &sum, vDSP_Length(dim))
                    return sum
                }
            }
        }
        #else
        return scoreRows(languages: languages) { buffer, offset in
            var sum: Float = 0
            for dimension in query.indices {
                sum += Self.float(buffer, offset: offset + dimension * 4) * query[dimension]
            }
            return sum
        }
        #endif
    }

    private func scoreRows(
        languages: Set<String>?, dot: (UnsafeRawBufferPointer, Int) -> Float
    ) -> [Float] {
        var scores = Array(repeating: Float(-2), count: cards.count)
        var row = 0
        for segment in segments {
            segment.withUnsafeBytes { buffer in
                for offset in stride(from: 0, to: buffer.count, by: rowWidth) {
                    if languages?.contains(cards[row].lang) != false {
                        scores[row] = dot(buffer, offset)
                    }
                    row += 1
                }
            }
        }
        return scores
    }

    public func topK(sims: [Float], k: Int) throws -> [Match] {
        guard sims.count == cards.count else { throw PackIntegrityException("score count does not match index") }
        return topKIndices(values: sims, k: k).map { Match(index: $0, card: cards[$0], similarity: sims[$0]) }
    }

    /// Chooses the 180° crop only if its best similarity is strictly higher. OCR reranks the selected crop later.
    public func identify(
        upright: [Float], rotated: [Float], quad: Quad, languages: Set<String>? = nil
    ) throws -> (candidates: [Match], quad: Quad, flipped: Bool) {
        let uprightScores = try similarities(query: upright, languages: languages)
        let rotatedScores = try similarities(query: rotated, languages: languages)
        let flipped = (rotatedScores.max() ?? -2) > (uprightScores.max() ?? -2)
        return (try topK(sims: flipped ? rotatedScores : uprightScores, k: 5), flipped ? quad.roll(2) : quad, flipped)
    }

    public static func normalized(_ embedding: [Float]) -> [Float] {
        let norm = embedding.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()
        guard norm.isFinite, norm > 0 else { return embedding }
        let inverse = 1 / norm
        return embedding.map { $0 * inverse }
    }
}

/// Descending scores with row order as the tiebreaker. Recognition usually asks for five out of tens of thousands.
public func topKIndices(values: [Float], k: Int) -> [Int] {
    guard k > 0 else { return [] }
    if k >= values.count {
        return values.indices.sorted { values[$0] > values[$1] }
    }
    var best: [Int] = []
    best.reserveCapacity(k)
    for index in values.indices {
        if best.count == k, let last = best.last, values[index] <= values[last] { continue }
        let position = best.firstIndex { values[index] > values[$0] } ?? best.endIndex
        best.insert(index, at: position)
        if best.count > k { best.removeLast() }
    }
    return best
}
