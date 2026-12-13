// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore
import XCTest

@testable import Foilark

/// The first-run gate reads the real installed state; the stub flag is only a debug override without a packs service.
@MainActor
final class PackFirstRunTests: PackTestCase {
    private func freshDefaults() -> UserDefaults {
        let name = "foilark.firstrun.test.\(UUID().uuidString)"
        let created = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return created
    }

    func testAnEmptyPackServiceOpensThePicker() {
        let container = AppContainer(defaults: freshDefaults(), packs: manager)
        XCTAssertTrue(container.isPickingLanguages)
        XCTAssertNotNil(container.packManager)
    }

    func testAnInstalledPackSkipsThePicker() async throws {
        try await install([en1])
        XCTAssertFalse(AppContainer(defaults: freshDefaults(), packs: manager).isPickingLanguages)
        // After a restart the files decide, not any flag.
        restart()
        XCTAssertFalse(AppContainer(defaults: freshDefaults(), packs: manager).isPickingLanguages)
    }

    func testRemovingTheLastPackBringsTheGateBackOnlyBeforeTheChoiceWasMade() async throws {
        try await install([en1])
        try await manager.removeLanguage("en")
        // The wish is gone and the pack too, but the picker was never answered: the gate opens again.
        XCTAssertTrue(AppContainer(defaults: freshDefaults(), packs: manager).isPickingLanguages)
        let answered = freshDefaults()
        answered.set(true, forKey: "picker_done")
        XCTAssertFalse(AppContainer(defaults: answered, packs: manager).isPickingLanguages)
    }

    func testWantedButNotInstalledSkipsThePicker() {
        let defaults = freshDefaults()
        defaults.set(["de"], forKey: "wanted")
        XCTAssertFalse(AppContainer(defaults: defaults, packs: manager).isPickingLanguages)
    }

    /// The packs service wins over the stub flag, in both directions.
    func testTheStubFlagNeverOverridesARealService() async throws {
        let defaults = freshDefaults()
        defaults.set(true, forKey: "stub_language_pack_installed")
        XCTAssertTrue(AppContainer(defaults: defaults, packs: manager).isPickingLanguages)
        try await install([en1])
        XCTAssertFalse(AppContainer(defaults: freshDefaults(), packs: manager).isPickingLanguages)
    }

    func testTheStubFlagIsADebugOverrideWithoutAService() {
        #if DEBUG
        XCTAssertTrue(FirstRunGate.anyPackInstalled(packs: nil, stub: true))
        #else
        XCTAssertFalse(FirstRunGate.anyPackInstalled(packs: nil, stub: true))
        #endif
        XCTAssertFalse(FirstRunGate.anyPackInstalled(packs: nil, stub: false))
        XCTAssertFalse(FirstRunGate.anyPackInstalled(packs: manager, stub: true))
    }

    func testThePickerAnswerGoesThroughThePackManager() {
        XCTAssertFalse(manager.pickerDone)
        manager.pickerDone = true
        XCTAssertTrue(manager.pickerDone)
        XCTAssertTrue(defaults.bool(forKey: "picker_done"))
    }

    func testTheMobileDataSwitchIsStoredEvenWithoutAScheduler() async {
        let defaults = freshDefaults()
        let container = AppContainer(defaults: defaults, packs: manager)
        XCTAssertFalse(container.settings.packsOnMobileData)
        await container.setPacksOnMobileData(true)
        XCTAssertTrue(container.settings.packsOnMobileData)
        XCTAssertTrue(defaults.bool(forKey: "packs_on_mobile_data"))
    }
}

/// The importer rules shared with the card catalog database (`PackCatalogImporter.kt`).
final class PackCatalogImportRulesTests: XCTestCase {
    private func set(_ id: String, abbreviation: String? = nil, official: Int? = nil, total: Int? = nil) throws -> PackSet {
        var fields: [String: Any] = ["id": id, "name": "Set \(id)"]
        if let abbreviation { fields["abbreviation"] = abbreviation }
        if let official { fields["official"] = official }
        if let total { fields["total"] = total }
        return try JSONDecoder().decode(PackSet.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    /// #241: set codes reach the catalog; Japanese-set languages use the set id.
    func testSetCodes() throws {
        XCTAssertEqual(PackCatalogImportRules.setCode(for: try set("sv1", abbreviation: " SVI "), lang: "en"), "SVI")
        XCTAssertNil(PackCatalogImportRules.setCode(for: try set("sv2"), lang: "en"))
        XCTAssertNil(PackCatalogImportRules.setCode(for: try set("sv2", abbreviation: "  "), lang: "de"))
        XCTAssertEqual(PackCatalogImportRules.setCode(for: try set("SV2a"), lang: "ja"), "SV2a")
        XCTAssertEqual(PackCatalogImportRules.setCode(for: try set("M6a"), lang: "ko"), "M6a")
        XCTAssertEqual(PackCatalogImportRules.setCode(for: try set("SV2a"), lang: "zh-tw"), "SV2a")
    }

    func testSetNamesFollowThePreferredLanguage() {
        let preferred = ["de", "en"]
        // A row from a scan or a backup (empty series) is always replaced; so is a missing one.
        XCTAssertTrue(PackCatalogImportRules.shouldReplaceSet(existingSeries: nil, existingLanguage: nil, newLanguage: "en", preferred: preferred))
        XCTAssertTrue(PackCatalogImportRules.shouldReplaceSet(existingSeries: "", existingLanguage: "de", newLanguage: "en", preferred: preferred))
        // German comes first in the preference: it takes the name from English, English doesn't take it back.
        XCTAssertTrue(PackCatalogImportRules.shouldReplaceSet(existingSeries: "SV", existingLanguage: "en", newLanguage: "de", preferred: preferred))
        XCTAssertFalse(PackCatalogImportRules.shouldReplaceSet(existingSeries: "SV", existingLanguage: "de", newLanguage: "en", preferred: preferred))
        // The same language updates its own rows; a language that isn't preferred never replaces one that is.
        XCTAssertTrue(PackCatalogImportRules.shouldReplaceSet(existingSeries: "SV", existingLanguage: "fr", newLanguage: "fr", preferred: preferred))
        XCTAssertFalse(PackCatalogImportRules.shouldReplaceSet(existingSeries: "SV", existingLanguage: "en", newLanguage: "fr", preferred: preferred))
    }

    func testPrintedTotalAndRegion() throws {
        XCTAssertEqual(PackCatalogImportRules.printedTotal(of: try set("a", official: 165, total: 207)), 165)
        XCTAssertEqual(PackCatalogImportRules.printedTotal(of: try set("a", total: 207)), 207)
        XCTAssertEqual(PackCatalogImportRules.printedTotal(of: try set("a")), 0)
        XCTAssertTrue(PackCatalogImportRules.isJapaneseRegion(lang: "ja"))
        XCTAssertFalse(PackCatalogImportRules.isJapaneseRegion(lang: "ko"))
    }
}
