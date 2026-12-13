// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// A JSON value with object keys in file order, as Android's `org.json.JSONObject` keeps them. Order matters where the
/// Kotlin code takes the first of several keys (TCGplayer sub-types that map to the same printing), and for writing a
/// backup in the same layout as Android. Foundation's `JSONSerialization` loses the order, hence this small type.
public enum JSONValue: Sendable, Hashable {
    case null
    case bool(Bool)
    /// Numbers keep their text, so `1.005` and large ids survive exactly.
    case number(String)
    case string(String)
    case array([JSONValue])
    case object(JSONObject)

    public static func int(_ value: Int64) -> JSONValue { .number(String(value)) }
    public static func int(_ value: Int) -> JSONValue { .number(String(value)) }

    public var objectValue: JSONObject? { if case let .object(o) = self { return o } else { return nil } }
    public var arrayValue: [JSONValue]? { if case let .array(a) = self { return a } else { return nil } }
    public var isNull: Bool { self == .null }

    /// org.json `getString` / `optString` coercion: strings as they are, numbers and booleans as their text.
    public var stringValue: String? {
        switch self {
        case let .string(s): return s
        case let .number(n): return n
        case let .bool(b): return b ? "true" : "false"
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case let .number(n): return Double(n)
        case let .string(s): return Double(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    /// org.json `optLong`/`getLong`: a number (truncated toward zero) or a numeric string.
    public var int64Value: Int64? {
        switch self {
        case let .number(n): return Int64(n) ?? Double(n).flatMap { $0.isFinite ? Int64(exactly: $0.rounded(.towardZero)) : nil }
        case let .string(s): return Int64(s) ?? Double(s).flatMap { $0.isFinite ? Int64(exactly: $0.rounded(.towardZero)) : nil }
        default: return nil
        }
    }

    public var boolValue: Bool? {
        switch self {
        case let .bool(b): return b
        case let .string(s) where s.lowercased() == "true": return true
        case let .string(s) where s.lowercased() == "false": return false
        default: return nil
        }
    }
}

/// An ordered JSON object.
public struct JSONObject: Sendable, Hashable {
    public private(set) var entries: [(key: String, value: JSONValue)]

    public init(_ entries: [(String, JSONValue)] = []) {
        self.entries = []
        for (key, value) in entries { self[key] = value }
    }

    public var keys: [String] { entries.map(\.key) }

    public subscript(key: String) -> JSONValue? {
        get { entries.first { $0.key == key }?.value }
        set {
            if let index = entries.firstIndex(where: { $0.key == key }) {
                if let newValue { entries[index].value = newValue } else { entries.remove(at: index) }
            } else if let newValue {
                entries.append((key, newValue))
            }
        }
    }

    /// org.json `put`.
    public mutating func put(_ key: String, _ value: JSONValue) { self[key] = value }

    /// org.json `putOpt`: nothing for nil.
    public mutating func putOpt(_ key: String, _ value: String?) { if let value { self[key] = .string(value) } }
    public mutating func putOpt(_ key: String, _ value: Int64?) { if let value { self[key] = .int(value) } }

    /// org.json `isNull`: missing or JSON null.
    public func isNull(_ key: String) -> Bool { self[key] == nil || self[key] == .null }
    public func has(_ key: String) -> Bool { self[key] != nil }

    public func object(_ key: String) -> JSONObject? { self[key]?.objectValue }
    public func array(_ key: String) -> [JSONValue]? { self[key]?.arrayValue }

    /// org.json `optString(key)` + "null or empty is none" (`optStringOrNull` in Backup.kt).
    public func stringOrNil(_ key: String) -> String? {
        guard !isNull(key), let s = self[key]?.stringValue, !s.isEmpty else { return nil }
        return s
    }

    public static func == (a: JSONObject, b: JSONObject) -> Bool {
        a.entries.count == b.entries.count && zip(a.entries, b.entries).allSatisfy { $0.key == $1.key && $0.value == $1.value }
    }

    public func hash(into hasher: inout Hasher) {
        for entry in entries {
            hasher.combine(entry.key)
            hasher.combine(entry.value)
        }
    }
}

public struct JSONParseError: Error, Sendable, CustomStringConvertible {
    public let message: String
    public var description: String { message }
}

extension JSONValue {
    /// Parses RFC 8259 JSON. As Android's `JSONTokener`, a leading byte order mark is skipped and duplicate keys keep
    /// the last value.
    public static func parse(_ text: String) throws -> JSONValue {
        var scalars = Array(text.unicodeScalars)
        if scalars.first == "\u{FEFF}" { scalars.removeFirst() }
        var parser = JSONParser(scalars: scalars)
        parser.skipWhitespace()
        let value = try parser.value()
        parser.skipWhitespace()
        guard parser.atEnd else { throw parser.error("Unexpected text after the JSON value") }
        return value
    }

    /// The text as Android's org.json `toString(indentFactor)` writes it (`toString(2)` for backups), or compact for 0.
    public func serialized(indent: Int = 0) -> String {
        var out = ""
        write(&out, indent: indent, level: 0)
        return out
    }

    private func write(_ out: inout String, indent: Int, level: Int) {
        switch self {
        case .null: out += "null"
        case let .bool(b): out += b ? "true" : "false"
        case let .number(n): out += n
        case let .string(s): out += jsonQuote(s)
        case let .array(items):
            if items.isEmpty { out += "[]"; return }
            out += "["
            for (i, item) in items.enumerated() {
                if i > 0 { out += "," }
                if indent > 0 { out += "\n" + String(repeating: " ", count: indent * (level + 1)) }
                item.write(&out, indent: indent, level: level + 1)
            }
            if indent > 0 { out += "\n" + String(repeating: " ", count: indent * level) }
            out += "]"
        case let .object(object):
            if object.entries.isEmpty { out += "{}"; return }
            out += "{"
            for (i, entry) in object.entries.enumerated() {
                if i > 0 { out += "," }
                if indent > 0 { out += "\n" + String(repeating: " ", count: indent * (level + 1)) }
                out += jsonQuote(entry.key) + (indent > 0 ? ": " : ":")
                entry.value.write(&out, indent: indent, level: level + 1)
            }
            if indent > 0 { out += "\n" + String(repeating: " ", count: indent * level) }
            out += "}"
        }
    }
}

/// Android's `org.json` string escaping (libcore `JSONStringer.string`), which backups on the phone are written with:
/// quotes, backslashes and every `/` are escaped, control characters below U+0020 as `\b \t \n \f \r` or `\u00XX`,
/// everything else literal.
func jsonQuote(_ s: String) -> String {
    var out = "\""
    for c in s.unicodeScalars {
        switch c {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "/": out += "\\/"
        case "\u{08}": out += "\\b"
        case "\t": out += "\\t"
        case "\n": out += "\\n"
        case "\u{0C}": out += "\\f"
        case "\r": out += "\\r"
        default:
            if c.value < 0x20 {
                out += "\\u" + pad4Hex(c.value)
            } else {
                out.unicodeScalars.append(c)
            }
        }
    }
    return out + "\""
}

private func pad4Hex(_ v: UInt32) -> String {
    let hex = String(v, radix: 16)
    return String(repeating: "0", count: max(0, 4 - hex.count)) + hex
}

private struct JSONParser {
    let scalars: [Unicode.Scalar]
    var i = 0

    var atEnd: Bool { i >= scalars.count }

    func error(_ message: String) -> JSONParseError { JSONParseError(message: "\(message) at character \(i)") }

    mutating func skipWhitespace() {
        while i < scalars.count, [" ", "\t", "\n", "\r"].contains(scalars[i]) { i += 1 }
    }

    mutating func value() throws -> JSONValue {
        guard i < scalars.count else { throw error("Unexpected end of JSON") }
        switch scalars[i] {
        case "{": return try object()
        case "[": return try array()
        case "\"": return .string(try string())
        case "t": try literal("true"); return .bool(true)
        case "f": try literal("false"); return .bool(false)
        case "n": try literal("null"); return .null
        default: return try number()
        }
    }

    mutating func literal(_ word: String) throws {
        for c in word.unicodeScalars {
            guard i < scalars.count, scalars[i] == c else { throw error("Expected \(word)") }
            i += 1
        }
    }

    mutating func object() throws -> JSONValue {
        i += 1
        var object = JSONObject()
        skipWhitespace()
        if i < scalars.count, scalars[i] == "}" { i += 1; return .object(object) }
        while true {
            skipWhitespace()
            guard i < scalars.count, scalars[i] == "\"" else { throw error("Expected a key") }
            let key = try string()
            skipWhitespace()
            guard i < scalars.count, scalars[i] == ":" else { throw error("Expected ':'") }
            i += 1
            skipWhitespace()
            object[key] = try value()
            skipWhitespace()
            guard i < scalars.count else { throw error("Unterminated object") }
            if scalars[i] == "," { i += 1; continue }
            if scalars[i] == "}" { i += 1; return .object(object) }
            throw error("Expected ',' or '}'")
        }
    }

    mutating func array() throws -> JSONValue {
        i += 1
        var items: [JSONValue] = []
        skipWhitespace()
        if i < scalars.count, scalars[i] == "]" { i += 1; return .array(items) }
        while true {
            skipWhitespace()
            items.append(try value())
            skipWhitespace()
            guard i < scalars.count else { throw error("Unterminated array") }
            if scalars[i] == "," { i += 1; continue }
            if scalars[i] == "]" { i += 1; return .array(items) }
            throw error("Expected ',' or ']'")
        }
    }

    mutating func string() throws -> String {
        i += 1
        var out = String.UnicodeScalarView()
        while i < scalars.count {
            let c = scalars[i]
            i += 1
            if c == "\"" { return String(out) }
            if c == "\\" {
                guard i < scalars.count else { break }
                let e = scalars[i]
                i += 1
                switch e {
                case "\"": out.append("\"")
                case "\\": out.append("\\")
                case "/": out.append("/")
                case "b": out.append("\u{08}")
                case "f": out.append("\u{0C}")
                case "n": out.append("\n")
                case "r": out.append("\r")
                case "t": out.append("\t")
                case "u":
                    var code = try hex4()
                    if (0xD800..<0xDC00).contains(code), i + 1 < scalars.count, scalars[i] == "\\", scalars[i + 1] == "u" {
                        i += 2
                        let low = try hex4()
                        code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                    }
                    out.append(Unicode.Scalar(code) ?? "\u{FFFD}")
                default: throw error("Bad escape")
                }
            } else {
                out.append(c)
            }
        }
        throw error("Unterminated string")
    }

    mutating func hex4() throws -> UInt32 {
        guard i + 4 <= scalars.count, let v = UInt32(String(String.UnicodeScalarView(scalars[i..<(i + 4)])), radix: 16) else {
            throw error("Bad \\u escape")
        }
        i += 4
        return v
    }

    mutating func number() throws -> JSONValue {
        let start = i
        if i < scalars.count, scalars[i] == "-" { i += 1 }
        while i < scalars.count, "0123456789.eE+-".unicodeScalars.contains(scalars[i]) { i += 1 }
        let text = String(String.UnicodeScalarView(scalars[start..<i]))
        guard !text.isEmpty, Double(text) != nil else { throw error("Bad value") }
        return .number(text)
    }
}
