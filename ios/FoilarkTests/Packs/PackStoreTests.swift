// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore
import XCTest

@testable import Foilark

/// `PackStore.kt`: the active state, atomic commits, garbage collection, the catalog cache.
@MainActor
final class PackStoreTests: PackTestCase {
    private func stateJSON() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("state.json"))) as? [String: Any])
    }

    func testAnEmptyStoreHasNothingInstalled() {
        XCTAssertEqual(store.installed, .empty)
        XCTAssertTrue(store.installed.isEmpty)
        XCTAssertTrue(store.installed.usable.isEmpty)
        XCTAssertNil(store.cachedCatalog())
    }

    func testStateJSONKeepsTheAndroidShape() async throws {
        let model = try await install([en1])
        let state = try stateJSON()
        XCTAssertEqual(Set(state.keys), ["model", "packs", "broken", "modelBroken", "catalogFilled", "catalogFormat"])
        XCTAssertEqual(state["catalogFormat"] as? Int, PackStore.catalogFormat)
        XCTAssertEqual(PackStore.catalogFormat, 2)
        XCTAssertEqual((state["model"] as? String)?.hasPrefix("\(model)-"), true)
        let packs = try XCTUnwrap(state["packs"] as? [String: String])
        XCTAssertEqual(packs["en"]?.hasPrefix("en-1-"), true)
        // pack.json and model.json name the same fields as the Android files.
        let meta = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: XCTUnwrap(installed.packs["en"]).dir.appendingPathComponent("pack.json"))
        ) as? [String: Any])
        XCTAssertEqual(
            Set(meta.keys),
            ["lang", "version", "model", "dim", "cards", "modelSha256", "indexSha256", "keysSha256", "metadataCards", "sets", "printingsKept"]
        )
        let modelMeta = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: XCTUnwrap(installed.model).dir.appendingPathComponent("model.json"))
        ) as? [String: Any])
        XCTAssertEqual(modelMeta["id"] as? String, model)
        XCTAssertEqual(modelMeta["dim"] as? Int, FxPack.dim)
        XCTAssertNotNil(modelMeta["embedderSha256"])
    }

    func testInstalledStateSurvivesARestart() async throws {
        let model = try await install([en1, de1])
        let before = installed
        restart()
        XCTAssertEqual(store.installed, before)
        XCTAssertEqual(manager.installed, before)
        XCTAssertEqual(installed.model?.id, model)
        XCTAssertEqual(manager.catalog?.packs.keys.sorted(), ["de", "en"])
    }

    func testBrokenMarksFollowThePacksAndTheirDirectories() async throws {
        try await install([en1, de1])
        try store.commit(collectGarbage: false) { $0.addBroken = ["en", "fr"] }
        XCTAssertEqual(installed.broken, ["en"], "a language that isn't installed can't be broken")
        XCTAssertEqual(installed.usable, ["de"])

        try store.commit(collectGarbage: false) { $0.clearBroken = ["en"] }
        XCTAssertTrue(installed.broken.isEmpty)

        // A report about another directory than the active one is ignored.
        let other = try store.newPackDir(lang: "en", version: 1)
        try store.commit(collectGarbage: false) { $0.addBrokenIfActive = ["en": other] }
        XCTAssertTrue(installed.broken.isEmpty)
        let active = try XCTUnwrap(installed.packs["en"]).dir
        try store.commit(collectGarbage: false) { $0.addBrokenIfActive = ["en": active] }
        XCTAssertEqual(installed.broken, ["en"])

        // The mark stays through later commits and goes when the language does.
        try store.commit { _ in }
        XCTAssertEqual(installed.broken, ["en"])
        try store.commit { $0.removedPacks = ["en"] }
        XCTAssertTrue(installed.broken.isEmpty)
        XCTAssertEqual(Set(installed.packs.keys), ["de"])
    }

    func testModelBrokenIsOnlySetForTheActiveModelAndClearsWithANewOne() async throws {
        try await install([en1])
        let other = root.appendingPathComponent("models/other-1", isDirectory: true)
        try store.commit(collectGarbage: false) { $0.modelBrokenIfActive = other }
        XCTAssertFalse(installed.modelBroken)

        let active = try XCTUnwrap(installed.model).dir
        try store.commit(collectGarbage: false) { $0.modelBrokenIfActive = active }
        XCTAssertTrue(installed.modelBroken)
        XCTAssertTrue(installed.usable.isEmpty)

        try store.commit(collectGarbage: false) { $0.modelBroken = false }
        XCTAssertFalse(installed.modelBroken)
    }

    func testCleanUpDeletesDirectoriesNoStateNames() async throws {
        try await install([en1])
        let orphanPack = try store.newPackDir(lang: "de", version: 3)
        let orphanModel = try store.newModelDir(id: "old")
        let keep = try XCTUnwrap(installed.packs["en"]).dir

        store.cleanUp()

        XCTAssertFalse(FileManager.default.fileExists(atPath: orphanPack.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphanModel.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path))
    }

    func testAPackWhoseMetadataCannotBeReadCountsAsBroken() async throws {
        try await install([en1])
        try FileManager.default.removeItem(at: XCTUnwrap(installed.packs["en"]).dir.appendingPathComponent("pack.json"))
        restart()
        XCTAssertTrue(installed.packs.isEmpty)
        XCTAssertEqual(installed.broken, ["en"])
    }

    func testAModelWhoseMetadataCannotBeReadCountsAsBroken() async throws {
        try await install([en1])
        try FileManager.default.removeItem(at: XCTUnwrap(installed.model).dir.appendingPathComponent("model.json"))
        restart()
        XCTAssertNil(installed.model)
        XCTAssertTrue(installed.modelBroken)
        XCTAssertTrue(installed.usable.isEmpty)
    }

    func testAnUnreadableStateFileMeansNothingIsInstalled() async throws {
        try await install([en1])
        try Data("{ not json".utf8).write(to: root.appendingPathComponent("state.json"))
        restart()
        XCTAssertEqual(installed, .empty)
    }

    func testCatalogAndEtagAreStoredTogetherAndTheEtagGoesWithItsCatalog() throws {
        XCTAssertNil(store.cachedCatalog())
        try store.saveCatalog(body: Data("{\"a\":1}".utf8), etag: "\"e1\"")
        XCTAssertEqual(store.cachedCatalog()?.etag, "\"e1\"")
        XCTAssertEqual(store.cachedCatalog().map { String(decoding: $0.body, as: UTF8.self) }, "{\"a\":1}")

        try store.saveCatalog(body: Data("{\"a\":2}".utf8), etag: nil)
        XCTAssertNil(store.cachedCatalog()?.etag, "an etag never describes a catalog that isn't stored")
        XCTAssertEqual(store.cachedCatalog().map { String(decoding: $0.body, as: UTF8.self) }, "{\"a\":2}")
    }

    // Review d5a: a slower refresh can't put an older catalog or ETag over the one stored since it started.
    func testAConditionalSaveSkipsWhenTheStoredCatalogChangedMeanwhile() throws {
        try store.saveCatalog(body: Data("{\"a\":1}".utf8), etag: "\"e1\"")
        let basis = store.cachedCatalog()
        try store.saveCatalog(body: Data("{\"a\":3}".utf8), etag: "\"e3\"") // another refresh won

        let saved = try store.saveCatalog(body: Data("{\"a\":2}".utf8), etag: "\"e2\"", ifStoredIs: basis)

        XCTAssertFalse(saved)
        XCTAssertEqual(store.cachedCatalog()?.etag, "\"e3\"")
        XCTAssertEqual(store.cachedCatalog().map { String(decoding: $0.body, as: UTF8.self) }, "{\"a\":3}")
        let current = store.cachedCatalog()
        XCTAssertTrue(try store.saveCatalog(body: Data("{\"a\":4}".utf8), etag: nil, ifStoredIs: current))
        XCTAssertNil(store.cachedCatalog()?.etag)
    }

    func testClearDownloadsKeepsPartialFiles() throws {
        try FileManager.default.createDirectory(at: store.downloadDir, withIntermediateDirectories: true)
        let complete = store.downloadDir.appendingPathComponent("aa-index-1.bin")
        let part = store.downloadDir.appendingPathComponent("bb-index-1.bin.part")
        try Data([1]).write(to: complete)
        try Data([2]).write(to: part)

        store.clearDownloads()
        XCTAssertFalse(FileManager.default.fileExists(atPath: complete.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: part.path))

        store.clearDownloads(keepPartial: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: part.path))
    }

    func testNewDirectoriesAreNamedAfterLanguageVersionAndASuffix() throws {
        let dir = try store.newPackDir(lang: "zh-tw", version: 12)
        XCTAssertTrue(dir.lastPathComponent.hasPrefix("zh-tw-12-"))
        XCTAssertEqual(dir.lastPathComponent.count, "zh-tw-12-".count + 8)
        XCTAssertEqual(dir.deletingLastPathComponent().lastPathComponent, "langs")
        let model = try store.newModelDir(id: "mnv3-abc")
        XCTAssertEqual(model.deletingLastPathComponent().lastPathComponent, "models")
    }

    func testTheDefaultRootIsInApplicationSupportAndNotBackedUp() throws {
        let root = try PackStore.defaultRoot()
        XCTAssertTrue(root.path.contains("Application Support"), root.path)
        XCTAssertEqual(root.lastPathComponent, "packs")
    }

    func testFreeSpaceIsReported() {
        XCTAssertNotNil(store.availableCapacity())
    }

    func testPacksAndModelsAreCountedInBytes() async throws {
        try await install([en1])
        let pack = try XCTUnwrap(installed.packs["en"])
        let meta = PackFileSystem.size(of: pack.dir.appendingPathComponent("pack.json"))
        XCTAssertEqual(pack.size, Int64(en1.cardsJsonGz.count + en1.index.count) + meta)
    }
}
