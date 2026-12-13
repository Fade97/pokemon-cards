// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@testable import Foilark

/// Port of the parsing test of `OpenSourceLicensesTest.kt`, plus the bundled source and the preview list the screen is
/// shown with. The generated list itself is checked by the task that writes it.
final class LicenseListTests: XCTestCase {
    func testParsesSortsAndKeepsLinksForLicensesWithoutText() throws {
        let json = """
            {
              "libraries": [
                {"uniqueId": "com.example:zeta", "artifactVersion": "2.0", "name": "zeta", "licenses": ["Apache-2.0"]},
                {"uniqueId": "com.example:alpha", "artifactVersion": "1.0", "name": "Alpha",
                 "website": "https://example.com", "licenses": ["custom"]},
                {"uniqueId": "com.example:nameless", "name": "", "licenses": []}
              ],
              "licenses": {
                "Apache-2.0": {"name": "Apache License 2.0", "url": "https://spdx.org/licenses/Apache-2.0.html",
                               "content": "Apache text", "hash": "Apache-2.0"},
                "custom": {"name": "Example Terms", "url": "https://example.com/terms", "hash": "custom"}
              }
            }
            """

        let libs = try LicenseListParser.parse(json)

        XCTAssertEqual(libs.map(\.name), ["Alpha", "com.example:nameless", "zeta"])
        let alpha = try XCTUnwrap(libs.first)
        XCTAssertEqual(alpha.version, "1.0")
        XCTAssertEqual(alpha.website, "https://example.com")
        XCTAssertEqual(alpha.licenses, [LicenseDocument(name: "Example Terms", url: "https://example.com/terms", text: nil)])
        XCTAssertEqual(libs.last?.licenses.first?.text, "Apache text")
        XCTAssertNil(libs[1].version)
        XCTAssertTrue(libs[1].licenses.isEmpty)
    }

    func testBlankFieldsCountAsMissing() throws {
        let libs = try LicenseListParser.parse(
            #"{"libraries":[{"uniqueId":"x","name":"X","artifactVersion":"  ","website":"","licenses":["l"]}],"licenses":{"l":{"name":" ","content":"\n"}}}"#
        )
        XCTAssertNil(libs[0].version)
        XCTAssertNil(libs[0].website)
        // A license name that is blank falls back to its key; blank content is no text.
        XCTAssertEqual(libs[0].licenses, [LicenseDocument(name: "l", url: nil, text: nil)])
    }

    func testALicenseTheListDoesNotDefineIsLeftOut() throws {
        let libs = try LicenseListParser.parse(#"{"libraries":[{"uniqueId":"x","name":"X","licenses":["missing"]}]}"#)
        XCTAssertTrue(libs[0].licenses.isEmpty)
    }

    func testABrokenFileThrowsAndAMissingBundleFileIsEmpty() async {
        XCTAssertThrowsError(try LicenseListParser.parse("not json"))
        let empty = Bundle(for: LicenseListTests.self)
        let source = BundledLicenseSource(bundle: empty)
        let libs = await source.load()
        // The test bundle has no licenses file; the screen shows only its introduction then.
        XCTAssertTrue(libs.isEmpty)
    }

    /// The screen must show the GPL and the App Store exception (`APP-STORE-EXCEPTION.md`) for the app itself.
    func testThePreviewListHasTheGPLAndTheAppStoreException() async throws {
        let libs = await PreviewLicenseSource().load()
        let app = try XCTUnwrap(libs.first { $0.name == "Foilark" })
        XCTAssertTrue(app.licenses.contains { $0.name.contains("GNU General Public License") })
        let exception = try XCTUnwrap(app.licenses.first { $0.name.contains("app store distribution") })
        XCTAssertTrue(try XCTUnwrap(exception.text).contains("Apple's App Store"))
        // Sorted by name, case-insensitively, as `OpenSourceLicenses.parse` returns them.
        XCTAssertEqual(libs.map(\.name), libs.map(\.name).sorted { $0.lowercased() < $1.lowercased() })
    }
}
