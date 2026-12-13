// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

// Port of Android's `recognition/CollectorNumberReading.kt` (parsing half). The rerank itself is FoilarkCore's
// `rerank(candidates:reading:)` (pass `reading?.scanNumber`). FoilarkCore has no `parseCollectorNumber`/`numberKey` yet, so they live here until
// they move into the core (pure Swift, no platform API).

/// A collector number read from the card, normalised (`"006"` → `"6"`), and the printed set total if read.
public struct NumberReading: Equatable, Sendable {
    public let number: String
    public let total: String?

    public init(number: String, total: String?) {
        self.number = number
        self.total = total
    }

    /// The tuple FoilarkCore's rerank and scan decisions take.
    public var scanNumber: ScanNumber { (number: number, total: total) }
}

/// Normalises a collector number for comparison, like `number_key` in ml/common.py: "006" → "6", "TG01" stays.
public func numberKey(_ localId: String) -> String {
    let s = localId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    // Kotlin `Char::isDigit`: any Unicode decimal digit.
    guard !s.isEmpty, s.unicodeScalars.allSatisfy({ $0.properties.numericType == .decimal }) else { return s }
    let trimmed = s.drop { $0 == "0" }
    return trimmed.isEmpty ? "0" : String(trimmed)
}

/// Finds the first `number/total` pattern in OCR lines (e.g. "006/165", "6 / 165"). OCR often reads the slash as I,
/// l or 1-like glyphs; only the clear separators `/`, `|` and `\` count, as in pipeline.py.
public func parseCollectorNumber(_ lines: [String]) -> NumberReading? {
    for line in lines {
        if let (number, total) = firstNumberMatch(line) {
            return NumberReading(number: numberKey(number), total: total)
        }
    }
    return nil
}

/// `(\d{1,3})\s*[/|\\]\s*(\d{2,3})`, leftmost match, as Kotlin's `Regex.find` (Java regex semantics: greedy
/// quantifiers with backtracking, ASCII digits, `\s` = ASCII whitespace).
func firstNumberMatch(_ line: String) -> (String, String)? {
    let c = Array(line.unicodeScalars)
    func isDigit(_ i: Int) -> Bool { i < c.count && ("0"..."9").contains(c[i]) }
    func isSpace(_ i: Int) -> Bool { i < c.count && [" ", "\t", "\n", "\u{0B}", "\u{0C}", "\r"].contains(c[i]) }
    func isSeparator(_ i: Int) -> Bool { i < c.count && ["/", "|", "\\"].contains(c[i]) }
    for start in c.indices where isDigit(start) {
        var maxDigits = 0
        while maxDigits < 3 && isDigit(start + maxDigits) { maxDigits += 1 }
        // Greedy, then backtrack to fewer number digits.
        for numberLength in stride(from: maxDigits, through: 1, by: -1) {
            var i = start + numberLength
            while isSpace(i) { i += 1 }
            // `\s*` before the separator backtracks too, but a space can never be a separator, so the maximal run
            // is the only one that can match.
            guard isSeparator(i) else { continue }
            i += 1
            while isSpace(i) { i += 1 }
            var totalLength = 0
            while totalLength < 3 && isDigit(i + totalLength) { totalLength += 1 }
            guard totalLength >= 2 else { continue }
            let number = String(String.UnicodeScalarView(c[start..<(start + numberLength)]))
            let total = String(String.UnicodeScalarView(c[i..<(i + totalLength)]))
            return (number, total)
        }
    }
    return nil
}
