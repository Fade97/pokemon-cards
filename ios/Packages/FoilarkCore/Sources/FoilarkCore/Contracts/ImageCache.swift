// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// TCGdex serves each card image in two sizes below its base URL (ADR 0009). Android `data/images/CardImages.kt`.
public enum ImageQuality: String, Sendable, Hashable, CaseIterable {
    /// ~245 px wide; grids and lists.
    case low = "low.webp"
    /// ~600 px wide; the card detail screen.
    case high = "high.webp"

    public var file: String { rawValue }
}

/// The CDN URL of a card image. `base` is the card's `imageUrl` from TCGdex, e.g.
/// `https://assets.tcgdex.net/en/sv/sv03.5/025`; TCGdex leaves it out for cards without an image (many JP cards).
public func cardImageUrl(_ base: String?, quality: ImageQuality) -> String? {
    guard var trimmed = base?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
    while trimmed.hasSuffix("/") { trimmed.removeLast() }
    return trimmed.isEmpty ? nil : "\(trimmed)/\(quality.file)"
}

/// Card images and the user's own photos of copies. Android splits this into Coil's disk cache for TCGdex images and
/// `ScanImageStore` for photos; iOS implements both behind this protocol (URLSession + a disk cache). Bytes stay
/// encoded (WebP/JPEG); decoding is the UI's job, so this stays Foundation-only.
public protocol ImageCache: Sendable {
    /// A catalog image (`cardImageUrl`), from the disk cache or downloaded once. Throws when offline and not cached.
    func cardImage(url: String) async throws -> Data

    /// The cached bytes only, without a download.
    func cachedCardImage(url: String) async -> Data?

    /// Uuids of the copies that have their own photo; lists pick images without touching the disk per row.
    func observeCopiesWithPhoto() -> AsyncStream<Set<String>>

    /// The own photo of a copy (`<uuid>.jpg`), or nil. Photos stay on the device: no backup, export or sync.
    func scan(copyUuid: String) async -> Data?

    /// Stores `jpeg` as the photo of `copyUuid`, replacing an older one atomically.
    func saveScan(copyUuid: String, jpeg: Data) async throws

    /// Deletes the photo of a deleted copy.
    func deleteScan(copyUuid: String) async throws
}
