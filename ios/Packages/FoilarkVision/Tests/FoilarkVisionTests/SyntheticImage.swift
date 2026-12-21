// SPDX-License-Identifier: GPL-3.0-or-later

/// Deterministic test images without card art: per-channel gradients plus xorshift32 noise, integer maths only.
/// `scripts/make_reference.py` (`synthetic_rgb`) builds the same bytes for the Python reference embeddings.
enum SyntheticImage {
    static func rgb(width: Int, height: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: width * height * 3)
        var seed = UInt32(0x2545F491)
        var i = 0
        for y in 0..<height {
            for x in 0..<width {
                let gradients = [
                    x * 255 / max(width - 1, 1),
                    y * 255 / max(height - 1, 1),
                    (x + y) * 255 / max(width + height - 2, 1),
                ]
                for c in 0..<3 {
                    seed ^= seed << 13
                    seed ^= seed >> 17
                    seed ^= seed << 5
                    let noise = Int((seed >> 8) & 0xFF)
                    out[i] = UInt8((6 * gradients[c] + 4 * noise) / 10)
                    i += 1
                }
            }
        }
        return out
    }
}
