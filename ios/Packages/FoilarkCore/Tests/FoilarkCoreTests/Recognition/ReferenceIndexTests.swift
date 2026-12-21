// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import XCTest
@testable import FoilarkCore

func refCard(
    _ localId: String, official: Int = 165, lang: String = "en", setId: String = "sv1",
    image: String = "https://x", printings: Printings? = nil
) -> RefCard {
    let id = "\(setId)-\(localId)"
    return RefCard(key: "\(lang)/\(id)", cardId: id, lang: lang, setId: setId, setName: "Set",
                   localId: localId, official: official, name: "Card \(localId)", imageUrl: image, printingVariants: printings)
}

final class ReferenceIndexTests: XCTestCase {
    private func mapped(_ values: [Float]) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let bits = values.map { $0.bitPattern.littleEndian }
        try bits.withUnsafeBytes { try Data($0).write(to: url) }
        return try ReferenceIndex.mapVectors(file: url)
    }

    func testTopKIsDescendingAndStableOnTies() {
        let scores: [Float] = [0.5, 0.1, 0.9, 0.5]
        XCTAssertEqual(topKIndices(values: scores, k: 3), [2, 0, 3])
        XCTAssertEqual(topKIndices(values: scores, k: 0), [])
        XCTAssertEqual(topKIndices(values: scores, k: 10), [2, 0, 3, 1])
    }

    func testExcludedLanguagesCannotWin() throws {
        let cards = [refCard("1"), refCard("1", lang: "de")]
        let index = try ReferenceIndex(cards: cards, vectors: [1, 0, 0.8, 0.6], dim: 2)
        XCTAssertEqual(try index.topK(sims: index.similarities(query: [1, 0]), k: 1).first?.card, cards[0])
        let filtered = try index.similarities(query: [1, 0], languages: ["de"])
        XCTAssertEqual(filtered, [-2, 0.8])
        XCTAssertEqual(try index.topK(sims: filtered, k: 1).first?.card, cards[1])
        XCTAssertEqual(index.languages, ["de", "en"])
    }

    func testMapVectorsReadsFloat32LittleEndianLikeParser() throws {
        let values = (0...300_000).map { Float($0) * 0.5 - 7 }
        XCTAssertEqual(try ReferenceIndex.parseVectors(mapped(values)), values)
        XCTAssertEqual(try ReferenceIndex.parseVectors(Data([0, 0, 0x80, 0x3f])), [1])
        XCTAssertThrowsError(try ReferenceIndex.parseVectors(Data([0])))
    }

    func testMappedAndHeapSegmentsMatchPlainLoop() throws {
        let dim = 16
        let counts = [("de", 135), ("en", 1), ("ja", 64), ("pt", 130)]
        let cards = counts.flatMap { lang, count in (0..<count).map { refCard(String($0), lang: lang) } }
        let perLang: [[Float]] = counts.enumerated().map { segment, element in
            (0..<element.1).flatMap { row in
                ReferenceIndex.normalized((0..<dim).map { Float(($0 * 13 + row * 7 + segment) % 29 - 14) })
            }
        }
        let all = perLang.flatMap { $0 }
        let index = try ReferenceIndex(cards: cards, segments: perLang.map(mapped), dim: dim)
        let heap = try ReferenceIndex(cards: cards, vectors: all, dim: dim)
        for probe in 0..<5 {
            let query = ReferenceIndex.normalized((0..<dim).map { Float(($0 + probe) % 7 - 3) })
            for filter in [nil, ["en"], ["de", "pt"], ["ja"], []] as [Set<String>?] {
                let expected = cards.indices.map { row -> Float in
                    guard filter?.contains(cards[row].lang) != false else { return -2 }
                    return query.indices.reduce(Float(0)) { $0 + all[row * dim + $1] * query[$1] }
                }
                for candidateIndex in [index, heap] {
                    let scores = try candidateIndex.similarities(query: query, languages: filter)
                    for row in cards.indices {
                        #if canImport(Accelerate)
                        XCTAssertEqual(scores[row], expected[row], accuracy: 1e-6, "row \(row)")
                        #else
                        XCTAssertEqual(scores[row].bitPattern, expected[row].bitPattern, "row \(row)")
                        #endif
                    }
                }
            }
        }
    }

    func testRepeatedAndConcurrentQueriesAgree() throws {
        let cards = (0..<500).map { refCard(String($0)) }
        let dim = 8
        let values = (0..<(cards.count * dim)).map { Float($0 % 17) / 17 }
        let index = try ReferenceIndex(cards: cards, segments: [mapped(values)], dim: dim)
        let query = ReferenceIndex.normalized([0, 1, 0.2, 0.5, 0.7, 0.4, 0.4, 0.2])
        let expected = try index.similarities(query: query)
        DispatchQueue.concurrentPerform(iterations: 4) { _ in
            XCTAssertEqual(try? index.similarities(query: query), expected)
        }
        XCTAssertEqual(try index.similarities(query: query), expected)
    }

    func testRejectsWrongRowCountsPartialRowsAndWrongQueryDimension() throws {
        let cards = (0..<3).map { refCard(String($0)) }
        XCTAssertThrowsError(try ReferenceIndex(cards: cards, vectors: Array(repeating: 0, count: 8), dim: 2))
        XCTAssertThrowsError(try ReferenceIndex(cards: cards, segments: [mapped([1, 2, 3, 4, 5]), mapped([6])], dim: 2))
        let index = try ReferenceIndex(cards: cards, segments: [mapped([1, 2, 3, 4]), mapped([5, 6])], dim: 2)
        XCTAssertEqual(index.size, 3)
        XCTAssertThrowsError(try index.similarities(query: [1]))
        XCTAssertThrowsError(try index.topK(sims: [0.5], k: 1))
    }

    func testOrientationUsesHighestEmbeddingMatchAndRollsQuadOnlyWhenFlipped() throws {
        let cards = [refCard("1"), refCard("2")]
        let index = try ReferenceIndex(cards: cards, vectors: [1, 0, 0, 1], dim: 2)
        let quad = Quad.rectangle(x: 0, y: 0, width: 63, height: 88)
        let rotated = try index.identify(upright: ReferenceIndex.normalized([1, 1]), rotated: [0, 1], quad: quad)
        XCTAssertTrue(rotated.flipped)
        XCTAssertEqual(rotated.quad, quad.roll(2))
        XCTAssertEqual(rotated.candidates.first?.card, cards[1])
        let tied = try index.identify(upright: [1, 0], rotated: [0, 1], quad: quad)
        XCTAssertFalse(tied.flipped)
        XCTAssertEqual(tied.quad, quad)
        XCTAssertEqual(tied.candidates.first?.card, cards[0])
    }

    func testLabCardFormatAndMissingThumbnails() throws {
        let bytes = Data("""
        [{"key":"en/sv1-001","cardId":"sv1-001","lang":"en","setId":"sv1","setName":"Set","localId":"001",
          "official":165,"name":"Card","imageUrl":" "}]
        """.utf8)
        let parsed = try XCTUnwrap(ReferenceIndex.parseCards(bytes).first)
        XCTAssertFalse(parsed.unseen)
        XCTAssertNil(parsed.thumbnailUrl)
        XCTAssertEqual(refCard("1", image: " https://x/ ").thumbnailUrl, "https://x/low.webp")
    }

    func testLabCardDecodesPrintingsAsTheDomainType() throws {
        let bytes = Data("""
        [{"key":"en/sv1-001","cardId":"sv1-001","lang":"en","setId":"sv1","setName":"Set","localId":"001",
          "official":165,"name":"Card","imageUrl":"","printings":["holo","future","holo","wPromo"]}]
        """.utf8)
        let card = try XCTUnwrap(ReferenceIndex.parseCards(bytes).first)
        XCTAssertEqual(card.printings, Printings.of([.holo, .wPromo]))
        XCTAssertEqual(card.printings?.onlyFinish, .holo)
    }
}
