// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// One page of search results; `more` when there were more matches than the page holds.
public struct SearchPage: Sendable, Hashable {
    public var hits: [CardSearchHit]
    public var more: Bool

    public init(hits: [CardSearchHit], more: Bool) {
        self.hits = hits
        self.more = more
    }
}

/// The catalog a search runs over: the installed packs' sets and cards, and how many copies the user owns of each
/// print. Android keeps this in Room and searches with SQL (`CatalogDao.searchBy*`); this is the same filter and order
/// in Swift, so the platform layer can run it over GRDB rows or use it as the oracle for its SQL.
public struct SearchCatalog: Sendable {
    public var sets: [String: CardSetEntity]
    public var cards: [CardEntity]
    /// Sum of owned quantities per print.
    public var owned: [CardKey: Int]

    public init(sets: [CardSetEntity], cards: [CardEntity], owned: [CardKey: Int] = [:]) {
        self.sets = Dictionary(sets.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        self.cards = cards
        self.owned = owned
    }
}

/// Searches the cards of the installed language packs. Nothing leaves the device. Port of android `CardSearch`.
public enum CardSearch {
    public static let page = 50

    /// The search of android `CardSearch.observe`: one shape per `terms` (#124). A `query` that is exactly a set's name,
    /// such as "POP Series 5", searches that set instead of splitting off "5" as the collector number (#220).
    public static func search(
        _ terms: SearchTerms, in catalog: SearchCatalog, languages: Set<String>, limit: Int = page, query: String? = nil
    ) -> SearchPage {
        var terms = terms
        if terms.both, let query {
            let whole = query.split(whereSeparator: isJavaWhitespace).joined(separator: " ")
            if hasSetNamed(whole, in: catalog, languages: languages) {
                terms = SearchTerms(text: whole, number: nil, both: false)
            }
        }
        let rows = ranked(terms, in: catalog, languages: languages)
        return SearchPage(hits: Array(rows.prefix(limit)), more: rows.count > limit)
    }

    /// A set in `languages` named exactly `name`, ignoring (ASCII) case, as SQLite's `COLLATE NOCASE`.
    public static func hasSetNamed(_ name: String, in catalog: SearchCatalog, languages: Set<String>) -> Bool {
        catalog.sets.values.contains { languages.contains($0.language) && sqliteNoCaseEquals($0.name, name) }
    }

    /// Every match in order (no page limit). Mirrors the SQL of android `Daos.kt` (SEARCH_* constants).
    public static func ranked(_ terms: SearchTerms, in catalog: SearchCatalog, languages: Set<String>) -> [CardSearchHit] {
        let escaped = terms.text.map(SearchTerms.escapeLike)
        let text = escaped.map { LikePattern("%\($0)%") }
        let prefix = escaped.map { LikePattern("\($0)%") }
        // The whole name part as a set code: `30C`, `30C 25`, `MEW 6/165` (#241).
        let code = terms.text.map { t -> String in
            let noHash = t.hasPrefix("#") ? String(t.dropFirst()) : t
            return noHash.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        }
        let number = terms.number
        let ownedNames = Set(catalog.cards.filter { (catalog.owned[$0.key] ?? 0) > 0 }.map(\.name))

        func nameMatches(_ card: CardEntity) -> Bool {
            guard let text else { return false }
            if text.matches(card.name) { return true }
            guard let set = catalog.sets[card.setId] else { return false }
            if text.matches(set.name) { return true }
            guard let code, let setCode = set.code else { return false }
            return sqliteNoCaseEquals(setCode, code)
        }

        struct Row {
            let hit: CardSearchHit
            let byNumber: Bool, byPrefix: Bool, byOwnedName: Bool, byOwned: Bool
            let order: Int
        }

        var rows: [Row] = []
        for (index, card) in catalog.cards.enumerated() {
            guard !card.retired, languages.contains(card.language) else { continue }
            let set = catalog.sets[card.setId]
            if let total = terms.total, set?.printedTotal != total { continue }
            let numberHit = number.map { card.numberKey == $0 } ?? false
            let matches: Bool
            if number != nil, terms.both {
                matches = numberHit && nameMatches(card)
            } else if number != nil {
                matches = numberHit || nameMatches(card)
            } else {
                matches = nameMatches(card)
            }
            guard matches else { continue }
            let owned = catalog.owned[card.key] ?? 0
            rows.append(Row(
                hit: CardSearchHit(card: card, setName: set?.name, printedTotal: set?.printedTotal, owned: owned),
                byNumber: number != nil && (terms.both || numberHit),
                byPrefix: prefix?.matches(card.name) ?? false,
                byOwnedName: ownedNames.contains(card.name),
                byOwned: owned > 0,
                order: index
            ))
        }
        // ORDER BY byNumber DESC, byPrefix DESC, byOwnedName DESC, sortName, byOwned DESC, sortSet, sortLanguage,
        // sortLength, sortNumber. SQLite compares text as bytes (BINARY) and sorts NULL first.
        rows.sort { a, b in
            if a.byNumber != b.byNumber { return a.byNumber }
            if a.byPrefix != b.byPrefix { return a.byPrefix }
            if a.byOwnedName != b.byOwnedName { return a.byOwnedName }
            if let c = binaryCompare(a.hit.card.name, b.hit.card.name), c != 0 { return c < 0 }
            if a.byOwned != b.byOwned { return a.byOwned }
            if let c = binaryCompare(a.hit.setName, b.hit.setName), c != 0 { return c < 0 }
            if let c = binaryCompare(a.hit.card.language, b.hit.card.language), c != 0 { return c < 0 }
            let la = a.hit.card.localId.count, lb = b.hit.card.localId.count
            if la != lb { return la < lb }
            if let c = binaryCompare(a.hit.card.localId, b.hit.card.localId), c != 0 { return c < 0 }
            return a.order < b.order
        }
        return rows.map(\.hit)
    }
}

/// SQLite `LIKE` with `ESCAPE '\'`: `%` any run, `_` one character, ASCII letters case-insensitive.
struct LikePattern {
    private enum Token: Equatable { case any, one, char(Character) }
    private let tokens: [Token]

    init(_ pattern: String) {
        var out: [Token] = []
        var escape = false
        for c in pattern {
            if escape {
                out.append(.char(c))
                escape = false
            } else if c == "\\" {
                escape = true
            } else if c == "%" {
                out.append(.any)
            } else if c == "_" {
                out.append(.one)
            } else {
                out.append(.char(c))
            }
        }
        tokens = out
    }

    func matches(_ text: String) -> Bool {
        let chars = Array(text)
        // Iterative wildcard match with backtracking to the last `%`.
        var t = 0, p = 0
        var star = -1, mark = 0
        while t < chars.count {
            if p < tokens.count, tokens[p] == .one || tokens[p] == .char(chars[t]) || charEquals(tokens[p], chars[t]) {
                t += 1
                p += 1
            } else if p < tokens.count, tokens[p] == .any {
                star = p
                mark = t
                p += 1
            } else if star >= 0 {
                p = star + 1
                mark += 1
                t = mark
            } else {
                return false
            }
        }
        while p < tokens.count, tokens[p] == .any { p += 1 }
        return p == tokens.count
    }

    private func charEquals(_ token: Token, _ c: Character) -> Bool {
        guard case let .char(p) = token else { return false }
        return asciiLower(p) == asciiLower(c)
    }
}

private func asciiLower(_ c: Character) -> Character {
    guard let a = c.asciiValue, a >= 65, a <= 90 else { return c }
    return Character(Unicode.Scalar(a + 32))
}

/// SQLite `COLLATE NOCASE`: equal when equal after folding ASCII upper case to lower case.
func sqliteNoCaseEquals(_ a: String, _ b: String) -> Bool {
    let la = a.utf8.map { $0 >= 65 && $0 <= 90 ? $0 + 32 : $0 }
    let lb = b.utf8.map { $0 >= 65 && $0 <= 90 ? $0 + 32 : $0 }
    return la == lb
}

/// SQLite BINARY collation on UTF-8 bytes, NULL first. Nil when both are nil.
func binaryCompare(_ a: String?, _ b: String?) -> Int? {
    switch (a, b) {
    case (nil, nil): return nil
    case (nil, _): return -1
    case (_, nil): return 1
    case let (a?, b?):
        if a == b { return 0 }
        return a.utf8.lexicographicallyPrecedes(b.utf8) ? -1 : 1
    }
}
