// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// When the Scan screen's camera runs, and that its session outlives the view (review d5b).
@MainActor
final class ScanCaptureTests: XCTestCase {
    private func wants(
        _ engine: ScanEngineState, permission: CameraPermissionState = .authorized, onScreen: Bool = true
    ) -> Bool {
        ScanCaptureGate.wantsCapture(onScreen: onScreen, engine: engine, permission: permission)
    }

    func testCaptureRunsOnlyWhileThePictureShowsAndRecognitionCanUseIt() {
        XCTAssertTrue(wants(.ready(cards: 10, backend: .cpu)))
        // The picture shows while the engine loads; the frames wait for it in the pipeline.
        XCTAssertTrue(wants(.loading))
        // The pack wait, no languages and a failed model show a message instead of the picture.
        XCTAssertFalse(wants(.noLanguages(broken: [])))
        XCTAssertFalse(wants(.failed(message: "model damaged")))
        // Another tab or destination, or a screen pushed over Scan.
        XCTAssertFalse(wants(.ready(cards: 10, backend: .cpu), onScreen: false))
        // The permission message instead of the picture.
        XCTAssertFalse(wants(.ready(cards: 10, backend: .cpu), permission: .notDetermined))
        XCTAssertFalse(wants(.ready(cards: 10, backend: .cpu), permission: .denied))
    }

    func testTheSessionSurvivesItsViewAndIsNewForNewServices() {
        let keeper = ScanSessionKeeper()
        let settings = AppSettingsStore(defaults: UserDefaults(suiteName: "ScanCaptureTests.\(UUID())")!)
        var made = 0
        let make = {
            made += 1
            return ScanSession(model: ScanViewModel(services: .none, settings: settings, packs: nil))
        }
        let first = keeper.session(for: "services-a", make: make)
        // The iPad's detail is rebuilt on every destination change: the same services find the same session.
        let again = keeper.session(for: "services-a", make: make)
        XCTAssertTrue(first === again)
        XCTAssertEqual(first.model.sessionId, again.model.sessionId)
        XCTAssertEqual(1, made)
        let other = keeper.session(for: "services-b", make: make)
        XCTAssertFalse(first === other)
        XCTAssertEqual(2, made)
    }
}
