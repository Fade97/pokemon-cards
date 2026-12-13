// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import XCTest
@testable import FoilarkCore

final class PackContentTests: XCTestCase {
    private func card(_ id: String, indexed: Bool = true, name: String? = nil, printings: [String]? = nil) -> [String: Any] {
        let parts = id.split(separator: "-")
        var fields: [String: Any] = [
            "id": id, "setId": String(parts[0]), "localId": String(parts[1]), "indexed": indexed,
        ]
        fields["name"] = name
        fields["printings"] = printings
        return fields
    }

    private func pack(
        _ version: Int = 1, cards: [[String: Any]], sets: [[String: Any]] = [["id": "sv1", "official": 165]],
        rows: [UInt8] = []
    ) throws -> PackContent {
        let data = try jsonData(["formatVersion": 1, "lang": "en", "version": version, "cards": cards, "sets": sets])
        return try PackContent.parse(cardsJsonGz: Gzip.encodeStored(data), index: Data(rows), dim: 1)
    }

    private func delta(
        from: Int = 1, to: Int = 2, lang: String = "en", upsert: [[String: Any]] = [], remove: [String] = [],
        upsertSets: [[String: Any]] = [], removeSets: [String] = []
    ) throws -> Data {
        Gzip.encodeStored(try jsonData([
            "formatVersion": 1, "lang": lang, "from": from, "to": to, "upsert": upsert, "remove": remove,
            "upsertSets": upsertSets, "removeSets": removeSets,
        ]))
    }

    func testCardFileRoundTripsWithCanonicalIndexAndSetOrder() throws {
        let base = try pack(cards: [card("sv1-002"), card("sv1-010", indexed: false), card("sv2-001"), card("sv1-001")],
                            sets: [["id": "sv1"], ["id": "sv2", "releaseDate": "2023-01-01"]],
                            rows: Array(1...12))
        let encoded = try base.cardFile.cardsJsonGz()
        XCTAssertEqual(try PackContent.parse(cardsJsonGz: encoded, index: base.index, dim: 1), base)
        XCTAssertEqual(base.cardFile.cards.map(\.id), ["sv1-001", "sv1-002", "sv1-010", "sv2-001"])
        XCTAssertEqual(base.indexedIds, ["sv1-001", "sv1-002", "sv2-001"])
        XCTAssertEqual(base.cardFile.sets.map(\.id), ["sv2", "sv1"])
        XCTAssertEqual(base.cardFile.sets.last?.name, "sv1")
        XCTAssertEqual(base.cardFile.keysSha256(), PackChecksums.sha256Hex(Data("sv1-001\nsv1-002\nsv2-001".utf8)))
    }

    func testPrintingsRoundTripAndUnknownKeysAreDropped() throws {
        let base = try pack(cards: [
            card("sv1-001", indexed: false, printings: ["reverse", "normal", "normal"]),
            card("sv1-002", indexed: false),
            card("sv1-003", indexed: false, printings: ["galaxy"]),
            card("sv1-004", indexed: false, printings: ["galaxy", "holo", "firstEdition"]),
        ])
        XCTAssertEqual(base.cardFile.cards.map(\.printingVariants), [
            Printings.of([.normal, .reverse]), nil, nil, Printings.of([.holo, .firstEdition]),
        ])
        let encoded = try Gzip.decode(base.cardFile.cardsJsonGz())
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let cards = try XCTUnwrap(json["cards"] as? [[String: Any]])
        XCTAssertEqual(cards.map { $0["printings"] as? [String] }, [["normal", "reverse"], nil, nil, ["holo", "firstEdition"]])
        XCTAssertEqual(try PackCards.parse(cardsJsonGz: base.cardFile.cardsJsonGz()), base.cardFile)
    }

    func testDeltaUpsertsRemovesAndNewSetsMatchFullPack() throws {
        let base = try pack(cards: [card("sv1-001"), card("sv1-002")], rows: [1, 0, 0, 0, 2, 0, 0, 0])
        let target = try pack(2, cards: [card("sv1-001", name: "Renamed", printings: ["holo"]), card("sv2-001")],
                              sets: [["id": "sv1", "official": 165], ["id": "sv2"]],
                              rows: [3, 0, 0, 0, 4, 0, 0, 0])
        let doc = try delta(upsert: target.cardFile.cards.map { card($0.id, name: $0.name, printings: $0.printingVariants?.keys()) },
                            remove: ["sv1-002"], upsertSets: [["id": "sv2"]])
        XCTAssertEqual(try base.applyDelta(cardsJsonGz: doc, rows: target.index), target)
    }

    func testDeltaAppliesGainedLostAndReembeddedRowsAndRemovedSet() throws {
        let base = try pack(cards: [card("sv1-001"), card("sv1-002", indexed: false), card("sv1-003"), card("sv2-001")],
                            sets: [["id": "sv1", "official": 165], ["id": "sv2"]],
                            rows: [1, 0, 0, 0, 3, 0, 0, 0, 4, 0, 0, 0])
        let doc = try delta(upsert: [card("sv1-003"), card("sv1-002"), card("sv1-001", indexed: false)],
                            remove: ["sv2-001"], removeSets: ["sv2"])
        let target = try pack(2, cards: [card("sv1-001", indexed: false), card("sv1-002"), card("sv1-003")],
                              rows: [2, 0, 0, 0, 9, 0, 0, 0])
        XCTAssertEqual(try base.applyDelta(cardsJsonGz: doc, rows: Data([9, 0, 0, 0, 2, 0, 0, 0])), target)
    }

    func testChainedDeltasKeepUntouchedBytesAndLaterUpsertWins() throws {
        let base = try pack(cards: [card("sv1-001"), card("sv1-003")], rows: [1, 0, 0, 0, 3, 0, 0, 0])
        let first = try delta(upsert: [card("sv1-002"), card("sv1-002", indexed: false), card("sv1-002")])
        let second = try delta(from: 2, to: 3, upsert: [card("sv1-003")], remove: ["sv1-001"])
        let result = try base.applyDelta(cardsJsonGz: first, rows: Data([8, 0, 0, 0, 2, 0, 0, 0]))
            .applyDelta(cardsJsonGz: second, rows: Data([4, 0, 0, 0]))
        XCTAssertEqual(result, try pack(3, cards: [card("sv1-002"), card("sv1-003")], rows: [2, 0, 0, 0, 4, 0, 0, 0]))
    }

    func testRowlessPackCanGainAndLoseIndex() throws {
        let base = try pack(cards: [card("sv1-001", indexed: false)])
        let added = try base.applyDelta(cardsJsonGz: delta(upsert: [card("sv1-001")]), rows: Data([1, 0, 0, 0]))
        let dropped = try added.applyDelta(cardsJsonGz: delta(from: 2, to: 3, upsert: [card("sv1-001", indexed: false)]), rows: nil)
        XCTAssertEqual(added.dim, 1)
        XCTAssertEqual(dropped.dim, 0)
        XCTAssertTrue(dropped.index.isEmpty)
    }

    func testMetadataOnlyDeltaKeepsRows() throws {
        let base = try pack(cards: [card("sv1-001"), card("sv1-002", indexed: false)], rows: [1, 0, 0, 0])
        let doc = try delta(upsert: [card("sv1-002", indexed: false, name: "Renamed")])
        let result = try base.applyDelta(cardsJsonGz: doc, rows: nil)
        XCTAssertEqual(result.index, base.index)
        XCTAssertEqual(result.cardFile.cards.last?.name, "Renamed")
    }

    func testRejectsDamagedIndexWrongBaseAndDuplicateIds() throws {
        XCTAssertThrowsError(try pack(cards: [card("sv1-001")], rows: [0, 0, 0]))
        XCTAssertThrowsError(try pack(cards: [card("sv1-001", indexed: false), card("sv1-001", indexed: false)]))
        let base = try pack(cards: [card("sv1-001")], rows: [1, 0, 0, 0])
        XCTAssertThrowsError(try base.applyDelta(cardsJsonGz: delta(from: 2, to: 3), rows: nil))
        XCTAssertThrowsError(try base.applyDelta(cardsJsonGz: delta(lang: "de"), rows: nil))
        XCTAssertThrowsError(try base.applyDelta(cardsJsonGz: delta(upsert: [card("sv1-002")]), rows: Data([0, 0, 0])))
    }

    func testVerifiedDeltaChecksFileHashesAndReconstructedResult() throws {
        let oldBytes = Data([1, 0, 0, 0])
        let base = try pack(cards: [card("sv1-001")], rows: Array(oldBytes))
        let doc = try delta(upsert: [card("sv1-002")])
        let expectedRows = Data([2, 0, 0, 0])
        let target = try pack(2, cards: [card("sv1-001"), card("sv1-002")], rows: Array(oldBytes + expectedRows))
        func descriptor(rows: Data) throws -> PackDelta {
            let cards = packFile("en/delta-1-2.json.gz", size: doc.count, hash: PackChecksums.sha256Hex(doc))
            let index = packFile("en/delta-1-2.bin", size: rows.count, hash: PackChecksums.sha256Hex(rows))
            return try JSONDecoder().decode(PackDelta.self, from: jsonData([
                "from": 1, "to": 2, "size": doc.count + rows.count, "files": ["cards": cards, "index": index],
                "result": [
                    "keysSha256": target.cardFile.keysSha256(), "indexSha256": PackChecksums.sha256Hex(target.index),
                    "cards": 2, "metadataCards": 2,
                ],
            ]))
        }
        let good = try descriptor(rows: expectedRows)
        let badRows = Data([3, 0, 0, 0])
        XCTAssertEqual(try base.applyDelta(good, cardsJsonGz: doc, rows: expectedRows), target)
        XCTAssertThrowsError(try base.applyDelta(good, cardsJsonGz: doc, rows: badRows))
        XCTAssertThrowsError(try base.applyDelta(descriptor(rows: badRows), cardsJsonGz: doc, rows: badRows))
        XCTAssertEqual(base.version, 1)
        XCTAssertEqual(base.index, oldBytes)
    }
}
