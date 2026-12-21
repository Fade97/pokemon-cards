// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// RFC 1952 container for RFC 1951 DEFLATE, shared by Linux and Apple builds.
enum Gzip {
    static func decode(_ data: Data) throws -> Data {
        var input = DeflateBits(bytes: Array(data))
        var output: [UInt8] = []
        repeat {
            let headerStart = input.offset
            guard try input.read(16) == 0x8b1f, try input.read(8) == 8 else {
                throw PackIntegrityException("invalid gzip header")
            }
            let flags = try input.read(8)
            guard flags & 0xe0 == 0 else { throw PackIntegrityException("invalid gzip flags") }
            try input.skipBytes(6) // MTIME, XFL and OS
            if flags & 4 != 0 {
                let extraLength = try input.read(16)
                try input.skipBytes(extraLength)
            }
            for flag in [8, 16] where flags & flag != 0 {
                while try input.read(8) != 0 {}
            }
            if flags & 2 != 0 {
                let headerCRC = crc32(input.bytes[headerStart..<input.offset])
                guard try input.read(16) == Int(headerCRC & 0xffff) else {
                    throw PackIntegrityException("gzip header checksum differs")
                }
            }
            let start = output.count
            var last = false
            while !last {
                last = try input.read(1) == 1
                switch try input.read(2) {
                case 0:
                    input.alignToByte()
                    let length = try input.read(16)
                    guard try input.read(16) == length ^ 0xffff else {
                        throw PackIntegrityException("invalid stored DEFLATE block length")
                    }
                    let offset = input.offset
                    try input.skipBytes(length)
                    output.append(contentsOf: input.bytes[offset..<input.offset])
                case 1:
                    try expand(&input, output: &output, start: start, codes: fixedCodes)
                case 2:
                    let codes = try dynamicCodes(&input)
                    try expand(&input, output: &output, start: start, codes: codes)
                default:
                    throw PackIntegrityException("reserved DEFLATE block type")
                }
            }
            input.alignToByte()
            let expectedCRC = try input.read(32)
            let expectedSize = try input.read(32)
            guard UInt32(truncatingIfNeeded: output.count - start) == UInt32(expectedSize),
                  crc32(output[start...]) == UInt32(expectedCRC) else {
                throw PackIntegrityException("gzip data checksum or length differs")
            }
        } while input.offset < input.bytes.count
        return Data(output)
    }

    /// Creates a gzip member with stored DEFLATE blocks for locally rewritten card metadata.
    static func encodeStored(_ data: Data) -> Data {
        var gzip = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 255])
        var offset = data.startIndex
        repeat {
            let size = min(data.endIndex - offset, 65_535)
            let end = offset + size
            gzip.append(end == data.endIndex ? 1 : 0)
            appendLE(UInt16(size), to: &gzip)
            appendLE(~UInt16(size), to: &gzip)
            gzip.append(contentsOf: data[offset..<end])
            offset = end
        } while offset < data.endIndex
        appendLE(crc32(data), to: &gzip)
        appendLE(UInt32(truncatingIfNeeded: data.count), to: &gzip)
        return gzip
    }

    private static func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    private static let crcTable: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 0 ? 0 : 0xedb88320) }
        return crc
    }

    private static func crc32(_ bytes: some Sequence<UInt8>) -> UInt32 {
        ~bytes.reduce(UInt32.max) { crc, byte in
            (crc >> 8) ^ crcTable[Int((crc ^ UInt32(byte)) & 0xff)]
        }
    }

    private typealias Codes = (literals: Huffman, distances: Huffman)
    private static let fixedCodes: Codes = {
        let lengths = (0..<288).map { symbol in
            switch symbol {
            case 0...143: 8
            case 144...255: 9
            case 256...279: 7
            default: 8
            }
        }
        // RFC 1951 assigns these two fixed, complete trees.
        return (try! Huffman(lengths), try! Huffman(Array(repeating: 5, count: 32)))
    }()

    private static func dynamicCodes(_ input: inout DeflateBits) throws -> Codes {
        let literalCount = try input.read(5) + 257
        let distanceCount = try input.read(5) + 1
        let codeCount = try input.read(4) + 4
        let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
        var lengths = Array(repeating: 0, count: order.count)
        for symbol in order.prefix(codeCount) { lengths[symbol] = try input.read(3) }
        let codes = try Huffman(lengths)
        let total = literalCount + distanceCount
        lengths.removeAll(keepingCapacity: true)
        while lengths.count < total {
            let symbol = try codes.symbol(&input)
            let length: Int
            let count: Int
            switch symbol {
            case 16:
                guard let previous = lengths.last else {
                    throw PackIntegrityException("DEFLATE repeat before first code length")
                }
                length = previous
                count = try input.read(2) + 3
            case 17:
                length = 0
                count = try input.read(3) + 3
            case 18:
                length = 0
                count = try input.read(7) + 11
            default:
                length = symbol
                count = 1
            }
            guard count <= total - lengths.count else {
                throw PackIntegrityException("too many DEFLATE code lengths")
            }
            lengths.append(contentsOf: repeatElement(length, count: count))
        }
        guard lengths[256] != 0 else { throw PackIntegrityException("missing DEFLATE end code") }
        return (try Huffman(Array(lengths.prefix(literalCount))), try Huffman(Array(lengths.dropFirst(literalCount))))
    }

    private static let lengthBase = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
    ]
    private static let distanceBase = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
        4097, 6145, 8193, 12289, 16385, 24577,
    ]

    private static func expand(_ input: inout DeflateBits, output: inout [UInt8], start: Int, codes: Codes) throws {
        while true {
            let symbol = try codes.literals.symbol(&input)
            if symbol == 256 { return }
            if symbol < 256 {
                output.append(UInt8(symbol))
                continue
            }
            let index = symbol - 257
            guard lengthBase.indices.contains(index) else { throw PackIntegrityException("invalid DEFLATE length code") }
            let length = try lengthBase[index] + input.read(index == 28 ? 0 : max(0, index / 4 - 1))
            let distanceCode = try codes.distances.symbol(&input)
            guard distanceBase.indices.contains(distanceCode) else {
                throw PackIntegrityException("invalid DEFLATE distance code")
            }
            let distance = try distanceBase[distanceCode] + input.read(max(0, distanceCode / 2 - 1))
            guard distance <= output.count - start else {
                throw PackIntegrityException("DEFLATE distance before start of member")
            }
            for _ in 0..<length { output.append(output[output.count - distance]) }
        }
    }
}

private struct DeflateBits {
    let bytes: [UInt8]
    private(set) var offset = 0
    private var bitOffset = 0

    init(bytes: [UInt8]) { self.bytes = bytes }

    mutating func read(_ count: Int) throws -> Int {
        var value = 0
        var consumed = 0
        while consumed < count {
            guard offset < bytes.count else { throw PackIntegrityException("truncated gzip data") }
            let take = min(8 - bitOffset, count - consumed)
            value |= ((Int(bytes[offset]) >> bitOffset) & ((1 << take) - 1)) << consumed
            bitOffset += take
            consumed += take
            if bitOffset == 8 { alignToByte() }
        }
        return value
    }

    mutating func alignToByte() {
        if bitOffset != 0 {
            offset += 1
            bitOffset = 0
        }
    }

    mutating func skipBytes(_ count: Int) throws {
        guard count <= bytes.count - offset else { throw PackIntegrityException("truncated gzip data") }
        offset += count
    }
}

private struct Huffman {
    // At a given length, codes occupy a contiguous range in canonical symbol order.
    private let firstCode: [Int]
    private let firstSymbol: [Int]
    private let counts: [Int]
    private let symbols: [Int]

    init(_ lengths: [Int]) throws {
        let maxLength = lengths.max() ?? 0
        var counts = Array(repeating: 0, count: maxLength + 1)
        for length in lengths where length > 0 { counts[length] += 1 }
        var firstCode = counts.map { _ in 0 }
        var firstSymbol = firstCode
        for length in counts.indices.dropFirst() {
            firstCode[length] = (firstCode[length - 1] + counts[length - 1]) << 1
            firstSymbol[length] = firstSymbol[length - 1] + counts[length - 1]
            guard firstCode[length] + counts[length] <= 1 << length else {
                throw PackIntegrityException("oversubscribed DEFLATE code tree")
            }
        }
        self.firstCode = firstCode
        self.firstSymbol = firstSymbol
        self.counts = counts
        self.symbols = lengths.indices.filter { lengths[$0] > 0 }.sorted { lengths[$0] < lengths[$1] }
    }

    func symbol(_ input: inout DeflateBits) throws -> Int {
        var code = 0
        for length in counts.indices.dropFirst() {
            code = try (code << 1) | input.read(1)
            let offset = code - firstCode[length]
            if (0..<counts[length]).contains(offset) { return symbols[firstSymbol[length] + offset] }
        }
        throw PackIntegrityException("invalid DEFLATE symbol")
    }
}
