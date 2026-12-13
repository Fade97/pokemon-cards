// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The decoded crops of the review queue, by file. A crop is a rectified card JPEG of about 1000 px; the list and the
/// comparison dialog show the same decoded picture at their own sizes, so one entry per file is enough. The cache is
/// read synchronously by the view, so a crop that is already there is on the first frame (and in a screenshot, where no
/// `.task` runs); `load` fills it from a background task.
final class CropImageCache: @unchecked Sendable {
    static let shared = CropImageCache()

    private let lock = NSLock()
    private var images: [URL: DecodedImage] = [:]
    private var order: [URL] = []
    private let limit = 24

    func image(for url: URL) -> DecodedImage? { lock.withLock { images[url] } }

    /// Decodes `url` (at most `maxPixelSize` on the long side) off the main thread and remembers it. Nil for a missing
    /// or broken file, which the view shows as an empty card shape.
    func load(_ url: URL, maxPixelSize: Int = 1200) async -> DecodedImage? {
        if let cached = image(for: url) { return cached }
        let decoded = await Task.detached(priority: .userInitiated) { () -> DecodedImage? in
            guard let data = try? Data(contentsOf: url), let cgImage = ImageCodec.downsample(data, maxPixelSize: maxPixelSize) else {
                return nil
            }
            return DecodedImage(cgImage: cgImage)
        }.value
        if let decoded { remember(decoded, for: url) }
        return decoded
    }

    private func remember(_ image: DecodedImage, for url: URL) {
        lock.withLock {
            if images[url] == nil { order.append(url) }
            images[url] = image
            while order.count > limit {
                images[order.removeFirst()] = nil
            }
        }
    }
}

/// The user's scan of a card: the crop JPEG of a review item, in a 63 × 88 frame, filling it (Android
/// `ContentScale.Crop`) or fitted into it (`ContentScale.Fit`). Decorative; the caller labels it.
struct CropImageView: View {
    let url: URL
    var fill = true

    @State private var loaded: (url: URL, image: DecodedImage)?

    var body: some View {
        let image = CropImageCache.shared.image(for: url) ?? (loaded?.url == url ? loaded?.image : nil)
        Pearl.surfaceVariant
            .aspectRatio(cardAspect, contentMode: .fit)
            .overlay {
                if let image {
                    Image(decorative: image.cgImage, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: fill ? .fill : .fit)
                }
            }
            .clipped()
            .task(id: url) {
                if CropImageCache.shared.image(for: url) == nil, let image = await CropImageCache.shared.load(url) {
                    loaded = (url, image)
                }
            }
            .accessibilityHidden(true)
    }
}
