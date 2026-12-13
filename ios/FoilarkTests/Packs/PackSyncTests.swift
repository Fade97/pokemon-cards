// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of `PackSyncTest.kt` (without Room: the card catalog is a `RecordingImporter`) plus the cases the URLSession
/// transport adds: resumed downloads, the mobile data rule, disk space.
@MainActor
final class PackSyncTests: PackTestCase {
    // MARK: Deltas (docs/packs.md, "Applying a delta")

    func testDeltaTurnsTheOldPackIntoTheNewOneExactly() throws {
        let (doc, rows) = FxPack.delta(from: en1, to: en2)
        let applied = try en1.content.applyDelta(cardsJsonGz: doc, rows: rows)

        try applied.verify(FxPack.result(of: en2))
        XCTAssertEqual(applied.cardFile.cards, en2.content.cardFile.cards)
        XCTAssertEqual(applied.cardFile.sets, en2.content.cardFile.sets)
        XCTAssertEqual(applied.index, en2.index)
        XCTAssertEqual(applied.version, 2)
    }

    func testDeltaThatDoesNotReproduceTheResultIsRefused() throws {
        let (doc, cleanRows) = FxPack.delta(from: en1, to: en2)
        var rows = cleanRows
        rows[rows.startIndex] = rows[rows.startIndex] &+ 1
        let applied = try en1.content.applyDelta(cardsJsonGz: doc, rows: rows)
        XCTAssertThrowsError(try applied.verify(FxPack.result(of: en2))) { XCTAssertTrue($0 is PackIntegrityException) }
    }

    func testCardFileRoundTripsWithItsIndex() throws {
        let pack = en2
        let parsed = try PackContent.parse(cardsJsonGz: pack.cardsJsonGz, index: pack.index, dim: FxPack.dim)
        XCTAssertEqual(parsed.cardFile.cards, pack.content.cardFile.cards)
        XCTAssertEqual(parsed.cardFile.keysSha256(), pack.content.cardFile.keysSha256())
        XCTAssertEqual(parsed.index, pack.index)
    }

    // MARK: Catalog polling

    func testCatalogIsAskedForWithItsEtagAndA304KeepsIt() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)

        let first = try await manager.refreshCatalog()
        let second = try await manager.refreshCatalog()

        XCTAssertEqual(first, second)
        XCTAssertNil(server.requests[0].ifNoneMatch)
        XCTAssertNotNil(server.requests[1].ifNoneMatch)
        XCTAssertEqual(prefs.lastPolledAt, Date(timeIntervalSince1970: 1_794_916_800))
        XCTAssertFalse(manager.isPollDue())
        XCTAssertEqual(manager.catalog, first)
    }

    // Review d5a: overlapping refreshes share one request; a cancelled waiter leaves without cancelling the others'.
    func testOverlappingCatalogRefreshesShareOneRequest() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        let catalog = try await manager.refreshCatalog()

        final class Calls: @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            func add() { lock.withLock { count += 1 } }
            var value: Int { lock.withLock { count } }
        }
        let gate = CatalogRefreshGate()
        let calls = Calls()
        let release = AsyncStream<Void>.makeStream()
        let fetch: @Sendable () async throws -> PackCatalog = {
            calls.add()
            for await _ in release.stream { break }
            return catalog
        }
        let first = Task { try await gate.run(fetch) }
        try await Task.sleep(for: .milliseconds(20))
        let second = Task { try await gate.run(fetch) }
        let quitter = Task { try await gate.run(fetch) }
        try await Task.sleep(for: .milliseconds(20))
        quitter.cancel()
        do {
            _ = try await quitter.value
            XCTFail("a cancelled waiter leaves")
        } catch is CancellationError {}

        release.continuation.yield()
        release.continuation.finish()
        let a = try await first.value
        let b = try await second.value
        XCTAssertEqual(a, catalog)
        XCTAssertEqual(b, catalog)
        XCTAssertEqual(calls.value, 1, "one request for all of them")
    }

    func testCatalogOfAnUnknownFormatKeepsTheInstalledPacks() async throws {
        try await install([en1])

        server.catalogOverride = #"{"formatVersion": 2, "packs": {}}"#
        let outcome = try await sync(true)

        guard case .failed = outcome else { return XCTFail("expected a failed sync, got \(outcome)") }
        XCTAssertEqual(Set(installed.packs.keys), ["en"])
        XCTAssertEqual(manager.catalog?.packs["en"]?.version, 1)
    }

    /// #225: a stopped sync leaves no download or install "in progress", and giving up marks what was left failed.
    func testAStoppedSyncLeavesNoProgressBehindAndGivingUpFailsIt() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        server.removeFile("models/\(model).tflite") // the model download breaks off: a network error, retried later
        manager.addLanguages(["en"])

        guard case .retry = try await sync(true) else { return XCTFail("expected a retry") }
        let after = manager.state
        XCTAssertFalse(after.running)
        XCTAssertFalse(after.failed)
        XCTAssertTrue(after.progress.values.allSatisfy { if case .failed = $0 { true } else { false } })

        manager.gaveUp()
        XCTAssertTrue(manager.state.failed)
        XCTAssertTrue(manager.state.progress.values.allSatisfy { if case .failed = $0 { true } else { false } })
    }

    /// A malformed catalog ends the sync for good, not "running", and a new language clears that.
    func testMalformedCatalogFailsTheSyncForGoodAndANewLanguageClearsThat() async throws {
        server.catalogOverride = "not json"
        manager.addLanguages(["en"])

        guard case .failed = try await sync(true) else { return XCTFail("expected a failed sync") }
        XCTAssertFalse(manager.state.running)
        XCTAssertTrue(manager.state.failed)

        manager.addLanguages(["de"])
        XCTAssertFalse(manager.state.failed)
        XCTAssertEqual(manager.wanted, ["en", "de"])
    }

    func testRateLimitIsARetryWithTheServersWait() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        server.status["catalog.json"] = 429
        manager.addLanguages(["en"])

        let outcome = try await sync(true)
        XCTAssertEqual(outcome, .retry(reason: "Pack service rate limit, retry after 7 s"))
        XCTAssertEqual(manager.state.error, "Pack service rate limit, retry after 7 s")
        XCTAssertFalse(manager.state.failed)
    }

    func testNothingWantedAndNothingInstalledDoesNotTouchTheNetwork() async throws {
        try await syncDone(true)
        XCTAssertTrue(server.requests.isEmpty)
    }

    // MARK: Sync

    func testFirstSyncInstallsModelAndPackAndFillsTheCatalog() async throws {
        let model = try await install([en1], corners: Data(repeating: 3, count: 40))

        XCTAssertEqual(installed.model?.id, model)
        XCTAssertEqual(version("en"), 1)
        XCTAssertNotNil(installed.model?.cornersFile)
        XCTAssertEqual(installed.model.map { PackFileSystem.exists($0.cornersFile!) }, true)
        XCTAssertEqual(installed.cornerModelURL, installed.model?.cornersFile)
        XCTAssertEqual(installed.modelFileURL, installed.model?.embedderFile)
        XCTAssertEqual(importer.imports.map(\.lang), ["en"])
        XCTAssertEqual(importer.imports.first?.cardIds.count, 35)
        XCTAssertEqual(installed.catalogFilled, ["en": installed.packs["en"]!.dir.lastPathComponent])
        XCTAssertEqual(manager.installed, installed)
        XCTAssertTrue(manager.hasInstalledPacks)
        XCTAssertEqual(manager.state, PackSyncState(running: false, progress: [:], error: nil, failed: false))
    }

    // Review d5a: a sync isn't done while a verified pack's cards failed to reach the card catalog.
    func testAFailedCatalogImportIsNotDoneAndIsRetriedFromTheFiles() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        server.publish(de1, model: model)
        importer.failing = ["de"]
        manager.addLanguages(["en", "de"])

        let outcome = try await sync(false)

        guard case let .retry(reason) = outcome else { return XCTFail("expected a retry, got \(outcome)") }
        XCTAssertTrue(reason.hasPrefix("Card catalog import failed"), reason)
        XCTAssertEqual(importer.imports.map(\.lang), ["en"], "one failure doesn't stop the other language")
        XCTAssertEqual(installed.catalogPending, ["de"])
        XCTAssertEqual(manager.catalogPending, ["de"])
        XCTAssertEqual(version("de"), 1, "the verified pack stays installed")

        importer.failing = []
        server.clearRequests()
        try await syncDone(false)
        XCTAssertTrue(installed.catalogPending.isEmpty)
        XCTAssertFalse(server.paths().contains { $0.hasPrefix("de/") }, "imported from the files, nothing downloaded again")
    }

    func testAFailedImportAtStartIsSurfacedAndClearedOnceItWorks() async throws {
        try await install([en1])
        let stateFile = root.appendingPathComponent("state.json")
        var state = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: stateFile)) as? [String: Any])
        state["catalogFilled"] = [String: String]()
        try JSONSerialization.data(withJSONObject: state).write(to: stateFile)
        restart()
        importer.failing = ["en"]

        try await manager.fillCatalogFromInstalled()
        XCTAssertEqual(manager.catalogPending, ["en"])
        XCTAssertEqual(manager.state.error?.hasPrefix("Card catalog import failed"), true)

        importer.failing = []
        try await manager.fillCatalogFromInstalled()
        XCTAssertTrue(manager.catalogPending.isEmpty)
        XCTAssertNil(manager.state.error)
    }

    func testUpdateUsesTheDeltaChain() async throws {
        let model = try await install([en1])

        server.publish(en2, model: model, bases: [en1])
        server.clearRequests()
        try await syncDone(true)

        XCTAssertEqual(server.paths(), ["catalog.json", "en/delta-1-2.json.gz", "en/delta-1-2.bin"])
        let pack = try XCTUnwrap(installed.packs["en"])
        XCTAssertEqual(pack.meta.version, 2)
        XCTAssertEqual(try Data(contentsOf: pack.indexFile), en2.index)
        XCTAssertEqual(try PackCards.parse(cardsJsonGz: Data(contentsOf: pack.cardsFile)), en2.content.cardFile)
        let files = try FileManager.default.contentsOfDirectory(atPath: pack.dir.path)
        XCTAssertEqual(Set(files), [InstalledPack.cardsName, InstalledPack.indexName, InstalledPack.metaName])
        // The card catalog gets the new pack: the dropped card is gone from the list (the importer retires it).
        XCTAssertEqual(importer.imports.count, 2)
        let cardIds = Set(importer.imports[1].cardIds)
        XCTAssertFalse(cardIds.contains("sv1-002"))
        XCTAssertTrue(cardIds.contains("sv3-001"))
        XCTAssertEqual(importer.imports[1].cards.first { $0.id == "sv1-001" }?.name, "Renamed")
        XCTAssertEqual(installed.catalogFilled["en"], pack.dir.lastPathComponent)
    }

    func testPrintingsArriveWithADeltaAndStayInTheStoredCardFile() async throws {
        let model = try await install([en1])
        XCTAssertNil(importer.imports[0].cards.first { $0.id == "sv1-001" }?.printings)

        let en1b = withPrintings(en1, version: 2)
        server.publish(en1b, model: model, bases: [en1])
        try await syncDone(true)

        let pack = try XCTUnwrap(installed.packs["en"])
        XCTAssertEqual(pack.meta.version, 2)
        XCTAssertTrue(pack.meta.printingsKept)
        // The stored card file keeps them, so it can be the base of the next delta.
        XCTAssertEqual(try PackCards.parse(cardsJsonGz: Data(contentsOf: pack.cardsFile)).cards, en1b.content.cardFile.cards)
        let cards = Dictionary(uniqueKeysWithValues: importer.imports[1].cards.map { ($0.id, $0) })
        XCTAssertEqual(cards["sv1-001"]?.printings, ["holo"])
        XCTAssertEqual(cards["sv2-001"]?.printings, ["normal", "reverse"])
        XCTAssertNil(cards["sv1-002"]?.printings)
    }

    /// What an app from before #143 leaves after a delta: no printings in the card file or in pack.json, at the
    /// catalog's version. docs/packs.md: downloaded in full once.
    func testAPackAnOlderAppStoredIsDownloadedAgainInFull() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(withPrintings(en1, version: 1), model: model)
        manager.addLanguages(["en"])
        _ = try await sync(false)
        let old = try XCTUnwrap(installed.packs["en"])
        try en1.cardsJsonGz.write(to: old.cardsFile)
        let metaFile = old.dir.appendingPathComponent(InstalledPack.metaName)
        var meta = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: metaFile)) as? [String: Any])
        meta.removeValue(forKey: "printingsKept")
        try JSONSerialization.data(withJSONObject: meta).write(to: metaFile)
        restart()
        XCTAssertFalse(try XCTUnwrap(installed.packs["en"]).meta.printingsKept)

        server.clearRequests()
        try await syncDone(true)

        XCTAssertTrue(Set(server.paths()).isSuperset(of: ["en/cards-1.json.gz", "en/index-1.bin"]))
        XCTAssertTrue(try XCTUnwrap(installed.packs["en"]).meta.printingsKept)
        // Once is enough.
        server.clearRequests()
        try await syncDone(true)
        XCTAssertEqual(server.paths(), ["catalog.json"])
    }

    func testBrokenDeltaFallsBackToTheFullPack() async throws {
        let model = try await install([en1])

        // A delta that doesn't produce its promised result, though its files match their checksums.
        server.publish(en2, model: model, bases: [en1]) { rows in
            var rows = rows
            rows[rows.startIndex] = rows[rows.startIndex] &+ 1
            return rows
        }
        server.clearRequests()
        try await syncDone(true)

        XCTAssertTrue(server.paths().contains("en/cards-2.json.gz"))
        XCTAssertEqual(version("en"), 2)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(installed.packs["en"]).indexFile), en2.index)
    }

    func testModelChangeSwitchesEverythingOnlyAfterAllFilesAreVerified() async throws {
        let m1 = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: m1)
        server.publish(de1, model: m1)
        manager.addLanguages(["en", "de"])
        _ = try await sync(false)
        let before = installed

        // New model; the new DE index is served damaged, so nothing may switch.
        let m2 = server.publishModel("mnv4", Data(repeating: 9, count: 310))
        server.publish(FxPack("en", 2, sets: en1.sets, cards: en1.cards), model: m2)
        server.publish(FxPack("de", 2, sets: de1.sets, cards: de1.cards), model: m2)
        server.corrupt = ["de/index-2.bin": Data(count: server.files["de/index-2.bin"]!.count)]
        guard case .failed = try await sync(true) else { return XCTFail("expected a failed sync") }
        XCTAssertEqual(installed.model?.dir, before.model?.dir)
        XCTAssertEqual(installed.packs.mapValues(\.dir), before.packs.mapValues(\.dir))
        XCTAssertTrue(PackFileSystem.exists(try XCTUnwrap(before.model).embedderFile))

        server.corrupt = [:]
        try await syncDone(false)
        XCTAssertEqual(installed.model?.id, m2)
        XCTAssertEqual(installed.versions, ["de": 2, "en": 2])
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(before.model).dir.path), "the old model is deleted after the switch")
        XCTAssertTrue(installed.broken.isEmpty)
    }

    func testRemovedLanguageGoesButItsCardsStay() async throws {
        try await install([en1])
        let dir = try XCTUnwrap(installed.packs["en"]).dir

        try await manager.removeLanguage("en")

        XCTAssertTrue(installed.packs.isEmpty)
        XCTAssertTrue(manager.installed.isEmpty)
        XCTAssertFalse(manager.hasInstalledPacks)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        XCTAssertEqual(manager.wanted, [])
        // The importer is never asked to drop cards: owned copies point to them.
        XCTAssertEqual(importer.imports.count, 1)
    }

    func testRepairAndLoadReportsDoNotDeleteAPackASyncHasWrittenButNotCommitted() throws {
        let pending = try store.newPackDir(lang: "de", version: 1)
        try Data([1]).write(to: pending.appendingPathComponent("cards.json.gz"))

        restart()
        manager.repair("en")
        manager.reportLoad(PackLoad(loaded: nil, broken: ["en"], modelBroken: true, from: store.installed))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.path))

        // A commit under the sync lock cleans up as before.
        try store.commit { _ in }
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
    }

    /// #241: a catalog an older app filled is imported again once, from the files on disk, without the network.
    func testAnOlderCatalogIsFilledAgainFromTheInstalledPacksWithoutTheNetwork() async throws {
        try await install([FxPack("en", 1, sets: [FxSet("sv1", abbreviation: "SVI"), FxSet("sv2")], cards: en1.cards)])
        XCTAssertEqual(importer.imports.count, 1)
        XCTAssertEqual(importer.imports[0].setIds.sorted(), ["sv1", "sv2"])

        // An older app filled the catalog: no catalog format in state.json.
        let stateFile = root.appendingPathComponent("state.json")
        var state = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: stateFile)) as? [String: Any])
        state.removeValue(forKey: "catalogFormat")
        try JSONSerialization.data(withJSONObject: state).write(to: stateFile)
        restart()
        XCTAssertEqual(installed.catalogFilled, [:])
        // At app start, from the files on disk: the next sync can be a day away (the daily poll).
        server.clearRequests()
        MockPackProtocol.server = nil

        try await manager.fillCatalogFromInstalled()

        XCTAssertEqual(importer.imports.count, 2)
        XCTAssertEqual(Set(installed.catalogFilled.keys), ["en"])
        XCTAssertTrue(server.requests.isEmpty)
    }

    // MARK: Interrupted downloads, network rule, disk

    func testAnInterruptedDownloadResumesWithRangeAtTheNextSync() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        // The first 200 bytes of the index came before the connection broke; the server then answers 500.
        let sha = PackChecksums.sha256Hex(en1.index)
        try FileManager.default.createDirectory(at: store.downloadDir, withIntermediateDirectories: true)
        try en1.index.prefix(200).write(to: store.downloadDir.appendingPathComponent("\(sha)-index-1.bin.part"))
        server.status["en/index-1.bin"] = 500
        manager.addLanguages(["en"])

        guard case .retry = try await sync(true) else { return XCTFail("expected a retry") }
        XCTAssertFalse(manager.state.failed)
        let parts = try FileManager.default.contentsOfDirectory(at: store.downloadDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "part" }
        XCTAssertEqual(parts.count, 1)
        XCTAssertEqual(PackFileSystem.size(of: parts[0]), 200)
        XCTAssertTrue(installed.packs.isEmpty)
        if case let .failed(reason)? = manager.state.progress["en"] { XCTAssertFalse(reason.isEmpty) } else { XCTFail("the language is marked failed") }

        server.status = [:]
        server.clearRequests()
        try await syncDone(false)

        XCTAssertEqual(server.requests.map(\.path), ["en/index-1.bin"], "the verified card file and the model are not fetched again")
        XCTAssertEqual(server.requests.first?.range, "bytes=200-")
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(installed.packs["en"]).indexFile), en1.index)
        XCTAssertTrue(manager.state.progress.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.downloadDir.path), [], "downloads are cleaned up")
    }

    func testRequestsFollowTheMobileDataSetting() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        manager.addLanguages(["en"])
        _ = try await sync(true)
        XCTAssertFalse(server.requests.isEmpty)
        XCTAssertTrue(server.requests.allSatisfy { !$0.allowsExpensiveNetworkAccess && !$0.allowsConstrainedNetworkAccess })

        server.clearRequests()
        http = makeHTTP(mobileData: true)
        manager = makeManager()
        _ = try await sync(true)
        XCTAssertFalse(server.requests.isEmpty)
        XCTAssertTrue(server.requests.allSatisfy { $0.allowsExpensiveNetworkAccess && $0.allowsConstrainedNetworkAccess })
    }

    func testNotEnoughFreeStorageFailsBeforeDownloading() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        manager = makeManager(freeSpace: { 1_000 })
        manager.addLanguages(["en"])

        guard case let .failed(reason) = try await sync(true) else { return XCTFail("expected a failed sync") }
        XCTAssertTrue(reason.hasPrefix("Not enough free storage"), reason)
        XCTAssertEqual(server.paths(), ["catalog.json"])
        XCTAssertTrue(manager.state.failed)
    }

    func testTheFirstSyncOnAFullDiskFailsAndAFreedDiskInstalls() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        manager = makeManager(freeSpace: { 1_000 })
        manager.addLanguages(["en"])
        _ = try await sync(true)

        manager = makeManager(freeSpace: { PackSyncEngine.freeSpaceMargin * 10 })
        try await syncDone(true)
        XCTAssertEqual(version("en"), 1)
    }

    func testPacksAreKeptOutOfTheBackup() throws {
        let values = try root.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    // MARK: Helpers

    /// `pack` with printings on two of its cards, as ml/packs.py writes them since #143.
    private func withPrintings(_ pack: FxPack, version: Int) -> FxPack {
        FxPack(
            pack.lang, version, sets: pack.sets,
            cards: pack.cards.map { card in
                var card = card
                if card.id == "sv1-001" { card.printings = ["holo"] }
                if card.id == "sv2-001" { card.printings = ["normal", "reverse"] }
                return card
            }
        )
    }
}
