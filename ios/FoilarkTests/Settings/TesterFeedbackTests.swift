// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@testable import Foilark

/// Port of `TesterFeedbackTest.kt`. The template-has-every-field test reads a repository file the simulator cannot see;
/// the id the app fills in for the OS is checked against the Android one instead.
final class TesterFeedbackTests: XCTestCase {
    func testURLOpensTheFormWithTheFieldsFilledIn() {
        let url = TesterFeedback.url(appVersion: "0.1.0 (1)", device: "Apple iPhone17,1", os: "26.1")
        XCTAssertEqual(
            url,
            "https://github.com/Fade97/pokemon-cards/issues/new?template=tester-feedback.yml"
                + "&app-version=0.1.0%20%281%29&device=Apple%20iPhone17%2C1&android=26.1"
        )
    }

    func testURLEscapesCharactersThatWouldEndTheParameter() {
        let url = TesterFeedback.url(appVersion: "1&x=2", device: "a+b", os: "ü")
        XCTAssertTrue(url.hasSuffix("&app-version=1%26x%3D2&device=a%2Bb&android=%C3%BC"), url)
    }

    /// Android's own case, to show the encoding is the same.
    func testURLEncodesLikeJavasURLEncoderWithPercent20() {
        let url = TesterFeedback.url(appVersion: "0.1.0 (1)", device: "samsung SM-S938B", os: "16 (API 36)")
        XCTAssertEqual(
            url,
            "https://github.com/Fade97/pokemon-cards/issues/new?template=tester-feedback.yml"
                + "&app-version=0.1.0%20%281%29&device=samsung%20SM-S938B&android=16%20%28API%2036%29"
        )
    }

    func testMailtoFillsInSubjectAndDetails() {
        let mail = TesterFeedback.mailto(appName: "Foilark", appVersion: "0.1.0 (1)", device: "Apple iPhone17,1", os: "26.1")
        XCTAssertTrue(mail.hasPrefix("mailto:\(TesterFeedback.email)?subject=Foilark%20feedback&body="), mail)
        XCTAssertTrue(mail.contains("App%20version%3A%200.1.0%20%281%29%0APhone%3A%20Apple%20iPhone17%2C1"), mail)
        XCTAssertTrue(mail.hasSuffix("%0AiOS%3A%2026.1%0A"), mail)
    }

    func testDeviceDoesNotRepeatTheMaker() {
        XCTAssertEqual(TesterFeedback.device(manufacturer: "samsung", model: "SM-S938B"), "samsung SM-S938B")
        XCTAssertEqual(TesterFeedback.device(manufacturer: "Google", model: "Google Pixel 9"), "Google Pixel 9")
        XCTAssertEqual(TesterFeedback.device(manufacturer: "", model: "sdk_gphone64_x86_64"), "sdk_gphone64_x86_64")
        XCTAssertEqual(TesterFeedback.device(manufacturer: "Apple", model: "iPhone17,1"), "Apple iPhone17,1")
    }

    /// The template's field ids, `app-version`, `device` and `android` (`.github/ISSUE_TEMPLATE/tester-feedback.yml`).
    func testTheParametersNameTheTemplatesFields() {
        let url = TesterFeedback.url(appVersion: "1", device: "d", os: "o")
        for id in ["app-version", "device", TesterFeedback.osField] {
            XCTAssertTrue(url.contains("&\(id)="), id)
        }
        XCTAssertTrue(url.contains("template=\(TesterFeedback.template)"))
    }

    func testNoPersonalDataIsSent() {
        let url = TesterFeedback.url(appVersion: "1", device: "d", os: "o")
        let names = (URLComponents(string: url)?.queryItems ?? []).map(\.name)
        XCTAssertEqual(names, ["template", "app-version", "device", "android"])
    }

    func testAppInfoReadsTheRunningApp() {
        let info = AppInfo.current
        XCTAssertFalse(info.version.isEmpty)
        XCTAssertTrue(info.device.hasPrefix("Apple "), info.device)
        XCTAssertFalse(info.os.isEmpty)
        XCTAssertEqual(AppInfo(version: "0.1.0", build: 12, device: "d", os: "26.1").versionAndBuild, "0.1.0 (12)")
    }
}
