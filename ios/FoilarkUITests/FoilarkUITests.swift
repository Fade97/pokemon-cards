// SPDX-License-Identifier: GPL-3.0-or-later
import UIKit
import XCTest

/// The first-run gate, on the real (empty) app. Its class sorts before the flow's, so this plain launch also warms up
/// a cold simulator before the long flow (a first launch on a busy CI runner can exceed XCUITest's launch timeout).
final class FoilarkUIAFirstRunTests: XCTestCase {
    /// Runs first: a launch that may hit XCUITest's launch timeout on a cold simulator, which is not the app's fault.
    @MainActor
    func testA0WarmUpTheSimulator() {
        let app = XCUIApplication()
        app.launchArguments = ["-FoilarkDemo"]
        let options = XCTExpectedFailure.Options()
        options.isStrict = false
        XCTExpectFailure("a cold simulator may time out on its first launch", options: options)
        app.launch()
        app.terminate()
    }

    @MainActor
    func testFirstStartShowsTheLanguagePicker() {
        let app = XCUIApplication()
        app.launchArguments = ["-picker_done", "NO", "-wanted", "()", "-stub_language_pack_installed", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["Not now"].waitForExistence(timeout: 15))
    }
}

/// Walks every tab and the main routes on demo data (`-FoilarkDemo`: sample collection, scripted scanner, no network)
/// and keeps a screenshot of each step: as `XCTAttachment`s in the result bundle, and as PNGs in `FOILARK_SHOTS_DIR`
/// when CI sets it (`TEST_RUNNER_FOILARK_SHOTS_DIR`). On an iPad it runs in landscape, where the sidebar shows.
final class FoilarkUIFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    @MainActor
    func testDemoFlowThroughEveryScreen() {
        app = XCUIApplication()
        app.launchArguments = ["-FoilarkDemo"]
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launch()

        // Scan: the still "camera" and the scripted engine add Charizard ex; the review queue holds the samples.
        openTab("Scan", route: "scan")
        let review = element("scan.review")
        XCTAssertTrue(review.waitForExistence(timeout: 20), "the scan tray's review button")
        _ = app.staticTexts["Charizard ex"].waitForExistence(timeout: 10)
        shot("01-scan")

        if tap(review) {
            XCTAssertTrue(app.staticTexts["Review"].firstMatch.waitForExistence(timeout: 10), "the review screen")
            pause(1.5)
            shot("02-review")
            goBack()
        }

        // Collections → set → card → viewer → copy sheet.
        openTab("Collections", route: "collections")
        let set = element("collections.set.sv03.5")
        XCTAssertTrue(set.waitForExistence(timeout: 15), "the 151 set on Collections")
        pause(1.5)
        shot("03-collections")

        if tap(scrollTo(set)) {
            let slot = element("set.slot.006")
            XCTAssertTrue(slot.waitForExistence(timeout: 10), "slot 006 of 151")
            pause(1)
            shot("04-set")
            if tap(scrollTo(slot)) {
                let image = element("card.image")
                XCTAssertTrue(image.waitForExistence(timeout: 10), "the card detail")
                pause(2)
                shot("05-card")

                if tap(image) {
                    let close = element("viewer.close")
                    XCTAssertTrue(close.waitForExistence(timeout: 10), "the card viewer")
                    pause(1.5)
                    shot("06-viewer")
                    tap(close)
                    _ = image.waitForExistence(timeout: 5)
                }

                // "Add a copy" is pinned under the card on every width; it opens the same sheet a copy row does.
                let addCopy = app.buttons["Add a copy"].firstMatch
                if tap(addCopy) {
                    let cancel = app.buttons["Cancel"].firstMatch
                    XCTAssertTrue(cancel.waitForExistence(timeout: 10), "the copy sheet")
                    pause(1)
                    shot("07-copy-sheet")
                    tap(cancel)
                }
            }
        }

        // Search, with a query.
        openTab("Search", route: "search")
        let field = app.textFields.firstMatch
        if field.waitForExistence(timeout: 10) {
            field.tap()
            field.typeText("Pikachu\n")
            pause(2)
        } else {
            XCTFail("the search field")
        }
        shot("08-search")

        // Settings → languages → licenses. The keyboard goes first, so it can't take the tap meant for the tab.
        let searchKey = app.keyboards.buttons["search"].firstMatch
        if searchKey.exists { searchKey.tap() }
        openTab("Settings", route: "settings")
        let languages = element("settings.languages")
        XCTAssertTrue(languages.waitForExistence(timeout: 10), "Settings")
        pause(1)
        shot("09-settings")
        if tap(scrollTo(languages)) {
            XCTAssertTrue(element("languages").waitForExistence(timeout: 10), "the languages screen")
            pause(1.5)
            shot("10-languages")
            goBack()
        }
        let licenses = element("settings.licenses")
        if tap(scrollTo(licenses)) {
            pause(1.5)
            shot("11-licenses")
            goBack()
        }
    }

    // MARK: Helpers

    @MainActor
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    @MainActor
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The tab bar on an iPhone, the sidebar on an iPad.
    @MainActor
    private func openTab(_ label: String, route: String) {
        let tab = app.tabBars.buttons[label]
        if tab.waitForExistence(timeout: 3) {
            tab.tap()
            return
        }
        // The sidebar row is a cell or a button; its identifier may sit on the row's icon, which is not hittable on
        // its own, so `tap` falls back to a coordinate tap on it.
        let candidates = [app.cells.containing(NSPredicate(format: "label == %@", label)).firstMatch, element("sidebar.\(route)"),
                          app.buttons[label].firstMatch]
        for candidate in candidates where candidate.exists {
            tap(candidate)
            return
        }
        XCTFail("no way to open the \(label) tab")
    }

    /// Taps when the element is there; records a failure otherwise.
    @MainActor
    @discardableResult
    private func tap(_ element: XCUIElement) -> Bool {
        guard element.waitForExistence(timeout: 5) else {
            XCTFail("missing \(element)")
            return false
        }
        if element.isHittable {
            element.tap()
        } else {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        return true
    }

    /// Swipes up until the element is on screen (at most a few times).
    @MainActor
    private func scrollTo(_ element: XCUIElement) -> XCUIElement {
        var tries = 0
        while tries < 8, !isOnScreen(element) {
            app.swipeUp()
            tries += 1
        }
        return element
    }

    /// Inside the window, not just loaded: a scroll view's rows off screen still report as hittable.
    @MainActor
    private func isOnScreen(_ element: XCUIElement) -> Bool {
        guard element.exists, element.isHittable else { return false }
        let window = app.windows.firstMatch.frame
        let frame = element.frame
        return !frame.isEmpty && window.insetBy(dx: 0, dy: 60).contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    @MainActor
    private func goBack() {
        let back = app.buttons["Back"].firstMatch
        if back.waitForExistence(timeout: 3) {
            back.tap()
        } else {
            app.swipeRight()
        }
    }

    private func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// The screen as a person sees it: XCUIScreen gives an iPad in landscape in the portrait buffer's orientation.
    @MainActor
    private func upright(_ image: UIImage) -> UIImage {
        guard isPad, image.size.height > image.size.width else { return image }
        let size = CGSize(width: image.size.height, height: image.size.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            // Landscape left: the screen's top is the buffer's right edge, so turn a quarter counter-clockwise.
            context.cgContext.translateBy(x: 0, y: size.height)
            context.cgContext.rotate(by: -.pi / 2)
            image.draw(at: .zero)
        }
    }

    @MainActor
    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        let device = isPad ? "ipad" : "iphone"
        attachment.name = "\(device)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["FOILARK_SHOTS_DIR"], !dir.isEmpty {
            let folder = URL(fileURLWithPath: dir, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? upright(screenshot.image).pngData()?.write(to: folder.appendingPathComponent("\(device)-\(name).png"))
        }
    }
}
