// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import FoilarkCore
import Foundation

/// `NSCache` of decoded images, evicting by their bytes. `NSCache` is thread-safe; this wrapper is the one place that
/// vouches for it, so the compiler does not depend on how the SDK annotates `NSCache`.
final class ImageMemoryCache: @unchecked Sendable {
    private final class Box {
        let image: DecodedImage
        init(_ image: DecodedImage) { self.image = image }
    }

    private let cache = NSCache<NSString, Box>()

    init(totalCostLimit: Int) { cache.totalCostLimit = totalCostLimit }

    func image(forKey key: String) -> DecodedImage? { cache.object(forKey: key as NSString)?.image }

    func set(_ image: DecodedImage, forKey key: String) {
        cache.setObject(Box(image), forKey: key as NSString, cost: image.cost)
    }
}

/// Decoded card images for the UI, in front of an `ImageCache` (which holds the encoded bytes): memory (`NSCache`,
/// cost = decoded bytes) → disk cache → CDN. Android's Coil does the same three steps; its memory cache defaults to
/// 25 % of the app's memory class, here a fixed 64 MB, which holds ~700 grid images (245 px wide at 3x).
///
/// Decoding is de-duplicated per image and size, and downsamples to the size the view needs.
final class CardImageLoader: Sendable {
    static let defaultMemoryBytes = 64 * 1024 * 1024

    private let cache: any ImageCache
    private let photoVersions: PhotoVersions
    private let memory: ImageMemoryCache
    private let decodes = Deduplicator<DecodedImage>()

    init(cache: any ImageCache, photoVersions: PhotoVersions = PhotoVersions(), memoryBytes: Int = CardImageLoader.defaultMemoryBytes) {
        self.cache = cache
        self.photoVersions = photoVersions
        memory = ImageMemoryCache(totalCostLimit: memoryBytes)
    }

    convenience init(service: CardImageService, memoryBytes: Int = CardImageLoader.defaultMemoryBytes) {
        self.init(cache: service, photoVersions: service.photoVersions, memoryBytes: memoryBytes)
    }

    /// The app's loader over the default caches. Used by `CachedCardImage` until the container injects its own.
    static let shared = CardImageLoader(service: CardImageService.makeDefault())

    /// The revision of `source`'s bytes: an own photo's version, now and after every replacement; 0 once for anything
    /// else. `CachedCardImage` puts it in its request identity.
    func revisions(for source: CardImageSource) -> AsyncStream<Int> {
        if case .ownPhoto(let uuid) = source { return photoVersions.observe(uuid) }
        let (stream, continuation) = AsyncStream<Int>.makeStream()
        continuation.yield(0)
        continuation.finish()
        return stream
    }

    /// The decoded image if it is in memory right now; lets a recycled list cell show it in its first frame.
    func cachedImage(for source: CardImageSource, maxPixelSize: Int) -> DecodedImage? {
        guard let key = memoryKey(for: source, maxPixelSize: maxPixelSize) else { return nil }
        return memory.image(forKey: key)
    }

    /// The image for `source`, at most `maxPixelSize` px on its long side; nil when there is nothing to show (the
    /// placeholder stays): no source, offline and not cached, a missing file or bytes that don't decode.
    func image(for source: CardImageSource, maxPixelSize: Int) async -> DecodedImage? {
        guard let key = memoryKey(for: source, maxPixelSize: maxPixelSize) else { return nil }
        if let hit = memory.image(forKey: key) { return hit }
        let cache = cache
        let memory = memory
        do {
            return try await decodes.value(for: key) {
                let bytes: Data
                switch source {
                case .cdn(let url): bytes = try await cache.cardImage(url: url.absoluteString)
                case .ownPhoto(let uuid):
                    guard let photo = await cache.scan(copyUuid: uuid) else { throw CardImageError.notAnImage }
                    bytes = photo
                case .placeholder: throw CardImageError.notAnImage
                }
                guard let cgImage = ImageCodec.downsample(bytes, maxPixelSize: maxPixelSize) else { throw CardImageError.notAnImage }
                let decoded = DecodedImage(cgImage: cgImage)
                memory.set(decoded, forKey: key)
                return decoded
            }
        } catch {
            return nil
        }
    }

    private func memoryKey(for source: CardImageSource, maxPixelSize: Int) -> String? {
        guard maxPixelSize > 0 else { return nil }
        switch source {
        case .cdn(let url): return "\(url.absoluteString)@\(maxPixelSize)"
        case .ownPhoto(let uuid): return "own:\(uuid)#\(photoVersions.version(of: uuid))@\(maxPixelSize)"
        case .placeholder: return nil
        }
    }
}
