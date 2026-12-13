// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import FoilarkCore
import UIKit
import XCTest

@testable import Foilark

/// The tilt light's math (#167, ADR 0015): which finish gets which light, and how the tilt moves it. Ported from
/// Android `FoilLightTest` and the foil cases of `CardDetailImagesTest`.
final class FoilLightTests: XCTestCase {
    private let card = CGSize(width: 600, height: 838)

    private func assertTilt(_ expected: Tilt, _ actual: Tilt, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(expected.x, actual.x, accuracy: 0.0001, "x", file: file, line: line)
        XCTAssertEqual(expected.y, actual.y, accuracy: 0.0001, "y", file: file, line: line)
    }

    func testHoloWinsOverReverseHoloNormalAndOtherGetNoLight() {
        XCTAssertEqual(FoilFinish.of([Finish.normal, .reverseHolo, .holo]), .holo)
        XCTAssertEqual(FoilFinish.of([Finish.normal, .reverseHolo]), .reverseHolo)
        XCTAssertNil(FoilFinish.of([Finish.normal, .other]))
        XCTAssertNil(FoilFinish.of([Finish]()))
    }

    func testTurningThePhoneTiltsTheLightByTheAngleTurned() {
        // A quarter of full tilt: 0.125 rad over 0.05 s, around the device's y axis (right edge away).
        let turned = FoilLight.step(.rest, rateX: 0, rateY: 2.5, quarterTurns: 0, dtSeconds: 0.05)
        assertTilt(Tilt(x: 0.25, y: 0), turned)

        // Around the x axis (top edge towards the viewer) moves it down.
        let pitched = FoilLight.step(.rest, rateX: 2.5, rateY: 0, quarterTurns: 0, dtSeconds: 0.05)
        assertTilt(Tilt(x: 0, y: 0.25), pitched)
    }

    func testAHeldTiltEasesBackToRest() {
        let held = FoilLight.step(Tilt(x: 0.8, y: -0.4), rateX: 0, rateY: 0, quarterTurns: 0, dtSeconds: 0.1)
        let decay = exp(-0.1 / FoilLight.settleSeconds)
        assertTilt(Tilt(x: 0.8 * decay, y: -0.4 * decay), held)

        // Six seconds of holding still: the light is back at rest.
        var tilt = Tilt(x: 1, y: 1)
        for _ in 0..<600 { tilt = FoilLight.step(tilt, rateX: 0, rateY: 0, quarterTurns: 0, dtSeconds: 0.01) }
        XCTAssertLessThan(tilt.amount, 0.02)
    }

    func testTiltStopsAtFullOnEachAxis() {
        let far = FoilLight.step(Tilt(x: 0.9, y: -0.9), rateX: -50, rateY: 50, quarterTurns: 0, dtSeconds: 0.1)
        assertTilt(Tilt(x: 1, y: -1), far)
    }

    func testAGapBetweenSamplesNeverMakesTheLightJump() {
        // Back from the background: 3 s since the last sample count as maxStepSeconds.
        let resumed = FoilLight.step(.rest, rateX: 0, rateY: 1, quarterTurns: 0, dtSeconds: 3)
        assertTilt(Tilt(x: FoilLight.maxStepSeconds / FoilLight.maxTiltRadians, y: 0), resumed)

        // A clock going backwards does nothing.
        assertTilt(Tilt(x: 0.5, y: 0.5), FoilLight.step(Tilt(x: 0.5, y: 0.5), rateX: 3, rateY: 3, quarterTurns: 0, dtSeconds: -0.02))
    }

    func testATurnedScreenMapsTheDeviceAxesToTheScreen() {
        func turned(_ rateX: CGFloat, _ rateY: CGFloat, _ quarterTurns: Int) -> Tilt {
            FoilLight.step(.rest, rateX: rateX, rateY: rateY, quarterTurns: quarterTurns, dtSeconds: 0.05)
        }
        // 2.5 rad/s for 0.05 s is a quarter of full tilt.
        // Landscape, top to the left: screen right is the device's -y, screen up its +x.
        assertTilt(Tilt(x: 0.25, y: 0), turned(2.5, 0, 1))
        assertTilt(Tilt(x: 0, y: -0.25), turned(0, 2.5, 1))
        // Upside down: both axes flip.
        assertTilt(Tilt(x: -0.25, y: 0), turned(0, 2.5, 2))
        assertTilt(Tilt(x: 0, y: -0.25), turned(2.5, 0, 2))
        // Landscape, top to the right: screen right is the device's +y, screen up its -x.
        assertTilt(Tilt(x: -0.25, y: 0), turned(2.5, 0, 3))
        assertTilt(Tilt(x: 0, y: 0.25), turned(0, 2.5, 3))
        // Negative or large turn counts wrap like Math.floorMod.
        assertTilt(turned(2.5, 0, 3), turned(2.5, 0, -1))
        assertTilt(turned(2.5, 0, 1), turned(2.5, 0, 5))
    }

    func testInterfaceOrientationsMapToAndroidDisplayRotations() {
        XCTAssertEqual(FoilTiltState.quarterTurns(.portrait), 0)
        XCTAssertEqual(FoilTiltState.quarterTurns(.landscapeRight), 1)
        XCTAssertEqual(FoilTiltState.quarterTurns(.portraitUpsideDown), 2)
        XCTAssertEqual(FoilTiltState.quarterTurns(.landscapeLeft), 3)
        XCTAssertEqual(FoilTiltState.quarterTurns(.unknown), 0)
    }

    func testTheTouchFallbackTiltsTowardsTheFinger() {
        assertTilt(.rest, FoilLight.fromTouch(CGPoint(x: 300, y: 419), size: card))
        assertTilt(Tilt(x: 1, y: -1), FoilLight.fromTouch(CGPoint(x: 600, y: 0), size: card))
        assertTilt(Tilt(x: -0.5, y: 0.5), FoilLight.fromTouch(CGPoint(x: 150, y: 628.5), size: card))
        // Dragged past the card's edge: still full tilt, no further.
        assertTilt(Tilt(x: -1, y: 1), FoilLight.fromTouch(CGPoint(x: -200, y: 2000), size: card))
        assertTilt(.rest, FoilLight.fromTouch(CGPoint(x: 10, y: 10), size: .zero))
    }

    func testAtRestTheBandCrossesTheMiddleOfTheCard() {
        let band = FoilLight.band(.rest, size: card, finish: .holo)
        XCTAssertEqual((band.start.x + band.end.x) / 2, 300, accuracy: 0.01)
        XCTAssertEqual((band.start.y + band.end.y) / 2, 419, accuracy: 0.01)
        // The holo band is 55 % of the diagonal wide.
        XCTAssertEqual(band.end.x - band.start.x, 0.55 * 600, accuracy: 0.01)
    }

    func testTheReverseHoloBandIsNarrower() {
        let holo = FoilLight.band(.rest, size: card, finish: .holo)
        let reverse = FoilLight.band(.rest, size: card, finish: .reverseHolo)
        XCTAssertLessThan(reverse.end.x - reverse.start.x, holo.end.x - holo.start.x)
    }

    func testFullTiltSweepsTheBandOffTheCardAndTheGlareTheOtherWay() {
        let right = FoilLight.band(Tilt(x: 1, y: 0), size: card, finish: .holo)
        let left = FoilLight.band(Tilt(x: -1, y: 0), size: card, finish: .holo)
        // The band's centre is past the far corner at full tilt one way and before the near corner the other way.
        XCTAssertGreaterThan((right.start.x + right.end.x) / 2, 600)
        XCTAssertLessThan((left.start.x + left.end.x) / 2, 0)

        let glare = FoilLight.glareCentre(Tilt(x: 1, y: 0), size: card)
        XCTAssertLessThan(glare.x, 300)
        XCTAssertEqual(glare.y, 419, accuracy: 0.01)
        XCTAssertEqual(FoilLight.glareCentre(.rest, size: card), CGPoint(x: 300, y: 419))
    }

    func testTheLightIsFaintAtRestAndStrongestAtFullTilt() {
        XCTAssertEqual(FoilLight.alpha(.rest, finish: .holo), FoilFinish.holo.restAlpha, accuracy: 0.0001)
        XCTAssertEqual(FoilLight.alpha(Tilt(x: 1, y: 0), finish: .holo), FoilFinish.holo.peakAlpha, accuracy: 0.0001)
        XCTAssertEqual(FoilLight.alpha(Tilt(x: -1, y: 1), finish: .holo), FoilFinish.holo.peakAlpha, accuracy: 0.0001)
        let half = FoilLight.alpha(Tilt(x: 0, y: 0.5), finish: .reverseHolo)
        XCTAssertEqual(half, (FoilFinish.reverseHolo.restAlpha + FoilFinish.reverseHolo.peakAlpha) / 2, accuracy: 0.0001)
        XCTAssertLessThan(FoilLight.alpha(Tilt(x: 1, y: 0), finish: .reverseHolo), FoilLight.alpha(Tilt(x: 1, y: 0), finish: .holo))
    }

    func testTheFinishesKeepAndroidsStrengthsAndWidths() {
        XCTAssertEqual(FoilFinish.holo.bandWidth, 0.55)
        XCTAssertEqual(FoilFinish.holo.restAlpha, 0.3)
        XCTAssertEqual(FoilFinish.holo.peakAlpha, 0.75)
        XCTAssertEqual(FoilFinish.reverseHolo.bandWidth, 0.32)
        XCTAssertEqual(FoilFinish.reverseHolo.restAlpha, 0.18)
        XCTAssertEqual(FoilFinish.reverseHolo.peakAlpha, 0.5)
    }

    func testReduceMotionOrLowPowerKeepTheLightStill() {
        XCTAssertTrue(FoilLight.motionAllowed(reduceMotion: false, lowPower: false))
        XCTAssertFalse(FoilLight.motionAllowed(reduceMotion: true, lowPower: false))
        XCTAssertFalse(FoilLight.motionAllowed(reduceMotion: false, lowPower: true))
    }

    // MARK: Which prints get the light (CardDetailImagesTest)

    private func copy(_ uuid: String, language: String = "en", finish: Finish = .normal) -> CopyWithCard {
        CopyWithCard(
            copy: OwnedCopyEntity(uuid: uuid, cardId: "sv03.5-025", cardLanguage: language, finish: finish, createdAt: .epoch),
            card: CardEntity(id: "sv03.5-025", setId: "sv03.5", localId: "025", name: "Pikachu", language: language),
            set: CardSetEntity(id: "sv03.5", name: "151", series: "SV", language: "en", printedTotal: 165, region: .international)
        )
    }

    private func officialFoil(_ copies: CopyWithCard...) -> FoilFinish? {
        FoilFinish.official(cardId: "sv03.5-025", language: "en", copies: copies)
    }

    func testTheOfficialArtGetsTheTiltLightOnlyForAPrintOwnedAsHoloOrReverseHolo() {
        XCTAssertNil(officialFoil())
        XCTAssertNil(officialFoil(copy("a"), copy("b", finish: .other)))
        XCTAssertEqual(officialFoil(copy("a"), copy("b", finish: .reverseHolo)), .reverseHolo)
        // Holo wins when both are owned.
        XCTAssertEqual(officialFoil(copy("a", finish: .reverseHolo), copy("b", finish: .holo)), .holo)
    }

    func testAHoloCopyInAnotherLanguageDoesNotLightTheShownPrint() {
        XCTAssertNil(officialFoil(copy("de1", language: "de", finish: .holo)))
    }

    func testTheLightNeverGoesOnAnOwnPhoto() {
        let photo = CardViewerPage(
            source: .ownPhoto(copyUuid: "a"), label: "Your photo", description: "Your photo of Pikachu", ownPhoto: true, foil: .holo
        )
        XCTAssertNil(photo.foil)
        XCTAssertEqual(photo.key, "photo:a")
        let art = CardViewerPage(source: .cdn(URL(string: "https://assets.tcgdex.net/en/sv/sv03.5/025/high.webp")!), label: "Card", description: "Card", foil: .holo)
        XCTAssertEqual(art.foil, .holo)
    }

    func testTheBarSaysWhichLightIsSimulated() {
        XCTAssertEqual(CardViewerLabels.foilNote(.holo), "Simulated holo light")
        XCTAssertEqual(CardViewerLabels.foilNote(.reverseHolo), "Simulated reverse holo light")
        XCTAssertEqual(CardViewerLabels.position(2, of: 3), "2 of 3")
        XCTAssertNotEqual(CardViewerLabels.failed(ownPhoto: true), CardViewerLabels.failed(ownPhoto: false))
    }
}
