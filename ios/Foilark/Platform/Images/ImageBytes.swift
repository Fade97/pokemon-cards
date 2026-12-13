// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// What the bytes of a downloaded card image start with. The CDN serves WebP; JPEG and PNG are accepted too. A
/// captive portal's HTML answer or an error page with status 200 must not end up in the cache for good.
enum ImageBytes {
    static func looksLikeImage(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let b = [UInt8](data.prefix(12))
        let webp = b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 // "RIFF"
            && b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50 // "WEBP"
        let jpeg = b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF
        let png = b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47
        return webp || jpeg || png
    }
}
