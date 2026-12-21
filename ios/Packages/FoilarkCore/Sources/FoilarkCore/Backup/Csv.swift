// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Minimal RFC 4180 CSV: comma separated, fields quoted when they contain a comma, quote or line break.
/// Port of android `data/backup/Csv.kt`. Works on Unicode scalars, so `\r\n` is two characters as in Kotlin.
enum Csv {
    static func line(_ fields: [String?]) -> String { fields.map { quote($0 ?? "") }.joined(separator: ",") }

    /// First characters that make a spreadsheet read a cell as a formula (OWASP "CSV injection").
    private static let formulaStart: Set<Unicode.Scalar> = ["=", "+", "-", "@", "\t", "\r"]

    /// A field a spreadsheet would run as a formula (a collection named `=HYPERLINK(…)`), with a leading `'` that makes
    /// it plain text (#131). `unguard` takes the mark off again on import.
    static func guardField(_ field: String?) -> String? {
        guard let field, let first = field.unicodeScalars.first, formulaStart.contains(first) || first == "'" else { return field }
        return "'" + field
    }

    /// Takes off the mark `guardField` added. A text that began with `'` itself was marked too, so one `'` comes off
    /// whenever a formula character or another `'` follows; a lone `'` before plain text was never a mark.
    static func unguard(_ field: String) -> String {
        let scalars = Array(field.unicodeScalars)
        guard scalars.count >= 2, scalars[0] == "'", formulaStart.contains(scalars[1]) || scalars[1] == "'" else { return field }
        return String(String.UnicodeScalarView(scalars.dropFirst()))
    }

    private static func quote(_ field: String) -> String {
        guard field.unicodeScalars.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// All records of `text`; quoted fields may span lines. A leading byte order mark is ignored.
    static func parse(_ text: String) -> [[String]] {
        var records: [[String]] = []
        var record: [String] = []
        var field = String.UnicodeScalarView()
        var quoted = false
        let s = Array(text.unicodeScalars)
        var i = s.first == "\u{FEFF}" ? 1 : 0
        while i < s.count {
            let c = s[i]
            if quoted {
                if c == "\"", i + 1 < s.count, s[i + 1] == "\"" {
                    field.append("\"")
                    i += 1
                } else if c == "\"" {
                    quoted = false
                } else {
                    field.append(c)
                }
            } else {
                switch c {
                case "\"": quoted = true
                case ",":
                    record.append(String(field))
                    field = String.UnicodeScalarView()
                case "\r": break
                case "\n":
                    record.append(String(field))
                    field = String.UnicodeScalarView()
                    records.append(record)
                    record = []
                default: field.append(c)
                }
            }
            i += 1
        }
        if !field.isEmpty || !record.isEmpty {
            record.append(String(field))
            records.append(record)
        }
        return records.filter { !($0.count == 1 && $0[0].allSatisfy(\.isWhitespace)) }
    }
}
