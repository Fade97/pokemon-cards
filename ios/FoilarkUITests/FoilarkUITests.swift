// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

final class FoilarkUITests: XCTestCase {
    /// `-picker_done YES` lands in the UserDefaults argument domain: the first-run picker counts as answered.
    @MainActor
    func testShellOpensOnScanAndTheShortcutReturnsThere() {
        let app = XCUIApplication()
        app.launchArguments = ["-picker_done", "YES"]
        app.launch()
        XCTAssertTrue(app.staticTexts["comingSoon"].waitForExistence(timeout: 10))

        let collections = app.tabBars.buttons["Collections"].exists
            ? app.tabBars.buttons["Collections"]
            : app.buttons["sidebar.collections"]
        collections.tap()
        let shortcut = app.buttons["scanShortcut"]
        XCTAssertTrue(shortcut.waitForExistence(timeout: 5))
        shortcut.tap()
        XCTAssertFalse(app.buttons["scanShortcut"].waitForExistence(timeout: 2))
    }

    @MainActor
    func testFirstStartShowsTheLanguagePicker() {
        let app = XCUIApplication()
        app.launchArguments = ["-picker_done", "NO", "-wanted", "()", "-stub_language_pack_installed", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["Not now"].waitForExistence(timeout: 10))
    }
}
