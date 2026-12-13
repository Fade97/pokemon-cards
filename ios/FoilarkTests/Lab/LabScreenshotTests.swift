// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import XCTest

@testable import Foilark

/// Renders the Lab in light and dark to PNG files, which the CI job uploads as the `design-gallery` artifact
/// (`$TEST_RUNNER_FOILARK_SHOTS_DIR`, see `Shots`). The Lab has no Android screenshot to compare with: it is a debug
/// screen. `ImageRenderer` draws no scroll views, platform sliders or pickers, so the screen is laid out at its full
/// height with plain stand-ins (`LabScreen.scrollable = false`).
@MainActor
final class LabScreenshotTests: XCTestCase {
    private func makeModel(_ test: XCTestCase) async throws -> LabViewModel {
        let directory = try labTemporaryDirectory(test)
        let model = LabViewModel(
            loader: { FakeLabEngine() },
            photosDirectory: directory.appendingPathComponent("photos"),
            burstsDirectory: directory.appendingPathComponent("bursts"),
            deviceName: "iPhone-test", appVersion: "0.1.0 (1)"
        )
        await model.start()
        try await labEventually("the Metal upgrade did not settle") { !model.metalPending }
        return model
    }

    /// A photo with its identified card: the outline slightly tilted inside the guide.
    private func showPhoto(_ model: LabViewModel) {
        let quad = Quad(Pt(238, 72), Pt(566, 66), Pt(571, 528), Pt(231, 535))
        let result = LabFixtures.result(
            best: LabFixtures.card(name: "Glurak", unseen: false), similarity: 0.87, width: 800, height: 600,
            reading: NumberReading(number: "8", total: "165"), ocrText: "008/165", crop: LabFixtures.image(width: 252, height: 352),
            quad: quad
        )
        model.present(still: LabStillState(
            photo: LabFixtures.image(width: 800, height: 600), result: result, savedTo: nil, error: nil, usedGuide: true
        ))
    }

    private func screen(_ model: LabViewModel) -> some View {
        LabScreen(model: model, controller: nil, pickerItem: .constant(nil), onBack: {}, scrollable: false)
    }

    private func render(_ name: String, model: LabViewModel, scheme: ColorScheme, textSize: DynamicTypeSize = .large) throws {
        try Shots.render(name, scheme: scheme, textSize: textSize) { screen(model) }
    }

    func testPhotoWithItsResult() async throws {
        let model = try await makeModel(self)
        showPhoto(model)
        try render("lab-photo-light", model: model, scheme: .light)
        try render("lab-photo-dark", model: model, scheme: .dark)
    }

    func testPhotoWithDetailsAndSettings() async throws {
        let model = try await makeModel(self)
        showPhoto(model)
        model.detailsExpanded = true
        try render("lab-details-light", model: model, scheme: .light)
        try render("lab-details-dark", model: model, scheme: .dark)
    }

    func testLiveCardWithTheGuide() async throws {
        let model = try await makeModel(self)
        model.mirrorFrames = true
        let buffer = ScanPixelBuffer(value: ScanPixelBuffer.make(width: 640, height: 480)!)
        for _ in 0..<5 { await model.analyze(buffer, area: PixelRect(x: 40, y: 20, width: 560, height: 440)) }
        XCTAssertNotNil(model.live.result)
        try render("lab-live-light", model: model, scheme: .light)
        try render("lab-live-dark", model: model, scheme: .dark)
    }

    func testRealPhotoRunOnTheLargestText() async throws {
        let model = try await makeModel(self)
        showPhoto(model)
        model.detailsExpanded = true
        let report = LabEvalReport(
            meta: LabEvalMeta(
                device: "iPhone16,2", os: "iOS 26", app: "0.1.0 (1)", model: "m", cards: 4_200, backend: "Metal", twoPass: true,
                readNumber: false, folder: "real-photos", photos: 73, createdAt: "2026-12-13T12:00:00Z"
            ),
            configs: ["LEARNED+TWOPASS", "CLASSIC"],
            summary: [
                "LEARNED+TWOPASS": LabEvalSummary(
                    n: 73, evaluated: 73, right: 62, top3: 70, shown: 66, shownWrong: 2, medianDetectMs: 88, medianEmbedMs: 41,
                    medianKnnMs: 6, medianOcrMs: 0, medianTotalMs: 140, secondPassKept: 9, top1Rate: 0.8493, top3Rate: 0.9589
                ),
                "CLASSIC": LabEvalSummary(
                    n: 73, evaluated: 73, right: 55, top3: 66, shown: 60, shownWrong: 3, medianDetectMs: 55, medianEmbedMs: 41,
                    medianKnnMs: 6, medianOcrMs: 0, medianTotalMs: 104, secondPassKept: 0, top1Rate: 0.7534, top3Rate: 0.9041
                ),
            ],
            rows: [], skipped: []
        )
        let directory = try labTemporaryDirectory(self)
        model.present(evalFolder: LabPhotoFolder(url: directory, labels: [], missing: []), state: .finished(report))
        try render("lab-real-photos-light", model: model, scheme: .light)
        try render("lab-real-photos-dark-xxxl", model: model, scheme: .dark, textSize: .accessibility1)
    }
}
