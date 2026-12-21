// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// A search source over sample data for SwiftUI previews, the screenshot test and view model tests: a few English,
/// German and Japanese cards across sets, some of them owned. It runs the real `CardSearch.search`, so a query finds
/// and orders what Android would.
struct PreviewSearchSource: SearchSource {
    var catalog: SearchCatalog = .preview
    /// The languages "installed"; empty shows the no-packs state.
    var languages: Set<String> = ["de", "en", "ja"]
    /// Makes every search fail (`SearchResults.failed`).
    var failing = false

    func observeInstalledLanguages() -> AsyncStream<Set<String>> {
        .staying(languages)
    }

    func observeSearch(
        _ terms: SearchTerms, languages: Set<String>, limit: Int, query: String?
    ) -> AsyncThrowingStream<SearchPage, Error> {
        let catalog = catalog
        let failing = failing
        return AsyncThrowingStream { continuation in
            if failing {
                continuation.finish(throwing: PreviewSearchError.unreadable)
                return
            }
            continuation.yield(CardSearch.search(terms, in: catalog, languages: languages, limit: limit, query: query))
            // Stays open like a database observation; the consumer ends it.
        }
    }
}

enum PreviewSearchError: Error {
    case unreadable
}

extension SearchCatalog {
    /// Sample catalog: "151" and "Surging Sparks" in English, "151" in German and Japanese, and older sets, with a few
    /// copies owned. Card images are left out, so rows show the numbered placeholder.
    static let preview: SearchCatalog = {
        let sets = [
            CardSetEntity(id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international, code: "MEW"),
            CardSetEntity(id: "sv08", name: "Surging Sparks", series: "Scarlet & Violet", language: "en", printedTotal: 191, region: .international, code: "SSP"),
            CardSetEntity(id: "swsh12.5", name: "Crown Zenith", series: "Sword & Shield", language: "en", printedTotal: 159, region: .international, code: "CRZ"),
            CardSetEntity(id: "base1", name: "Base Set", series: "Base", language: "en", printedTotal: 102, region: .international, code: "BS"),
            CardSetEntity(id: "de-sv03.5", name: "151", series: "Karmesin & Purpur", language: "de", printedTotal: 165, region: .international, code: "MEW"),
            CardSetEntity(id: "de-base1", name: "Basis-Set", series: "Basis", language: "de", printedTotal: 102, region: .international, code: "BS"),
            CardSetEntity(id: "SV2a", name: "ポケモンカード151", series: "スカーレット&バイオレット", language: "ja", printedTotal: 165, region: .jp, code: "SV2a"),
        ]
        // A set id is the primary key of `card_sets`, so each language edition has an id of its own.
        func card(_ id: String, _ set: Int, _ number: String, _ name: String, _ language: String) -> CardEntity {
            CardEntity(id: id, setId: sets[set].id, localId: number, name: name, language: language)
        }
        let cards = [
            card("sv03.5-025", 0, "025", "Pikachu", "en"),
            card("sv03.5-173", 0, "173", "Pikachu", "en"),
            card("sv03.5-006", 0, "006", "Charizard ex", "en"),
            card("sv03.5-199", 0, "199", "Charizard ex", "en"),
            card("sv08-057", 1, "057", "Pikachu ex", "en"),
            card("sv08-238", 1, "238", "Pikachu ex", "en"),
            card("swsh12.5-160", 2, "GG30", "Pikachu", "en"),
            card("base1-58", 3, "58", "Pikachu", "en"),
            card("base1-4", 3, "4", "Charizard", "en"),
            card("sv03.5-025", 4, "025", "Pikachu", "de"),
            card("sv03.5-006", 4, "006", "Glurak-ex", "de"),
            card("base1-58", 5, "58", "Pikachu", "de"),
            card("base1-4", 5, "4", "Glurak", "de"),
            card("sv03.5-025", 6, "025", "ピカチュウ", "ja"),
            card("sv03.5-006", 6, "006", "リザードンex", "ja"),
        ]
        let owned: [CardKey: Int] = [
            CardKey(id: "sv03.5-025", language: "en"): 1,
            CardKey(id: "sv03.5-006", language: "de"): 2,
            CardKey(id: "base1-4", language: "en"): 1,
        ]
        return SearchCatalog(sets: sets, cards: cards, owned: owned)
    }()
}
