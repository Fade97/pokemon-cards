// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

final class FoilarkTests: XCTestCase {
    /// The package constant and the generated project must not drift apart.
    /// Bundle.main is the host app while the tests run inside it.
    func testHostVersionMatchesCore() {
        let host = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        XCTAssertEqual(host, FoilarkCore.version)
    }

    func testBundleIdentifier() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "de.fabianduerkop.foilark")
    }
}
