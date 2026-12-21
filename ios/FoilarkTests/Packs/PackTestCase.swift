// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore
import XCTest

@testable import Foilark

/// A pack service against a fake backend (`FakePackServer` behind a `URLProtocol`), on a temporary directory.
@MainActor
class PackTestCase: XCTestCase {
    var temp: URL!
    var root: URL!
    var server: FakePackServer!
    var store: PackStore!
    var http: PackHttp!
    var suite: String!
    var defaults: UserDefaults!
    /// The app's preferences; `FoilarkCore` has a value type of the same name.
    var prefs: Foilark.PackPreferences!
    var importer: RecordingImporter!
    var manager: PackManager!

    let modelBytes = Data((0..<300).map { UInt8(truncatingIfNeeded: $0 * 7) })

    /// Unchanged between the versions; they make the full pack much bigger than a delta, as in real packs.
    var filler: [FxCard] { (10...39).map { FxCard("sv2-0\($0)") } }

    var en1: FxPack {
        FxPack(
            "en", 1, sets: [FxSet("sv1"), FxSet("sv2")],
            cards: [FxCard("sv1-001"), FxCard("sv1-002"), FxCard("sv1-003", image: nil), FxCard("sv2-001"), FxCard("sv2-002")] + filler
        )
    }

    /// v2: a renamed card, a removed one, a new set with two cards (one without image).
    var en2: FxPack {
        FxPack(
            "en", 2, sets: [FxSet("sv1"), FxSet("sv2"), FxSet("sv3")],
            cards: [
                FxCard("sv1-001", name: "Renamed"), FxCard("sv1-003", image: nil), FxCard("sv2-001"), FxCard("sv2-002"),
                FxCard("sv3-001"), FxCard("sv3-002", image: nil),
            ] + filler
        )
    }

    var de1: FxPack {
        FxPack("de", 1, sets: [FxSet("sv1")], cards: [FxCard("sv1-001"), FxCard("sv1-002")])
    }

    override func setUp() async throws {
        try await super.setUp()
        server = FakePackServer()
        MockPackProtocol.server = server
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("foilark-packs-\(UUID().uuidString)")
        root = temp.appendingPathComponent("packs")
        suite = "foilark.packs.test.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        prefs = Foilark.PackPreferences(defaults: defaults)
        importer = RecordingImporter()
        store = PackStore(root: root)
        http = makeHTTP()
        manager = makeManager()
    }

    override func tearDown() async throws {
        MockPackProtocol.server = nil
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: temp)
        try await super.tearDown()
    }

    func makeHTTP(mobileData: Bool = false) -> PackHttp {
        PackHttp(
            baseURL: "https://pack.test/", downloadDir: store.downloadDir, allowsMobileData: { mobileData },
            configuration: { MockPackProtocol.configuration() }
        )
    }

    func makeManager(freeSpace: (@Sendable () -> Int64?)? = nil) -> PackManager {
        let fixed = Date(timeIntervalSince1970: 1_794_916_800)
        return PackManager(
            store: store, prefs: prefs, http: http, importer: importer, clock: { fixed }, freeSpace: freeSpace ?? { nil }
        )
    }

    /// A new process: the same files, a fresh store and manager.
    func restart() {
        store = PackStore(root: root)
        http = makeHTTP()
        manager = makeManager()
    }

    func sync(_ poll: Bool = false) async throws -> SyncOutcome {
        try await manager.sync(poll: poll)
    }

    /// A sync that must end in `.done` (XCTest's autoclosures can't await).
    func syncDone(_ poll: Bool = false, file: StaticString = #filePath, line: UInt = #line) async throws {
        let outcome = try await sync(poll)
        XCTAssertEqual(outcome, .done, file: file, line: line)
    }

    /// A model and the packs on it, wanted and installed by a first sync.
    @discardableResult
    func install(_ packs: [FxPack], corners: Data? = nil) async throws -> String {
        let model = server.publishModel("mnv3", modelBytes, corners: corners)
        for pack in packs { server.publish(pack, model: model) }
        manager.addLanguages(Set(packs.map(\.lang)))
        let outcome = try await sync(true)
        XCTAssertEqual(outcome, .done)
        return model
    }

    var installed: InstalledPacks { store.installed }

    func version(_ lang: String) -> Int? { installed.packs[lang]?.meta.version }
}
