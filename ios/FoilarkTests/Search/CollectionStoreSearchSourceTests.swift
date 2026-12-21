// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

private struct FixedLanguages: InstalledLanguagesSource {
    func observeInstalledLanguages() -> AsyncStream<Set<String>> { .staying(["en"]) }
}

private struct CatalogUnreadable: Error {}

/// The live search source passes a catalog read error on (review d5b), so the screen shows `search_failed`.
final class CollectionStoreSearchSourceTests: XCTestCase {
    func testADatabaseErrorEndsTheSearchWithTheError() async throws {
        let store = MemoryCollectionStore()
        store.searchError = CatalogUnreadable()
        let source = CollectionStoreSearchSource(store: store, packs: FixedLanguages())
        let pages = source.observeSearch(try XCTUnwrap(SearchTerms.parse("Pikachu")), languages: ["en"], limit: 20, query: "Pikachu")
        do {
            for try await _ in pages {}
            XCTFail("the search finished as if nothing matched")
        } catch is CatalogUnreadable {}
    }
}
