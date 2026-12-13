// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Removes every metadata segment from a JPEG: APP1–APP15 (EXIF, XMP, ICC, maker notes …) and COM. Only APP0 (JFIF,
/// which says how to read the pixels) and the image segments stay. Port of android `JpegMetadata.kt`: an encoder may
/// start adding location or device data one day, and a contributed scan must not carry it (issue #14). The backend
/// strips again on its side; this keeps the bytes off the wire and out of the queue.
enum JpegMetadata {
    enum Failure: Error, Equatable {
        /// Kotlin `IllegalArgumentException("not a JPEG")`.
        case notAJpeg
        case brokenSegment(offset: Int)
        case truncated
    }

    private static let soi: UInt8 = 0xD8
    private static let sos: UInt8 = 0xDA
    private static let com: UInt8 = 0xFE
    private static let app0: UInt8 = 0xE0
    private static let app15: UInt8 = 0xEF

    /// The JPEG without metadata; throws for bytes that are not a well-formed JPEG.
    static func strip(_ jpeg: Data) throws -> Data {
        let bytes = [UInt8](jpeg)
        guard bytes.count >= 4, bytes[0] == 0xFF, bytes[1] == soi else { throw Failure.notAJpeg }
        var out = Array(bytes[0..<2])
        out.reserveCapacity(bytes.count)
        var i = 2
        while i < bytes.count {
            guard try byte(bytes, i) == 0xFF else { throw Failure.brokenSegment(offset: i) }
            var marker = try byte(bytes, i + 1)
            // Fill bytes: any number of 0xFF before a marker.
            var start = i
            while marker == 0xFF {
                start += 1
                marker = try byte(bytes, start + 1)
            }
            if marker == sos {
                // Entropy-coded data up to the end: no metadata can follow that matters here, and markers inside it
                // are not segment boundaries.
                out.append(contentsOf: bytes[start...])
                break
            }
            // Markers without a length (RSTn, TEM) don't occur before SOS in a valid file.
            guard start + 3 < bytes.count else { throw Failure.truncated }
            let length = (Int(bytes[start + 2]) << 8) | Int(bytes[start + 3])
            guard length >= 2, start + 2 + length <= bytes.count else { throw Failure.truncated }
            let isMetadata = marker == com || (marker > app0 && marker <= app15)
            if !isMetadata { out.append(contentsOf: bytes[start..<(start + 2 + length)]) }
            i = start + 2 + length
        }
        return Data(out)
    }

    /// Whether `jpeg` has any segment `strip` would remove.
    static func hasMetadata(_ jpeg: Data) throws -> Bool {
        try strip(jpeg) != jpeg
    }

    private static func byte(_ bytes: [UInt8], _ i: Int) throws -> UInt8 {
        guard i < bytes.count else { throw Failure.truncated }
        return bytes[i]
    }
}
