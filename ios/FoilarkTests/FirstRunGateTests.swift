// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@testable import Foilark

private final class FakePacks: PacksService {
    let hasInstalledPacks: Bool
    init(installed: Bool) { hasInstalledPacks = installed }
}

@MainActor
final class FirstRunGateTests: XCTestCase {
    /// `!pickerDone && wanted.isEmpty() && installed.isEmpty` (`CardIndexApp.kt`, #39).
    func testPickerOnlyBeforeAnyLanguageChoice() {
        XCTAssertTrue(FirstRunGate.needsLanguagePicker(pickerDone: false, wanted: [], anyPackInstalled: false))
        XCTAssertFalse(FirstRunGate.needsLanguagePicker(pickerDone: true, wanted: [], anyPackInstalled: false))
        XCTAssertFalse(FirstRunGate.needsLanguagePicker(pickerDone: false, wanted: ["en"], anyPackInstalled: false))
        XCTAssertFalse(FirstRunGate.needsLanguagePicker(pickerDone: false, wanted: [], anyPackInstalled: true))
    }

    func testFirstStartOpensThePicker() {
        XCTAssertTrue(AppContainer(defaults: freshDefaults()).isPickingLanguages)
    }

    func testAnsweredPickerOpensTheTabs() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: "picker_done")
        XCTAssertFalse(AppContainer(defaults: defaults).isPickingLanguages)
    }

    /// Languages wanted but not downloaded yet (e.g. after a restore): no picker, the packs come again.
    func testWantedLanguagesSkipThePicker() {
        let defaults = freshDefaults()
        defaults.set(["de"], forKey: "wanted")
        XCTAssertFalse(AppContainer(defaults: defaults).isPickingLanguages)
    }

    func testInstalledPackSkipsThePicker() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: "stub_language_pack_installed")
        XCTAssertFalse(AppContainer(defaults: defaults).isPickingLanguages)
        XCTAssertFalse(AppContainer(defaults: freshDefaults(), packs: FakePacks(installed: true)).isPickingLanguages)
    }

    /// Once the packs service is there, it decides, not the stub flag.
    func testPacksServiceWinsOverTheStubFlag() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: "stub_language_pack_installed")
        XCTAssertTrue(AppContainer(defaults: defaults, packs: FakePacks(installed: false)).isPickingLanguages)
    }

    /// "Not now" answers the picker for good.
    func testFinishingThePickerIsRemembered() {
        let defaults = freshDefaults()
        let container = AppContainer(defaults: defaults)
        container.finishLanguagePicker()
        XCTAssertFalse(container.isPickingLanguages)
        XCTAssertTrue(defaults.bool(forKey: "picker_done"))
        XCTAssertFalse(AppContainer(defaults: defaults).isPickingLanguages)
    }

    /// Asked once per start: picking languages later (Settings) does not bring the gate back within a session.
    func testGateIsDecidedOnceAtStart() {
        let defaults = freshDefaults()
        let container = AppContainer(defaults: defaults)
        container.packPreferences.wanted = ["en"]
        XCTAssertTrue(container.isPickingLanguages)
    }
}
