// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Amounts are stored in minor units (cents) with an ISO 4217 code; these helpers convert at the UI edges.
/// Port of android `model/Money.kt`.
public enum Money {
    public static func format(_ minor: Int64, currency: String, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        return formatter.string(from: decimal(minor) as NSDecimalNumber) ?? "\(currency) \(formatPlain(minor, locale: locale))"
    }

    /// A round amount without cents, for figures like a threshold: `€20`, `$20`.
    public static func formatWhole(_ minor: Int64, currency: String, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 0
        return formatter.string(from: decimal(minor) as NSDecimalNumber) ?? "\(currency) \(minor / 100)"
    }

    /// The amount alone, for an input field next to a currency symbol: `24,50` in German.
    public static func formatPlain(_ minor: Int64, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        formatter.usesGroupingSeparator = false
        return formatter.string(from: decimal(minor) as NSDecimalNumber) ?? plainString(minor)
    }

    /// Parses what a user types into a price field. Both `24,50` and `24.50` mean 24.50: with at most two digits after
    /// the last separator, that separator is the decimal one, whatever the locale. Returns nil for anything else.
    public static func parseMinor(_ text: String) -> Int64? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{00A0}", with: "")
        if cleaned.isEmpty { return nil }
        let chars = Array(cleaned)
        let lastSeparator = chars.lastIndex { $0 == "," || $0 == "." }
        var integer: String
        var fraction = ""
        if let last = lastSeparator, (1...2).contains(chars.count - last - 1) {
            integer = String(chars[..<last]).replacingOccurrences(of: ",", with: "").replacingOccurrences(of: ".", with: "")
            fraction = String(chars[(last + 1)...])
        } else {
            integer = cleaned.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: ".", with: "")
        }
        if integer.hasPrefix("-") { return nil }
        if integer.hasPrefix("+") { integer.removeFirst() }
        guard integer.allSatisfy({ $0.isASCII && $0.isNumber }), fraction.allSatisfy({ $0.isASCII && $0.isNumber }),
              !(integer.isEmpty && fraction.isEmpty) else { return nil }
        guard let whole = Int64(integer.isEmpty ? "0" : integer) else { return nil }
        let cents = fraction.isEmpty ? 0 : Int64(fraction.count == 1 ? fraction + "0" : fraction)!
        // A huge typed amount must not trap: anything past Int64 cents is not a price.
        let (scaled, mulOverflow) = whole.multipliedReportingOverflow(by: 100)
        if mulOverflow { return nil }
        let (total, addOverflow) = scaled.addingReportingOverflow(cents)
        return addOverflow ? nil : total
    }

    /// Major-unit decimal from the price API (`1.2`) to minor units, rounding half up like `BigDecimal.valueOf`.
    public static func toMinor(_ amount: Double) -> Int64 {
        // `description` is the shortest round-tripping text, as Java's Double.toString: 1.005 stays "1.005".
        guard var value = Decimal(string: amount.description, locale: Locale(identifier: "en_US_POSIX")) else { return 0 }
        var rounded = Decimal()
        // `.plain` rounds a half away from zero, which is BigDecimal's HALF_UP.
        NSDecimalRound(&rounded, &value, 2, .plain)
        return (rounded * 100 as NSDecimalNumber).int64Value
    }

    /// The currency of the user's region, for new purchase prices; EUR when the locale has no country.
    public static func localCurrency(locale: Locale = .current) -> String {
        locale.currency?.identifier ?? "EUR"
    }

    /// `2450` → `24.50`, as `BigDecimal.valueOf(minor, 2).toPlainString()` (the CSV's purchase price).
    public static func plainString(_ minor: Int64) -> String {
        let sign = minor < 0 ? "-" : ""
        let abs = minor.magnitude
        return "\(sign)\(abs / 100).\(pad(Int(abs % 100), 2))"
    }

    private static func decimal(_ minor: Int64) -> Decimal { Decimal(minor) / 100 }
}
