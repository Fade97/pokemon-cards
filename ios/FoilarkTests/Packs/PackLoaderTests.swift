// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore
import XCTest

@testable import Foilark

/// The checks on load (docs/packs.md, "Checks"). Port of the loader tests in `PackSyncTest.kt`.
@MainActor
final class PackLoaderTests: PackTestCase {
    func testLoaderReadsInstalledPacksAndLeavesOutABrokenOne() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        server.publish(de1, model: model)
        manager.addLanguages(["en", "de"])
        _ = try await sync(false)

        let ok = PackLoader.load(installed)
        let loaded = try XCTUnwrap(ok.loaded)
        XCTAssertEqual(loaded.languages, ["de", "en"])
        XCTAssertEqual(loaded.index.size, en1.content.indexedIds.count + de1.content.indexedIds.count)
        XCTAssertEqual(loaded.modelBytes, modelBytes)
        XCTAssertEqual(loaded.dim, FxPack.dim)
        let first = try XCTUnwrap(loaded.index.cards.first)
        XCTAssertEqual(first.key, "de/sv1-001")
        XCTAssertEqual(first.setName, "Set sv1")
        XCTAssertEqual(first.official, 10)
        XCTAssertTrue(ok.broken.isEmpty)

        // Same size, other bytes: only the checksum can tell. The cached check must notice the new mtime. The damage
        // goes into a copy of the pack in a fresh directory, the way a new pack is installed.
        let de = try XCTUnwrap(installed.packs["de"])
        let damaged = try store.newPackDir(lang: "de", version: 1)
        for name in try FileManager.default.contentsOfDirectory(atPath: de.dir.path) {
            try FileManager.default.copyItem(at: de.dir.appendingPathComponent(name), to: damaged.appendingPathComponent(name))
        }
        let index = damaged.appendingPathComponent(InstalledPack.indexName)
        try Data(count: Int(PackFileSystem.size(of: index))).write(to: index)
        let mtime = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: de.indexFile.path)[.modificationDate] as? Date)
        try FileManager.default.setAttributes([.modificationDate: mtime.addingTimeInterval(5)], ofItemAtPath: index.path)
        try store.commit(collectGarbage: false) { $0.packs["de"] = damaged }
        XCTAssertTrue(PackFileSystem.exists(damaged.appendingPathComponent("verified")), "the copy keeps the check remembered for the old file")

        let load = PackLoader.load(installed)
        XCTAssertEqual(load.broken, ["de"])
        XCTAssertEqual(load.loaded?.languages, ["en"])

        manager.reportLoad(load)
        XCTAssertEqual(installed.usable, ["en"])
        XCTAssertEqual(manager.installed.usable, ["en"])
        // A repair downloads the broken pack in full and clears the mark.
        manager.repair("de")
        try await syncDone(false)
        XCTAssertEqual(installed.usable, ["de", "en"])
    }

    func testAPassedCheckIsRememberedAndRepeatedWhenTheFileChanges() async throws {
        try await install([en1, de1])
        let pack = try XCTUnwrap(installed.packs["de"])
        let marker = pack.dir.appendingPathComponent("verified")
        XCTAssertFalse(PackFileSystem.exists(marker))

        XCTAssertNotNil(PackLoader.load(installed).loaded)
        XCTAssertTrue(PackFileSystem.exists(marker))
        let stamp = try String(contentsOf: marker, encoding: .utf8)
        XCTAssertTrue(stamp.hasPrefix("index.bin:\(PackFileSystem.size(of: pack.indexFile)):"), stamp)

        // Loading again keeps the one line and does not hash again.
        XCTAssertNotNil(PackLoader.load(installed).loaded)
        XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), stamp)
    }

    func testLoadOfAnOlderGenerationDoesNotMarkTheNewOneBroken() async throws {
        let m1 = try await install([en1])
        let v1 = installed

        // A pack update commits v2 and deletes v1 while recognition still loads the v1 snapshot.
        server.publish(en2, model: m1)
        try await syncDone(true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(v1.packs["en"]).dir.path))
        let stalePack = PackLoader.load(v1)
        XCTAssertEqual(stalePack.broken, ["en"])
        manager.reportLoad(stalePack)
        XCTAssertEqual(installed.usable, ["en"])

        // Same for a model switch: the old model's failure is not the new model's.
        let v2 = installed
        let m2 = server.publishModel("mnv4", Data(repeating: 9, count: 310))
        server.publish(FxPack("en", 3, sets: en2.sets, cards: en2.cards), model: m2)
        try await syncDone(true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(v2.model).dir.path))
        let staleModel = PackLoader.load(v2)
        XCTAssertTrue(staleModel.modelBroken)
        manager.reportLoad(staleModel)
        XCTAssertFalse(installed.modelBroken)
        XCTAssertEqual(PackLoader.load(installed).loaded?.languages, ["en"])
    }

    // Review d5a: an engine built from a loaded snapshot holds its index, and through it the lease on its files.
    func testAPackSwitchKeepsTheFilesOfALoadedSnapshotUntilItsIndexIsReleased() async throws {
        let m1 = try await install([en1])
        let v1 = installed
        var index: ReferenceIndex? = try XCTUnwrap(PackLoader.load(v1).loaded).index
        let model = try XCTUnwrap(v1.model)
        let oldPack = try XCTUnwrap(v1.packs["en"])

        // A model switch commits new directories while the engine (here: its index) still lives.
        let m2 = server.publishModel("mnv4", Data(repeating: 9, count: 310))
        server.publish(FxPack("en", 2, sets: en2.sets, cards: en2.cards), model: m2)
        try await syncDone(true)
        XCTAssertNotEqual(installed.model?.id, m1)
        XCTAssertTrue(PackFileSystem.exists(model.embedderFile), "a deferred Metal load can still read the old model")
        XCTAssertTrue(PackFileSystem.exists(oldPack.indexFile))
        XCTAssertNotNil(index?.size)

        // Released: the next collection (the start of the next sync) deletes them.
        index = nil
        store.cleanUp()
        XCTAssertFalse(FileManager.default.fileExists(atPath: model.dir.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldPack.dir.path))
    }

    func testAnExplicitLeaseProtectsASnapshotUntilReleased() async throws {
        try await install([en1])
        let snapshot = installed
        let dir = try XCTUnwrap(snapshot.packs["en"]).dir
        let lease = store.lease(snapshot)

        try await manager.removeLanguage("en")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))

        lease.release()
        lease.release() // a second release changes nothing
        store.cleanUp()
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }

    func testDamagedModelDisablesRecognition() async throws {
        try await install([en1])
        try Data(count: 300).write(to: try XCTUnwrap(installed.model).embedderFile)

        let load = PackLoader.load(installed)

        XCTAssertNil(load.loaded)
        XCTAssertTrue(load.modelBroken)
        manager.reportLoad(load)
        XCTAssertTrue(installed.usable.isEmpty)
        try await syncDone(false)
        XCTAssertFalse(installed.modelBroken)
        XCTAssertEqual(PackLoader.load(installed).loaded?.languages, ["en"])
    }

    func testAPackBuiltForAnotherModelIsLeftOut() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        server.publish(de1, model: model)
        manager.addLanguages(["en", "de"])
        _ = try await sync(false)
        // pack.json of de names another model than the installed one.
        let de = try XCTUnwrap(installed.packs["de"])
        let metaFile = de.dir.appendingPathComponent(InstalledPack.metaName)
        var meta = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: metaFile)) as? [String: Any])
        meta["modelSha256"] = String(repeating: "0", count: 64)
        try JSONSerialization.data(withJSONObject: meta).write(to: metaFile)
        restart()

        let load = PackLoader.load(installed)

        XCTAssertEqual(load.broken, ["de"])
        XCTAssertEqual(load.loaded?.languages, ["en"])
    }

    func testFewerThanTwoCardsLoadNothing() async throws {
        try await install([FxPack("en", 1, sets: [FxSet("sv1")], cards: [FxCard("sv1-001"), FxCard("sv1-002", image: nil)])])
        let load = PackLoader.load(installed)
        XCTAssertNil(load.loaded)
        XCTAssertTrue(load.broken.isEmpty)
        XCTAssertFalse(load.modelBroken)
    }

    func testTheInstalledValueNamesTheFilesRecognitionLoads() async throws {
        try await install([en1, de1], corners: Data(repeating: 3, count: 40))
        let value = installed

        XCTAssertEqual(value.versions, ["en": 1, "de": 1])
        XCTAssertEqual(value.usable, ["en", "de"])
        XCTAssertEqual(value.modelFileURL?.lastPathComponent, InstalledModel.embedderName)
        XCTAssertEqual(value.cornerModelURL?.lastPathComponent, InstalledModel.cornersName)
        XCTAssertEqual(value.indexFileURLs["en"]?.lastPathComponent, InstalledPack.indexName)
        XCTAssertEqual(value.cardsFileURLs["de"]?.lastPathComponent, InstalledPack.cardsName)
        XCTAssertEqual(Set(value.indexFileURLs.keys), ["en", "de"])
        XCTAssertGreaterThan(value.packs["en"]?.size ?? 0, 0)
        XCTAssertGreaterThan(value.model?.size ?? 0, 0)

        manager.repair("de")
        XCTAssertEqual(manager.installed.usable, ["en"])
        XCTAssertEqual(Set(manager.installed.indexFileURLs.keys), ["en"])
    }
}
