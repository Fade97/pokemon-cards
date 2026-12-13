// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

// java.time counterparts the Android model uses: `Instant` (Room stores epoch millis), `LocalDate` and `YearMonth`
// (stored as ISO-8601 text). Pure arithmetic, no time-zone database needed, so it behaves the same on Linux.

/// A point in time with millisecond precision, as Room stores `java.time.Instant` (`Converters.instantToMillis`).
/// Text form is Java's `Instant.toString()`: `2026-11-17T10:00:00Z`, `2026-11-17T10:00:00.120Z`.
public struct Instant: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    public var epochMilliseconds: Int64

    public init(epochMilliseconds: Int64) { self.epochMilliseconds = epochMilliseconds }

    public init(epochSeconds: Int64) { self.epochMilliseconds = epochSeconds * 1000 }

    public init(_ date: Date) {
        self.epochMilliseconds = Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
    }

    public static let epoch = Instant(epochMilliseconds: 0)

    public static func now() -> Instant { Instant(Date()) }

    public var date: Date { Date(timeIntervalSince1970: Double(epochMilliseconds) / 1000) }

    public static func < (a: Instant, b: Instant) -> Bool { a.epochMilliseconds < b.epochMilliseconds }

    public func plus(seconds: Int64) -> Instant { Instant(epochMilliseconds: epochMilliseconds + seconds * 1000) }
    public func plus(days: Int64) -> Instant { plus(seconds: days * 86_400) }
    public func plus(hours: Int64) -> Instant { plus(seconds: hours * 3600) }
    public func minus(seconds: Int64) -> Instant { plus(seconds: -seconds) }
    public func minus(days: Int64) -> Instant { plus(days: -days) }

    /// Milliseconds from `self` to `other`.
    public func millis(until other: Instant) -> Int64 { other.epochMilliseconds - epochMilliseconds }

    /// The UTC calendar day of this instant.
    public var utcDate: LocalDate { LocalDate(epochDay: Int64(floorDiv(epochMilliseconds, 86_400_000))) }

    /// The calendar day in a zone with the given UTC offset in seconds.
    public func localDate(offsetSeconds: Int) -> LocalDate {
        LocalDate(epochDay: Int64(floorDiv(epochMilliseconds + Int64(offsetSeconds) * 1000, 86_400_000)))
    }

    /// The calendar day in [zone]. Fixed-offset zones (UTC, `TimeZone(secondsFromGMT:)`) need no tz database.
    public func localDate(in zone: TimeZone) -> LocalDate {
        localDate(offsetSeconds: zone.secondsFromGMT(for: date))
    }

    /// Java `Instant.toString()`: seconds always, the fraction in groups of three digits only when non-zero.
    public var description: String {
        let millisOfDay = Int(floorMod(epochMilliseconds, 86_400_000))
        let day = LocalDate(epochDay: Int64(floorDiv(epochMilliseconds, 86_400_000)))
        let h = millisOfDay / 3_600_000, m = millisOfDay / 60_000 % 60, s = millisOfDay / 1000 % 60, ms = millisOfDay % 1000
        var out = "\(day)T\(pad(h, 2)):\(pad(m, 2)):\(pad(s, 2))"
        if ms != 0 { out += "." + pad(ms, 3) }
        return out + "Z"
    }

    /// Java `Instant.parse`, a little more lenient: any fraction length, `Z` or a `±HH:MM` offset.
    public static func parse(_ text: String) -> Instant? {
        let chars = Array(text.trimmingCharacters(in: .whitespaces))
        guard chars.count >= 20, chars[10] == "T" || chars[10] == "t" else { return nil }
        guard let day = LocalDate.parse(String(chars[0..<10])) else { return nil }
        func num(_ from: Int, _ len: Int) -> Int? {
            guard from + len <= chars.count else { return nil }
            let part = chars[from..<(from + len)]
            guard part.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return Int(String(part))
        }
        guard let h = num(11, 2), chars[13] == ":", let m = num(14, 2), chars[16] == ":", let s = num(17, 2),
              h < 24, m < 60, s < 60 else { return nil }
        var i = 19
        var millis = 0
        if i < chars.count, chars[i] == "." {
            i += 1
            var digits = 0
            var value = 0
            while i < chars.count, chars[i].isASCII, chars[i].isNumber {
                if digits < 3 { value = value * 10 + Int(String(chars[i]))! }
                digits += 1
                i += 1
            }
            guard digits > 0 else { return nil }
            for _ in digits..<max(digits, 3) { value *= 10 }
            millis = value
        }
        guard i < chars.count else { return nil }
        var offset = 0
        if chars[i] == "Z" || chars[i] == "z" {
            i += 1
        } else if chars[i] == "+" || chars[i] == "-" {
            let sign = chars[i] == "-" ? -1 : 1
            guard let oh = num(i + 1, 2), i + 3 < chars.count, chars[i + 3] == ":", let om = num(i + 4, 2) else { return nil }
            offset = sign * (oh * 3600 + om * 60)
            i += 6
        } else {
            return nil
        }
        guard i == chars.count else { return nil }
        let seconds = day.epochDay * 86_400 + Int64(h * 3600 + m * 60 + s - offset)
        return Instant(epochMilliseconds: seconds * 1000 + Int64(millis))
    }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let value = Instant.parse(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not an instant: \(text)"))
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// A calendar day without a zone (`java.time.LocalDate`). Text form `2026-03-12`, which sorts correctly as text.
public struct LocalDate: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    /// Nil for a day that doesn't exist (`2026-02-30`).
    public init?(year: Int, month: Int, day: Int) {
        guard (1...12).contains(month), day >= 1, day <= LocalDate.lengthOfMonth(year: year, month: month) else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// Days since 1970-01-01 (Howard Hinnant's `civil_from_days`).
    public init(epochDay: Int64) {
        let z = epochDay + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        year = Int(yoe + era * 400 + (m <= 2 ? 1 : 0))
        month = Int(m)
        day = Int(d)
    }

    public var epochDay: Int64 {
        let y = Int64(month <= 2 ? year - 1 : year)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = Int64(month > 2 ? month - 3 : month + 9)
        let doy = (153 * mp + 2) / 5 + Int64(day) - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    public static func lengthOfMonth(year: Int, month: Int) -> Int {
        switch month {
        case 2: return isLeap(year) ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    public static func isLeap(_ year: Int) -> Bool { (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 }

    public func plus(days: Int64) -> LocalDate { LocalDate(epochDay: epochDay + days) }
    public func minus(days: Int64) -> LocalDate { plus(days: -days) }

    public func isBefore(_ other: LocalDate) -> Bool { self < other }
    public func isAfter(_ other: LocalDate) -> Bool { self > other }

    /// Midnight UTC of this day.
    public var startOfDayUTC: Instant { Instant(epochSeconds: epochDay * 86_400) }

    public var yearMonth: YearMonth { YearMonth(year: year, month: month)! }

    public static func < (a: LocalDate, b: LocalDate) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    public var description: String { "\(padYear(year))-\(pad(month, 2))-\(pad(day, 2))" }

    /// Strict `yyyy-MM-dd`, as `LocalDate.parse` reads it.
    public static func parse(_ text: String) -> LocalDate? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        return LocalDate(year: y, month: m, day: d)
    }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let value = LocalDate.parse(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a date: \(text)"))
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// A calendar month (`java.time.YearMonth`), text form `2026-11`.
public struct YearMonth: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    public let year: Int
    public let month: Int

    public init?(year: Int, month: Int) {
        guard (1...12).contains(month) else { return nil }
        self.year = year
        self.month = month
    }

    public var lengthOfMonth: Int { LocalDate.lengthOfMonth(year: year, month: month) }

    /// Nil for a day outside the month.
    public func atDay(_ day: Int) -> LocalDate? { LocalDate(year: year, month: month, day: day) }

    public var firstDay: LocalDate { atDay(1)! }

    public func plus(months: Int) -> YearMonth {
        let total = year * 12 + (month - 1) + months
        return YearMonth(year: Int(floorDiv(Int64(total), 12)), month: Int(floorMod(Int64(total), 12)) + 1)!
    }

    public func minus(months: Int) -> YearMonth { plus(months: -months) }

    public static func < (a: YearMonth, b: YearMonth) -> Bool { (a.year, a.month) < (b.year, b.month) }

    public var description: String { "\(padYear(year))-\(pad(month, 2))" }

    public static func parse(_ text: String) -> YearMonth? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 4, parts[1].count == 2,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let y = Int(parts[0]), let m = Int(parts[1]) else { return nil }
        return YearMonth(year: y, month: m)
    }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let value = YearMonth.parse(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a month: \(text)"))
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
    let q = a / b
    return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
}

func floorMod(_ a: Int64, _ b: Int64) -> Int64 { a - floorDiv(a, b) * b }

func pad(_ value: Int, _ width: Int) -> String {
    let s = String(value)
    return s.count >= width ? s : String(repeating: "0", count: width - s.count) + s
}

private func padYear(_ year: Int) -> String { year < 0 ? "-" + pad(-year, 4) : pad(year, 4) }
