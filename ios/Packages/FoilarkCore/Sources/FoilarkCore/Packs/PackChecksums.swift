// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

public struct PackIntegrityException: Error, Equatable, LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }

    public init(_ message: String) { self.message = message }
}

public enum PackChecksums {
    public static func sha256Hex(_ bytes: Data) -> String {
        var hash = PackSHA256()
        hash.update(bytes)
        return hash.finalize()
    }

    /// Streams a file of any size without copying its entire content into memory.
    public static func sha256Hex(file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = PackSHA256()
        while let chunk = try handle.read(upToCount: PackSHA256.fileChunkSize), !chunk.isEmpty {
            hash.update(chunk)
        }
        return hash.finalize()
    }

    public static func verify(file: String, bytes: Data, expected: String?) throws {
        guard let checksum = expected?.trimmingCharacters(in: .whitespacesAndNewlines), !checksum.isEmpty else {
            throw PackIntegrityException("meta.json has no checksum for \(file)")
        }
        let actual = sha256Hex(bytes)
        guard actual == checksum.lowercased() else {
            throw PackIntegrityException("\(file) is damaged or from another pack: SHA-256 \(actual), meta.json says \(checksum)")
        }
    }
}

#if canImport(CryptoKit)
private struct PackSHA256 {
    // Keep the model loader's previous read size for CryptoKit.
    static let fileChunkSize = 1 << 20

    private var hash = SHA256()

    mutating func update(_ data: Data) { hash.update(data: data) }

    func finalize() -> String { hash.finalize().map { String(format: "%02x", $0) }.joined() }
}
#else
/// SHA-256 as specified in FIPS 180-4, with a reusable schedule and one partial block.
private struct PackSHA256 {
    static let fileChunkSize = 1 << 16

    private static let roundConstants: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]
    private var state: [UInt32] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ]
    private var schedule = [UInt32](repeating: 0, count: 64)
    private var tail = Data()
    private var byteCount: UInt64 = 0

    mutating func update(_ data: Data) {
        byteCount &+= UInt64(data.count)
        data.withUnsafeBytes { bytes in
            var offset = 0
            if !tail.isEmpty {
                offset = min(64 - tail.count, bytes.count)
                tail.append(contentsOf: bytes.prefix(offset))
                if tail.count == 64 {
                    let block = tail
                    tail.removeAll(keepingCapacity: true)
                    block.withUnsafeBytes { compress($0, at: 0) }
                }
            }
            while bytes.count - offset >= 64 {
                compress(bytes, at: offset)
                offset += 64
            }
            tail.append(contentsOf: bytes.dropFirst(offset))
        }
    }

    mutating func finalize() -> String {
        let bitCount = byteCount &* 8
        var padding = Data([0x80])
        padding.append(contentsOf: repeatElement(0, count: (119 - tail.count) % 64))
        for shift in stride(from: 56, through: 0, by: -8) {
            padding.append(UInt8(truncatingIfNeeded: bitCount >> shift))
        }
        update(padding)
        return state.map { String(format: "%08x", $0) }.joined()
    }

    private func rotate(_ word: UInt32, _ amount: Int) -> UInt32 {
        (word >> amount) | (word << (32 - amount))
    }

    private mutating func compress(_ bytes: UnsafeRawBufferPointer, at offset: Int) {
        for i in 0..<16 {
            schedule[i] = UInt32(bigEndian: bytes.loadUnaligned(fromByteOffset: offset + i * 4, as: UInt32.self))
        }
        for i in 16..<64 {
            let x = schedule[i - 15]
            let y = schedule[i - 2]
            let s0 = rotate(x, 7) ^ rotate(x, 18) ^ (x >> 3)
            let s1 = rotate(y, 17) ^ rotate(y, 19) ^ (y >> 10)
            schedule[i] = schedule[i - 16] &+ s0 &+ schedule[i - 7] &+ s1
        }
        var (a, b, c, d) = (state[0], state[1], state[2], state[3])
        var (e, f, g, h) = (state[4], state[5], state[6], state[7])
        for i in 0..<64 {
            let sum1 = rotate(e, 6) ^ rotate(e, 11) ^ rotate(e, 25)
            let choose = (e & f) ^ (~e & g)
            let t1 = h &+ sum1 &+ choose &+ Self.roundConstants[i] &+ schedule[i]
            let sum0 = rotate(a, 2) ^ rotate(a, 13) ^ rotate(a, 22)
            let majority = (a & b) ^ (a & c) ^ (b & c)
            let t2 = sum0 &+ majority
            (a, b, c, d, e, f, g, h) = (t1 &+ t2, a, b, c, d &+ t1, e, f, g)
        }
        state[0] &+= a
        state[1] &+= b
        state[2] &+= c
        state[3] &+= d
        state[4] &+= e
        state[5] &+= f
        state[6] &+= g
        state[7] &+= h
    }
}
#endif
