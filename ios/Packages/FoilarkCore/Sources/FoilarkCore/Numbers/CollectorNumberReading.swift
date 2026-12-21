// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

// Port of android `recognition/CollectorNumberReading.kt`. The Vision OCR on iOS hands its lines to
// `parseCollectorNumber`, as ML Kit does on Android.

/// A collector number read from the card, normalized (`"006"` → `"6"`), and the printed set total if read.
public struct NumberReading: Sendable, Hashable {
    public var number: String
    public var total: String?

    public init(number: String, total: String?) {
        self.number = number
        self.total = total
    }

    func matchTier(localId: String, official: Int) -> Int {
        guard recognitionNumberKey(localId) == number else { return 0 }
        return total == nil || String(official) == total ? 2 : 1
    }
}

/// Normalizes a collector number for comparison, like `number_key` in ml/common.py: "006" → "6", "TG01" stays,
/// "000" → "0". Search uses `CardEntity.searchNumberKey`.
public func recognitionNumberKey(_ localId: String) -> String {
    let s = localId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    // Kotlin's Char::isDigit on Android tests individual UTF-16 code units.
    guard !s.isEmpty, s.unicodeScalars.allSatisfy({ $0.value <= 0xFFFF && $0.properties.numericType == .decimal })
    else { return s }
    let trimmed = s.drop(while: { $0 == "0" })
    return trimmed.isEmpty ? "0" : String(trimmed)
}

@available(*, deprecated, renamed: "recognitionNumberKey")
public func numberKey(_ localId: String) -> String { recognitionNumberKey(localId) }

/// Finds the first `number/total` pattern in OCR lines (e.g. "006/165", "6 / 165"). OCR often reads the slash as
/// I, l or 1-like glyphs; only the clear separators `/`, `|` and `\` count, as in pipeline.py.
/// Same as the Kotlin regex `(\d{1,3})\s*[/|\\]\s*(\d{2,3})`, first match per line, first matching line.
public func parseCollectorNumber(_ lines: [String]) -> NumberReading? {
    for line in lines {
        if let (number, total) = firstNumberMatch(Array(line.unicodeScalars)) {
            return NumberReading(number: recognitionNumberKey(number), total: total)
        }
    }
    return nil
}

/// Collector-number rerank (`rerank_one` in ml/pipeline.py): candidates whose number and printed total match move
/// to the front, then those whose number matches; the similarity order is kept inside each tier (stable).
/// - Parameters:
///   - localId: the candidate's printed number (`RefCard.localId` on Android).
///   - official: the candidate set's printed total (`RefCard.official`).
public func rerank<T>(_ candidates: [T], reading: NumberReading?, localId: (T) -> String, official: (T) -> Int) -> [T] {
    guard let reading else { return candidates }
    var tiers = [[T]](repeating: [], count: 3)
    for candidate in candidates {
        let tier = reading.matchTier(localId: localId(candidate), official: official(candidate))
        tiers[tier].append(candidate)
    }
    return tiers[2] + tiers[1] + tiers[0]
}

extension Character {
    /// `0`–`9` only; `Character.isNumber` also accepts other scripts' digits and fractions.
    var isASCIIDigit: Bool { isASCII && isNumber }
}

private func isDigit(_ s: Unicode.Scalar) -> Bool { s.value >= 48 && s.value <= 57 }

/// Java regex `\s`: space, \t, \n, \x0B, \f, \r.
private func isSpace(_ s: Unicode.Scalar) -> Bool { [9, 10, 11, 12, 13, 32].contains(s.value) }

/// Leftmost match of `(\d{1,3})\s*[/|\\]\s*(\d{2,3})` with Java's greedy backtracking semantics.
private func firstNumberMatch(_ s: [Unicode.Scalar]) -> (String, String)? {
    for start in s.indices where isDigit(s[start]) {
        // Group 1 is greedy: try 3, 2, 1 digits.
        var maxLen = 0
        while maxLen < 3, start + maxLen < s.count, isDigit(s[start + maxLen]) { maxLen += 1 }
        for len in stride(from: maxLen, through: 1, by: -1) {
            var i = start + len
            while i < s.count, isSpace(s[i]) { i += 1 }
            guard i < s.count, ["/", "|", "\\"].contains(s[i]) else { continue }
            i += 1
            while i < s.count, isSpace(s[i]) { i += 1 }
            var totalLen = 0
            while totalLen < 3, i + totalLen < s.count, isDigit(s[i + totalLen]) { totalLen += 1 }
            guard totalLen >= 2 else { continue }
            let number = String(String.UnicodeScalarView(s[start..<(start + len)]))
            let total = String(String.UnicodeScalarView(s[i..<(i + totalLen)]))
            return (number, total)
        }
    }
    return nil
}
