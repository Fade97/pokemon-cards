// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import FoilarkCore

final class FoilarkCoreTests: XCTestCase {
    func testVersionIsSemanticVersion() {
        let parts = FoilarkCore.version.split(separator: ".")
        XCTAssertEqual(parts.count, 3)
        XCTAssertTrue(parts.allSatisfy { Int($0) != nil })
    }
}
