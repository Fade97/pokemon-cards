// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import XCTest
@testable import FoilarkCore

final class PackPlannerTests: XCTestCase {
    private func delta(_ from: Int, _ to: Int, size: Int) -> [String: Any] {
        [
            "from": from, "to": to, "size": size,
            "files": ["cards": packFile("en/delta-\(from)-\(to).json.gz", size: size)],
            "result": ["keysSha256": "keys", "cards": 1, "metadataCards": 1],
        ]
    }

    private func entry(
        _ lang: String = "en", version: Int = 5, model: String? = "m1", modelHash: String? = nil,
        deltas: [[String: Any]] = []
    ) -> [String: Any] {
        var files = ["cards": packFile("\(lang)/cards-\(version).json.gz", size: 100)]
        var fields: [String: Any] = [
            "version": version, "dim": 4, "cards": 0, "metadataCards": 12,
            "sets": 2, "keysSha256": "keys", "size": 1_000, "deltas": deltas,
        ]
        if let model {
            files["index"] = packFile("\(lang)/index-\(version).bin", size: 900)
            fields["model"] = model
            fields["modelSha256"] = modelHash ?? "sha-\(model)"
            fields["indexSha256"] = "idx"
            fields["cards"] = 10
        }
        fields["files"] = files
        return fields
    }

    private func installed(_ version: Int, lang: String = "en", hash: String = "sha-m1", keepsPrintings: Bool = true) -> PackMeta {
        PackMeta(lang: lang, version: version, model: "m1", dim: 4, cards: 10, modelSha256: hash,
                 indexSha256: "idx", keysSha256: "keys", metadataCards: 12, sets: 2, printingsKept: keepsPrintings)
    }

    private func catalog(_ entries: [String: [String: Any]]) throws -> PackCatalog {
        let ids = Set(entries.values.compactMap { $0["model"] as? String })
        let models = ids.map { id in
            (id, ["embedder": packFile("models/\(id).tflite", size: 50), "dim": 4])
        }
        return try PackCatalog.parse(jsonData([
            "formatVersion": 1, "generatedAt": "now", "models": Dictionary(uniqueKeysWithValues: models),
            "packs": entries, "ignoredField": "new builder metadata",
        ]))
    }

    func testFreshInstallGetsFullPack() throws {
        let pack = try XCTUnwrap(catalog(["en": entry()]).packs["en"])
        XCTAssertEqual(PackPlanner.pick(installed: nil, entry: pack), .full(pack))
    }

    func testLegacyPackThatDroppedPrintingsGetsFullPack() throws {
        let pack = try XCTUnwrap(catalog(["en": entry(deltas: [delta(4, 5, size: 10)])]).packs["en"])
        for version in [4, 5] {
            let bytes = try JSONEncoder().encode(installed(version))
            var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            legacy.removeValue(forKey: "printingsKept")
            let meta = try JSONDecoder().decode(PackMeta.self, from: jsonData(legacy))
            XCTAssertFalse(meta.printingsKept)
            XCTAssertEqual(PackPlanner.pick(installed: meta, entry: pack), .full(pack))
        }
    }

    func testCurrentVersionNeedsNothing() throws {
        let pack = try XCTUnwrap(catalog(["en": entry()]).packs["en"])
        XCTAssertNil(PackPlanner.pick(installed: installed(5, hash: "SHA-M1"), entry: pack))
    }

    func testCompleteSmallerChainUsesDeltas() throws {
        let pack = try XCTUnwrap(catalog(["en": entry(deltas: [
            delta(2, 3, size: 10), delta(3, 4, size: 10), delta(4, 5, size: 10),
        ])]).packs["en"])
        let download = PackPlanner.pick(installed: installed(3), entry: pack)
        XCTAssertEqual(download, .deltas(pack, chain: Array(pack.deltas.suffix(2))))
        XCTAssertEqual(download?.size, 20)
    }

    func testChainAsLargeAsFullPackUsesFullPack() throws {
        let pack = try XCTUnwrap(catalog(["en": entry(deltas: [
            delta(3, 4, size: 500), delta(4, 5, size: 500),
        ])]).packs["en"])
        XCTAssertEqual(PackPlanner.pick(installed: installed(3), entry: pack), .full(pack))
    }

    func testGapNonIncreasingOrOvershootingDeltasUseFullPack() throws {
        for chain in [[delta(4, 5, size: 10)], [delta(2, 2, size: 10)], [delta(2, 6, size: 10)]] {
            let pack = try XCTUnwrap(catalog(["en": entry(deltas: chain)]).packs["en"])
            XCTAssertNil(PackPlanner.deltaChain(from: 2, entry: pack))
            XCTAssertEqual(PackPlanner.pick(installed: installed(2), entry: pack), .full(pack))
        }
    }

    func testChangedModelHashOrOlderCatalogUsesFullPack() throws {
        let pack = try XCTUnwrap(catalog(["en": entry(deltas: [delta(4, 5, size: 10)])]).packs["en"])
        XCTAssertEqual(PackPlanner.pick(installed: installed(4, hash: "old"), entry: pack), .full(pack))
        XCTAssertEqual(PackPlanner.pick(installed: installed(6), entry: pack), .full(pack))
    }

    func testModelChangeDownloadsEveryLanguageInFullEvenForSameEmbedder() throws {
        let catalog = try catalog([
            "en": entry("en", version: 6, model: "m2", modelHash: "sha-m1", deltas: [delta(5, 6, size: 10)]),
            "de": entry("de", version: 2, model: "m2", modelHash: "sha-m1"),
        ])
        let plan = PackPlanner.plan(catalog: catalog, activeModel: "m1", modelOk: true,
                                    installed: ["en": installed(5), "de": installed(2, lang: "de")], wanted: ["en", "de"])
        XCTAssertTrue(plan.modelChange)
        XCTAssertTrue(plan.downloadModel)
        XCTAssertEqual(plan.model?.id, "m2")
        XCTAssertEqual(plan.downloads, catalog.packs.mapValues(PackDownload.full))
    }

    func testFirstInstallFetchesModelWithoutCountingAsChange() throws {
        let plan = try PackPlanner.plan(catalog: catalog(["en": entry()]), activeModel: nil, modelOk: true,
                                        installed: [:], wanted: ["en"])
        XCTAssertFalse(plan.modelChange)
        XCTAssertTrue(plan.downloadModel)
        XCTAssertEqual(Set(plan.downloads.keys), ["en"])
    }

    func testUnwantedRemovedMissingUnavailableBrokenForcedFull() throws {
        let catalog = try catalog(["en": entry()])
        let plan = PackPlanner.plan(catalog: catalog, activeModel: "m1", modelOk: true,
                                    installed: ["en": installed(5), "fr": installed(1, lang: "fr")],
                                    wanted: ["en", "pl"], forceFull: ["en"])
        XCTAssertEqual(plan.remove, ["fr"])
        XCTAssertEqual(plan.unavailable, ["pl"])
        XCTAssertEqual(plan.downloads, catalog.packs.mapValues(PackDownload.full))
        XCTAssertFalse(plan.downloadModel)
    }

    func testBrokenModelIsDownloadedAgainWithoutRefetchingCurrentPacks() throws {
        let plan = try PackPlanner.plan(catalog: catalog(["en": entry()]), activeModel: "m1", modelOk: false,
                                        installed: ["en": installed(5)], wanted: ["en"])
        XCTAssertTrue(plan.downloadModel)
        XCTAssertFalse(plan.modelChange)
        XCTAssertTrue(plan.downloads.isEmpty)
    }

    func testRolloutKeepsInstalledModel() throws {
        let catalog = try catalog(["en": entry(version: 6, model: "m2"), "de": entry("de", version: 3)])
        let plan = PackPlanner.plan(catalog: catalog, activeModel: "m1", modelOk: true,
                                    installed: ["en": installed(5), "de": installed(2, lang: "de")], wanted: ["en", "de"])
        XCTAssertFalse(plan.modelChange)
        XCTAssertEqual(plan.model?.id, "m1")
        XCTAssertEqual(Set(plan.downloads.keys), ["de"])
        XCTAssertEqual(plan.unavailable, ["en"])
    }

    func testFirstInstallChoosesModelByNumberOfPacksThenId() throws {
        let catalog = try catalog(["en": entry(model: "m1"), "de": entry("de", model: "m2"), "ja": entry("ja", model: "m2")])
        XCTAssertEqual(PackPlanner.plan(catalog: catalog, activeModel: nil, modelOk: false,
                                        installed: [:], wanted: ["en", "de", "ja"]).model?.id, "m2")
        XCTAssertEqual(PackPlanner.plan(catalog: catalog, activeModel: nil, modelOk: false,
                                        installed: [:], wanted: ["en", "de"]).model?.id, "m1")
    }

    func testPacksWithoutEmbeddingsAreNotUsable() throws {
        let plan = try PackPlanner.plan(catalog: catalog(["en": entry(model: nil)]), activeModel: nil, modelOk: true,
                                        installed: [:], wanted: ["en"])
        XCTAssertTrue(plan.isEmpty)
        XCTAssertEqual(plan.unavailable, ["en"])
    }

    func testCatalogPollingAndPreferenceDefaults() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let defaults = try JSONDecoder().decode(PackPreferences.self, from: Data("{}".utf8))
        XCTAssertEqual(defaults, PackPreferences())
        XCTAssertTrue(CatalogPolling.isDue(lastPolledAt: defaults.lastPolledAt, now: now))
        XCTAssertFalse(CatalogPolling.isDue(lastPolledAt: now - 3 * 3_600, now: now))
        XCTAssertTrue(CatalogPolling.isDue(lastPolledAt: now - 20 * 3_600, now: now))
        XCTAssertTrue(CatalogPolling.isDue(lastPolledAt: now + 2 * 86_400, now: now))
        let preferences = PackPreferences(wanted: ["en", "de"], pickerDone: true, lastPollMilliseconds: 1_800_000_000_000)
        XCTAssertEqual(preferences.lastPolledAt, now)
        let encoded = try JSONEncoder().encode(preferences)
        XCTAssertEqual(try JSONDecoder().decode(PackPreferences.self, from: encoded), preferences)
    }
}

final class PackCatalogTests: XCTestCase {
    private func catalog(hash: String, path: String = "models/m1.tflite", version: Int = 1) throws -> PackCatalog {
        try PackCatalog.parse(jsonData([
            "formatVersion": version,
            "models": ["m1": ["embedder": ["path": path, "size": 5, "sha256": hash], "dim": 4]],
            "packs": [:],
        ]))
    }

    func testCatalogNormalizesHexAndRejectsBadHashes() throws {
        let model = try XCTUnwrap(catalog(hash: String(repeating: "AB", count: 32)).models["m1"])
        XCTAssertEqual(model.embedder.sha256, String(repeating: "ab", count: 32))
        XCTAssertEqual(model.inputSize, 224)
        XCTAssertEqual(model.size, 5)
        for hash in ["../../databases/x", String(repeating: "ab", count: 31), String(repeating: "g", count: 64)] {
            XCTAssertThrowsError(try catalog(hash: hash)) {
                XCTAssertTrue(($0 as? PackIntegrityException)?.message.contains("bad sha256") == true)
            }
        }
    }

    func testUnsupportedFormatAndPathsOutsidePacksAreRefused() {
        let hash = String(repeating: "0", count: 64)
        XCTAssertThrowsError(try catalog(hash: hash, version: 2)) {
            XCTAssertEqual($0 as? UnsupportedPackFormatException, UnsupportedPackFormatException(version: 2))
        }
        for path in ["", "/models/m1.tflite", "models/../m1.tflite"] {
            XCTAssertThrowsError(try catalog(hash: hash, path: path))
        }
    }
}

func jsonData(_ object: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
}

func packFile(_ path: String, size: Int, hash: String = String(repeating: "0", count: 64)) -> [String: Any] {
    ["path": path, "size": size, "sha256": hash]
}
