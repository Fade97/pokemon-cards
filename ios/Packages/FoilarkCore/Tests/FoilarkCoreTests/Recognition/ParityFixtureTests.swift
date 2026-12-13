// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import XCTest
@testable import FoilarkCore

final class ParityFixtureTests: XCTestCase {
    private struct Golden: Decodable {
        struct Pack: Decodable {
            let dim: Int
            let cards: Int
            let keysSha256: String
            let indexSha256: String
        }

        struct Fixture: Decodable {
            struct RankedCard: Decodable {
                let id: String
                let score: Float
            }

            struct Number: Decodable {
                struct Printed: Decodable {
                    let number: String?
                    let total: String?
                }

                let printed: Printed
                let rerankedTop5: [String]
                let decides: Bool
            }

            let file: String
            let truth: String
            let embedding: [Float]
            let top5: [RankedCard]
            let number: Number
        }

        let pack: Pack
        let fixtures: [Fixture]
    }

    func testLocalParityBundleMatchesGoldenIndexAndRerank() throws {
        let directory = ProcessInfo.processInfo.environment["FOILARK_FIXTURES_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("data/pokemon-cards-data/ios-fixtures")
        let required = ["test-cards.json", "test-index.bin", "expected.json"]
        guard required.allSatisfy({ FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }) else {
            throw XCTSkip("Local iOS parity bundle is absent. Set FOILARK_FIXTURES_DIR to the extracted fixture directory.")
        }

        let expected = try JSONDecoder().decode(Golden.self, from: Data(contentsOf: directory.appendingPathComponent("expected.json")))
        let bytes = try ReferenceIndex.mapVectors(file: directory.appendingPathComponent("test-index.bin"))
        let cardFile = try PackCards.parseJSON(Data(contentsOf: directory.appendingPathComponent("test-cards.json")))
        let content = try PackContent(cardFile: cardFile, index: bytes, dim: expected.pack.dim)
        try content.verify(DeltaResult(indexSha256: expected.pack.indexSha256, keysSha256: expected.pack.keysSha256,
                                       cards: expected.pack.cards, metadataCards: expected.pack.cards))
        let gzip = directory.appendingPathComponent("test-cards.json.gz")
        if FileManager.default.fileExists(atPath: gzip.path) {
            XCTAssertEqual(try PackCards.parse(cardsJsonGz: Data(contentsOf: gzip)), cardFile)
        }

        let index = try ReferenceIndex(packs: [content])
        XCTAssertEqual(index.size, expected.pack.cards)
        XCTAssertEqual(expected.fixtures.count, 20)
        var numberRescues = 0
        for fixture in expected.fixtures {
            let scores = try index.similarities(query: fixture.embedding)
            let top = try index.topK(sims: scores, k: 5)
            XCTAssertEqual(top.map(\.card.cardId), fixture.top5.map(\.id), fixture.file)
            for (match, golden) in zip(top, fixture.top5) {
                XCTAssertEqual(match.similarity, golden.score, accuracy: 1e-5, fixture.file)
            }
            let reading = fixture.number.printed.number.map {
                NumberReading(number: $0, total: fixture.number.printed.total)
            }
            let ranked = rerank(candidates: top, reading: reading)
            XCTAssertEqual(ranked.map(\.card.cardId), fixture.number.rerankedTop5, fixture.file)
            if fixture.number.decides {
                XCTAssertNotEqual(top.first?.card.cardId, fixture.truth, fixture.file)
                XCTAssertEqual(ranked.first?.card.cardId, fixture.truth, fixture.file)
                numberRescues += 1
            }
        }
        XCTAssertEqual(numberRescues, 3)
    }
}
