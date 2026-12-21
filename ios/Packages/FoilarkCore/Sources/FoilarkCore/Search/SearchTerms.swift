// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// What the user typed, split into a name part and a collector number (#99). `pikachu`, `151` (a set name and a
/// number), `25`, `025/165`, `TG05`, and `charizard 199` (name and number together) all work. The name part also
/// finds a set by its printed code: `30C`, `MEW 6` (#241). Port of android `data/search/CardSearch.kt`.
public struct SearchTerms: Sendable, Hashable {
    /// Card or set name to look for, as typed; nil for a number on its own after a name.
    public var text: String?
    /// Collector number without the printed total and leading zeros, upper case; nil if there is none.
    public var number: String?
    /// A card must match `text` and `number` together, not either one.
    public var both: Bool
    /// The printed total typed after the number (`025/165` → 165): only sets of that size.
    public var total: Int?

    public init(text: String?, number: String?, both: Bool, total: Int? = nil) {
        self.text = text
        self.number = number
        self.both = both
        self.total = total
    }

    static let maxNumber = 10

    /// Nil when there is nothing to search for.
    public static func parse(_ input: String) -> SearchTerms? {
        let tokens = input.split(whereSeparator: isJavaWhitespace).map(String.init)
        guard let lastToken = tokens.last else { return nil }
        let last = numberOf(lastToken)
        let total = last != nil ? totalOf(lastToken) : nil
        if tokens.count >= 2, let last {
            return SearchTerms(text: tokens.dropLast().joined(separator: " "), number: last, both: true, total: total)
        }
        if tokens.count == 1, let last {
            return SearchTerms(text: tokens[0], number: last, both: false, total: total)
        }
        return SearchTerms(text: tokens.joined(separator: " "), number: nil, both: false)
    }

    /// `#025/165` → `25`, `tg05` → `TG05`; nil when the token is no collector number (no digit, other signs).
    static func numberOf(_ token: String) -> String? {
        let withoutHash = token.hasPrefix("#") ? String(token.dropFirst()) : token
        let id = withoutHash.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        if id.isEmpty || id.count > maxNumber || !id.contains(where: \.isNumber) { return nil }
        if !id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) { return nil }
        return CardEntity.searchNumberKey(id)
    }

    /// `025/165` → 165; nil without a total or with one that is not a plain number.
    static func totalOf(_ token: String) -> Int? {
        guard let slash = token.firstIndex(of: "/") else { return nil }
        let after = token[token.index(after: slash)...]
        guard !after.isEmpty, after.count <= 4, after.allSatisfy(\.isASCIIDigit) else { return nil }
        return Int(after)
    }

    /// Escapes `%`, `_` and `\` for a LIKE pattern with `ESCAPE '\'`.
    static func escapeLike(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}

/// Kotlin's `\s+` split: whitespace characters as Java's regex sees them.
func isJavaWhitespace(_ c: Character) -> Bool { c == " " || c == "\t" || c == "\n" || c == "\r" || c == "\u{0B}" || c == "\u{0C}" }
