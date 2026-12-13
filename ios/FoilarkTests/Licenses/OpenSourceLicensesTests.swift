// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@testable import Foilark

/// android `OpenSourceLicensesTest`: the parser, and the list the build ships.
final class OpenSourceLicensesTests: XCTestCase {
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

        let libs = try OpenSourceLicenses.parse(json)

        XCTAssertEqual(libs.map(\.name), ["Alpha", "com.example:nameless", "zeta"])
        let alpha = try XCTUnwrap(libs.first)
        XCTAssertEqual(alpha.version, "1.0")
        XCTAssertEqual(alpha.website, "https://example.com")
        XCTAssertEqual(alpha.licenses, [LicenseInfo(name: "Example Terms", url: "https://example.com/terms", text: nil)])
        XCTAssertEqual(libs.last?.licenses.first?.text, "Apache text")
        XCTAssertNil(libs[1].version)
        XCTAssertTrue(libs[1].licenses.isEmpty)
    }

    func testBlankFieldsCountAsMissingAndUnknownLicenseKeysAreSkipped() throws {
        let json = """
            {"libraries": [{"uniqueId": "x", "name": "X", "artifactVersion": " ", "website": "", "licenses": ["gone", "MIT"]}],
             "licenses": {"MIT": {"name": "", "url": null, "content": "  "}}}
            """
        let lib = try XCTUnwrap(OpenSourceLicenses.parse(json).first)
        XCTAssertNil(lib.version)
        XCTAssertNil(lib.website)
        XCTAssertEqual(lib.licenses, [LicenseInfo(name: "MIT", url: nil, text: nil)], "the license without a name is shown by its key")
    }

    func testAnEmptyOrBrokenFileGivesAnEmptyList() throws {
        XCTAssertEqual(try OpenSourceLicenses.parse("{}"), [])
        XCTAssertThrowsError(try OpenSourceLicenses.parse("not json"))
        XCTAssertEqual(OpenSourceLicenses.load(bundle: Bundle(for: Self.self)), [], "the test bundle has no list: the screen shows nothing")
    }

    // MARK: The bundled list

    private var libs: [String: LibraryLicense] {
        Dictionary(uniqueKeysWithValues: OpenSourceLicenses.load().map { ($0.id, $0) })
    }

    /// The list the app ships: the dependencies of the iOS target with the texts they need (#136).
    func testBundledListCoversTheShippedLibraries() throws {
        let all = OpenSourceLicenses.load()
        XCTAssertEqual(
            Set(all.map(\.name)), ["Foilark", "GRDB.swift", "LiteRT", "OpenCV", "Schibsted Grotesk"],
            "a new dependency needs its entry in OpenSourceLicenses.json"
        )
        XCTAssertEqual(all.map(\.name), all.map(\.name).sorted { $0.lowercased() < $1.lowercased() })
        XCTAssertTrue(all.allSatisfy { !$0.licenses.isEmpty }, "every library names a license")
        for lib in all {
            for license in lib.licenses {
                XCTAssertFalse(license.text?.isEmpty ?? true, "\(lib.name): \(license.name) has no text")
                XCTAssertNotNil(license.url, "\(lib.name): \(license.name) has no link")
            }
        }
        let byName = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })
        XCTAssertEqual(byName["GRDB.swift"]?.licenses.map(\.name), ["MIT License"])
        XCTAssertEqual(byName["LiteRT"]?.licenses.map(\.name), ["Apache License 2.0"])
        XCTAssertEqual(byName["OpenCV"]?.licenses.map(\.name), ["Apache License 2.0"])
        XCTAssertEqual(byName["Schibsted Grotesk"]?.licenses.map(\.name), ["SIL Open Font License 1.1"])
        XCTAssertTrue(try XCTUnwrap(byName["GRDB.swift"]?.licenses.first?.text).contains("Gwendal Roué"))
        XCTAssertTrue(try XCTUnwrap(byName["LiteRT"]?.licenses.first?.text).contains("Apache License"))
        XCTAssertTrue(try XCTUnwrap(byName["Schibsted Grotesk"]?.licenses.first?.text).contains("SIL OPEN FONT LICENSE Version 1.1"))
    }

    func testTheAppItselfIsGplWithTheAppStoreException() throws {
        let app = try XCTUnwrap(OpenSourceLicenses.load().first { $0.name == "Foilark" })
        XCTAssertEqual(app.licenses.map(\.name).sorted(), [
            "Additional permission for app store distribution (GPL-3.0 section 7)", "GNU General Public License v3.0 or later",
        ])
        let gpl = try XCTUnwrap(app.licenses.first { $0.name.hasPrefix("GNU General Public License") }?.text)
        XCTAssertTrue(gpl.contains("GNU GENERAL PUBLIC LICENSE"))
        XCTAssertTrue(gpl.contains("Version 3, 29 June 2007"))
        let exception = try XCTUnwrap(app.licenses.first { $0.name.hasPrefix("Additional permission") }?.text)
        XCTAssertTrue(exception.contains("Apple's App Store"))
    }

    /// The bundled texts are copies; the repository's files are the source. The simulator shares the host's file
    /// system, so the test can read them from the checkout.
    func testTheAppLicenseTextsEqualTheRepositoryFiles() throws {
        let root = try repositoryRoot()
        let app = try XCTUnwrap(OpenSourceLicenses.load().first { $0.name == "Foilark" })
        let gpl = try XCTUnwrap(app.licenses.first { $0.name.hasPrefix("GNU General Public License") }?.text)
        let exception = try XCTUnwrap(app.licenses.first { $0.name.hasPrefix("Additional permission") }?.text)
        XCTAssertEqual(gpl.trimmingCharacters(in: .whitespacesAndNewlines), try read(root, "LICENSE").trimmingCharacters(in: .whitespacesAndNewlines))
        XCTAssertEqual(
            exception.trimmingCharacters(in: .whitespacesAndNewlines),
            try read(root, "APP-STORE-EXCEPTION.md").trimmingCharacters(in: .whitespacesAndNewlines)
        )
        let font = try XCTUnwrap(libs["schibsted/schibsted-grotesk"]?.licenses.first?.text)
        XCTAssertEqual(
            font.trimmingCharacters(in: .whitespacesAndNewlines),
            try read(root, "ios/Foilark/Resources/Fonts/OFL.txt").trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// The versions shown are the ones the packages pin.
    func testTheVersionsMatchThePackages() throws {
        let root = try repositoryRoot()
        let vision = try read(root, "ios/Packages/FoilarkVision/Package.swift")
        let litert = try XCTUnwrap(vision.firstMatch(of: /let liteRTVersion = "([^"]+)"/)?.1)
        XCTAssertEqual(libs["google-ai-edge/LiteRT"]?.version, String(litert))

        let cv = try read(root, "ios/Packages/FoilarkCV/Package.swift")
        let opencv = try XCTUnwrap(cv.firstMatch(of: /opencv2-([0-9.]+)\.xcframework\.zip/)?.1)
        XCTAssertEqual(libs["opencv/opencv"]?.version, String(opencv))
    }

    private func repositoryRoot() throws -> URL {
        // …/ios/FoilarkTests/Licenses/OpenSourceLicensesTests.swift → the repository root, four levels up.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("LICENSE").path) else {
            throw XCTSkip("the repository checkout is not readable from the test process")
        }
        return root
    }

    private func read(_ root: URL, _ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
}
