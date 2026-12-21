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

/// The shared walk: every tab and the main routes on demo data (`-FoilarkDemo`: sample collection, scripted scanner, no network)
/// and keeps a screenshot of each step: as `XCTAttachment`s in the result bundle, and as PNGs in `FOILARK_SHOTS_DIR`
/// when CI sets it (`TEST_RUNNER_FOILARK_SHOTS_DIR`). On an iPad it runs in landscape, where the sidebar shows.
class FoilarkUIFlowCase: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    /// The walk set -> card -> viewer -> copy sheet is best effort when this is set: whatever is reached is shot and
    /// audited, a step the harness cannot reach (a set card taller than the screen) is logged, not failed.
    var lenientChain = false

    /// Leaves out the set -> card -> viewer -> copy sheet walk. On an iPad at AX5 the app's main thread stays busy for
    /// minutes once XCUITest asks the Collections list to scroll a set (taller than the screen) into view; reported as an
    /// open item in docs/ios/ACCESSIBILITY.md, not hidden by a retry. A swipe by hand scrolls the same list without it.
    var skipSetChain = false

    /// A failed expectation: a test failure, or a log line while `lenientChain` is on.
    @MainActor
    func fail(_ message: String) {
        if lenientChain { print("STEP NOT REACHED: \(message)") } else { XCTFail(message) }
    }

    @MainActor
    func expectStep(_ condition: Bool, _ message: String) {
        if !condition { fail(message) }
    }

    /// Shot names carry this prefix: "" for the light flow, "dark-" for the dark one, "free-" without Pro.
    var prefix = ""


    @MainActor
    func launch(_ arguments: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-FoilarkDemo"] + arguments
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launch()
    }

    @MainActor
    func runFlow() {

        // Scan: the still "camera" and the scripted engine add Charizard ex; the review queue holds the samples.
        openTab("Scan", route: "scan")
        let review = element("scan.review")
        XCTAssertTrue(review.waitForExistence(timeout: 20), "the scan tray's review button")
        _ = app.staticTexts["Charizard ex"].waitForExistence(timeout: 10)
        shot("01-scan")

        // At the accessibility sizes the tray scrolls under the camera: bring the button up first.
        if tap(scrollTo(review)) {
            XCTAssertTrue(app.staticTexts["Review"].firstMatch.waitForExistence(timeout: 10), "the review screen")
            pause(1.5)
            shot("02-review")
            goBack()
        }

        // Collections → set → card → viewer → copy sheet.
        openTab("Collections", route: "collections")
        let set = element("collections.set.sv03.5")
        pause(1.5)
        shot("03-collections")

        // The list is lazy: at the accessibility sizes the set is not there until the page is scrolled to it.
        _ = scrollTo(set)
        expectStep(set.waitForExistence(timeout: 15), "the 151 set on Collections")
        pause(1)
        shot("03b-collections-sets")
        if !skipSetChain, tap(set) {
            let slot = element("set.slot.006")
            _ = scrollTo(slot)
            expectStep(slot.waitForExistence(timeout: 10), "slot 006 of 151")
            pause(1)
            shot("04-set")
            if tap(slot) {
                let image = element("card.image")
                expectStep(image.waitForExistence(timeout: 10), "the card detail")
                pause(2)
                shot("05-card")

                if tap(image) {
                    let close = element("viewer.close")
                    expectStep(close.waitForExistence(timeout: 10), "the card viewer")
                    pause(1.5)
                    shot("06-viewer")
                    tap(close)
                    _ = image.waitForExistence(timeout: 5)
                }

                // "Add a copy" is pinned under the card on every width; it opens the same sheet a copy row does.
                let addCopy = app.buttons["Add a copy"].firstMatch
                if tap(addCopy) {
                    let cancel = app.buttons["Cancel"].firstMatch
                    expectStep(cancel.waitForExistence(timeout: 10), "the copy sheet")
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
    var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    @MainActor
    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Pearl's bottom bar on an iPhone (`tab.<route>`), the sidebar on an iPad (`sidebar.<route>`). Not by label: the
    /// header's Scan shortcut carries the same label as the Scan tab.
    @MainActor
    func openTab(_ label: String, route: String) {
        // The bar steps aside while the keyboard is up: put the keyboard away first.
        if app.keyboards.firstMatch.exists {
            for key in ["search", "Search", "return", "Return", "done", "Done"] where app.keyboards.buttons[key].exists {
                app.keyboards.buttons[key].tap()
                break
            }
        }
        for identifier in ["tab.\(route)", "sidebar.\(route)"] {
            let candidate = element(identifier)
            if candidate.waitForExistence(timeout: 3) {
                // A tap on a busy CI simulator is sometimes lost (the destination never changed, twice in 14 runs):
                // the row says it is selected once the destination is shown, so tap again until it does.
                for attempt in 0..<3 {
                    tap(candidate)
                    let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: candidate)
                    if XCTWaiter.wait(for: [selected], timeout: 4) == .completed { return }
                    print("TAB \(route): not selected after tap \(attempt + 1)")
                }
                XCTFail("the \(label) tab did not open")
                return
            }
        }
        XCTFail("no way to open the \(label) tab")
    }

    /// Taps when the element is there; records a failure otherwise.
    @MainActor
    @discardableResult
    func tap(_ element: XCUIElement) -> Bool {
        guard element.waitForExistence(timeout: 5) else {
            fail("missing \(element)")
            return false
        }
        // XCUIElement.tap() scrolls a lazy list to the element first: a set at the accessibility sizes is taller than the
        // screen, and a tap on its own middle (or a guessed point) lands on the tab bar.
        element.tap()
        return true
    }

    /// Swipes up until the element is on screen (at most a few times).
    @MainActor
    func scrollTo(_ element: XCUIElement) -> XCUIElement {
        var tries = 0
        while tries < 14, !isOnScreen(element) {
            app.swipeUp()
            tries += 1
        }
        return element
    }

    /// Inside the window, not just loaded: a scroll view's rows off screen still report as hittable.
    @MainActor
    func isOnScreen(_ element: XCUIElement) -> Bool {
        guard element.exists, element.isHittable else { return false }
        let window = app.windows.firstMatch.frame
        let frame = element.frame
        return !frame.isEmpty && window.insetBy(dx: 0, dy: 60).contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    @MainActor
    func goBack() {
        let back = app.buttons["Back"].firstMatch
        if back.waitForExistence(timeout: 3) {
            back.tap()
        } else {
            app.swipeRight()
        }
    }

    func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// The screen as a person sees it: an iPad screenshot in landscape carries its orientation as a flag, which a PNG
    /// drops, so it is drawn once (drawing applies the flag).
    @MainActor
    func upright(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    @MainActor
    func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        let device = isPad ? "ipad" : "iphone"
        attachment.name = "\(device)-\(prefix)\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["FOILARK_SHOTS_DIR"], !dir.isEmpty {
            let folder = URL(fileURLWithPath: dir, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? upright(screenshot.image).pngData()?.write(to: folder.appendingPathComponent("\(device)-\(prefix)\(name).png"))
        }
        didCapture(name)
    }

    /// Called after every screenshot of the flow, on the screen as it is shown; subclasses audit it.
    @MainActor
    func didCapture(_ name: String) {}
}

/// The demo flow at the default text size, in light, in dark, and Collections without Pro.
final class FoilarkUIFlowTests: FoilarkUIFlowCase {
    @MainActor
    func testDemoFlowThroughEveryScreen() {
        launch()
        runFlow()
    }

    /// The same flow in dark mode (`-FoilarkAppearance dark`), shots named `…-dark-NN-…`.
    @MainActor
    func testDemoFlowDark() {
        prefix = "dark-"
        launch(["-FoilarkAppearance", "dark"])
        runFlow()
    }

    /// Collections as most people see it: no Pro, so no value chart (`-FoilarkDemoFree`).
    @MainActor
    func testDemoCollectionsWithoutPro() {
        prefix = "free-"
        launch(["-FoilarkDemoFree", "-FoilarkAppearance", "light"])
        openTab("Collections", route: "collections")
        let set = element("collections.set.sv03.5")
        XCTAssertTrue(set.waitForExistence(timeout: 15), "the 151 set on Collections")
        pause(1.5)
        shot("03-collections")
        _ = scrollTo(set)
        pause(1)
        shot("03b-collections-sets")
    }
}

/// The same flow at the largest accessibility text size (AX5, `UICTContentSizeCategoryAccessibilityXXXL`) with Apple's
/// accessibility audit (`performAccessibilityAudit`, iOS 17+) after every screen: contrast, hit regions, labels, clipped
/// text, Dynamic Type, traits. Findings go to the log, to a text attachment and to `audit-*.txt` next to the shots
/// (artifact `ui-flow`). The shots (`…-ax5-NN-…`) are what to look at for clipping and overlap.
final class FoilarkUIAccessibilityTests: FoilarkUIFlowCase {
    /// An issue the audit reports that is justified; see `docs/ios/ACCESSIBILITY.md` ("Audit exclusions").
    private struct Exclusion {
        let screens: [String]
        let type: XCUIAccessibilityAuditType
        /// Matched against the issue's description and its element; empty matches every issue of the type.
        let needle: String
        let reason: String
    }

    /// The audit types whose issues not excluded fail the test: missing or unreadable names, wrong traits, controls the
    /// audit cannot find, and hit regions. Contrast, clipped text and Dynamic Type are logged and attached (the findings
    /// are in `audit-*-summary.txt`) but do not fail: the audit measures contrast against whatever is drawn behind
    /// (camera picture, card art, the translucent scan scrim) and reports text of the tab bar and the iPad sidebar that
    /// those owners shrink or cut on purpose; every Pearl pair is held at 4.5:1 or better by `DesignSystemTests` (`PearlContrast`), and
    /// clipping is judged on the `…-ax5-…` screenshots (docs/ios/ACCESSIBILITY.md, "Audit").
    private static let failing: [XCUIAccessibilityAuditType] = [.sufficientElementDescription, .hitRegion, .trait, .elementDetection]

    private static let exclusions: [Exclusion] = [
        Exclusion(
            screens: [], type: .elementDetection, needle: "Potentially inaccessible text",
            reason: "found by the audit's text recognition on the iPad: the wordmark (a named header) and the sidebar's shortened \"Collecti…\" (the app shell's row, one line by design)"
        ),
        Exclusion(
            screens: [], type: .sufficientElementDescription, needle: "Label not human-readable",
            reason: "a bare currency amount; VoiceOver reads it together with the market's name that precedes it"
        ),
    ]

    private var findings: [String] = []

    @MainActor
    func testDemoFlowAtAX5() {
        prefix = "ax5-"
        lenientChain = true
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL", "-FoilarkAppearance", "light"])
        runFlow()
        writeSummary()
    }

    /// Collections without Pro at AX5: the busiest list screen, with the chips and set rows.
    @MainActor
    func testCollectionsWithoutProAtAX5() {
        prefix = "ax5-free-"
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL", "-FoilarkDemoFree", "-FoilarkAppearance", "light"])
        openTab("Collections", route: "collections")
        let set = element("collections.set.sv03.5")
        XCTAssertTrue(set.waitForExistence(timeout: 15), "the 151 set on Collections")
        pause(1.5)
        shot("03-collections")
        _ = scrollTo(set)
        pause(1)
        shot("03b-collections-sets")
        writeSummary()
    }

    @MainActor
    override func didCapture(_ name: String) {
        guard #available(iOS 17.0, *) else { return }
        var lines: [String] = []
        do {
            try app.performAccessibilityAudit(for: .all) { [self] issue in
                let element = issue.element.map { "\($0.elementType.rawValue) “\($0.label)” [\($0.identifier)] \($0.frame)" } ?? "-"
                let line = "\(Self.typeName(issue.auditType)): \(issue.compactDescription) — \(element)"
                if let exclusion = Self.exclusions.first(where: { matches($0, issue: issue, screen: name, element: element) }) {
                    lines.append("EXCLUDED (\(exclusion.reason)) \(line)")
                    return true
                }
                lines.append(line)
                // Informational types are logged; the others fail the test.
                return !Self.failing.contains(issue.auditType)
            }
        } catch {
            lines.append("audit threw: \(error)")
        }
        let device = isPad ? "ipad" : "iphone"
        let title = "\(device)-\(prefix)\(name)"
        let report = lines.isEmpty ? "no issues" : lines.joined(separator: "\n")
        findings.append("== \(title)\n\(report)")
        print("AUDIT \(title)\n\(report)")
    }

    @available(iOS 17.0, *)
    private func matches(_ exclusion: Exclusion, issue: XCUIAccessibilityAuditIssue, screen: String, element: String) -> Bool {
        guard exclusion.type == issue.auditType, exclusion.screens.isEmpty || exclusion.screens.contains(screen) else { return false }
        return exclusion.needle.isEmpty || issue.compactDescription.contains(exclusion.needle) || element.contains(exclusion.needle)
    }

    @available(iOS 17.0, *)
    private static func typeName(_ type: XCUIAccessibilityAuditType) -> String {
        let names: [(XCUIAccessibilityAuditType, String)] = [
            (.contrast, "contrast"), (.elementDetection, "elementDetection"), (.hitRegion, "hitRegion"),
            (.sufficientElementDescription, "sufficientElementDescription"), (.dynamicType, "dynamicType"),
            (.textClipped, "textClipped"), (.trait, "trait"),
        ]
        return names.first { $0.0 == type }?.1 ?? "type\(type.rawValue)"
    }

    @MainActor
    private func writeSummary() {
        let device = isPad ? "ipad" : "iphone"
        let text = findings.joined(separator: "\n\n")
        let attachment = XCTAttachment(string: text)
        attachment.name = "audit-\(device)-\(prefix)summary"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["FOILARK_SHOTS_DIR"], !dir.isEmpty {
            let folder = URL(fileURLWithPath: dir, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? text.write(to: folder.appendingPathComponent("audit-\(device)-\(prefix)summary.txt"), atomically: true, encoding: .utf8)
        }
    }
}

/// How long opening the featured set takes on Collections (task d5b): a tap scrolls the list to the set (taller than
/// the screen at AX5) and opens it. On the iPad at AX5 the app's main thread used to stay busy for minutes there, after
/// the accessibility audit had scrolled the list (a lazy stack re-anchoring its offset on every pass, see
/// docs/ios/ACCESSIBILITY.md); the audit runs first here, as in the AX5 flow.
final class FoilarkUICollectionsTimingTests: FoilarkUIFlowCase {
    /// Well above a normal run on a busy CI simulator (4 to 7 s), far below the old hang.
    private static let budget: TimeInterval = 30

    @MainActor
    private func openFeaturedSet(_ name: String, size: String?, landscape: Bool) {
        app = XCUIApplication()
        var arguments = ["-FoilarkDemo", "-FoilarkAppearance", "light"]
        if let size { arguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launchArguments = arguments
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        app.launch()
        openTab("Collections", route: "collections")
        let set = element("collections.set.sv03.5")
        XCTAssertTrue(set.waitForExistence(timeout: 15), "the 151 set on Collections")
        _ = scrollTo(set)
        if #available(iOS 17.0, *) {
            // The audit scrolls the list itself; the hang followed it.
            try? app.performAccessibilityAudit(for: .all) { _ in true }
        }
        let start = Date()
        set.tap()
        // Any slot of the set screen: on an iPhone at AX5 the grid's first page ends before 006.
        let slot = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'set.slot.'")).firstMatch
        let reached = slot.waitForExistence(timeout: Self.budget)
        let seconds = Date().timeIntervalSince(start)
        print("TIMING \(name): opening the featured set took \(String(format: "%.1f", seconds)) s")
        XCTAssertTrue(reached, "the set detail after \(Int(seconds)) s")
        XCTAssertLessThan(seconds, Self.budget)
        app.terminate()
    }

    @MainActor
    func testFeaturedSetOpensQuicklyAtAX5Landscape() {
        openFeaturedSet("ax5-landscape", size: "UICTContentSizeCategoryAccessibilityXXXL", landscape: true)
    }

    @MainActor
    func testFeaturedSetOpensQuicklyAtAX5Portrait() {
        openFeaturedSet("ax5-portrait", size: "UICTContentSizeCategoryAccessibilityXXXL", landscape: false)
    }

    @MainActor
    func testFeaturedSetOpensQuicklyAtTheDefaultSize() {
        openFeaturedSet("default", size: nil, landscape: true)
    }
}
