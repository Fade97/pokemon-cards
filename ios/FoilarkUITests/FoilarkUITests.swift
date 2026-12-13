// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

final class FoilarkUITests: XCTestCase {
    @MainActor
    func testHomeShowsWordmarkAndPreviewChip() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["wordmark"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["previewChip"].exists)
    }
}
