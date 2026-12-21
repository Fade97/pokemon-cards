// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

private struct CardImageLoaderKey: EnvironmentKey {
    static let defaultValue: CardImageLoader = .shared
}

extension EnvironmentValues {
    /// The loader `CachedCardImage` uses. The app container sets its own with `.environment(\.cardImageLoader, …)`;
    /// without one, previews and tests get the default caches.
    var cardImageLoader: CardImageLoader {
        get { self[CardImageLoaderKey.self] }
        set { self[CardImageLoaderKey.self] = newValue }
    }
}

/// A card image from the memory → disk → network chain of `CardImageLoader`, replacing `AsyncImage` (which only has
/// the shared `URLCache`, so offline browsing would depend on the CDN's cache headers). Draws `content(image)` where
/// `image` is nil until the picture is there, and stays nil for `.placeholder`, offline-and-uncached and broken files.
/// The picture is decoded at the size of the view, rounded up to steps of 64 px, so scrolling a grid re-uses entries.
struct CachedCardImage<Content: View>: View {
    let source: CardImageSource
    let content: (Image?) -> Content

    @Environment(\.cardImageLoader) private var loader
    @Environment(\.displayScale) private var displayScale
    @State private var decoded: DecodedImage?
    @State private var decodedSource: CardImageSource?
    /// The photo's version (`CardImageLoader.revisions`): a replaced own photo loads again under the same source.
    @State private var revision = 0

    init(source: CardImageSource, @ViewBuilder content: @escaping (Image?) -> Content) {
        self.source = source
        self.content = content
    }

    private struct Request: Hashable {
        let source: CardImageSource
        let pixels: Int
        let revision: Int
    }

    /// The decoded size for a view of `size` points: the long side in pixels, in steps of 64, between 64 and 1200 (the
    /// detail screen's `high.webp` is ~600 px wide, ~840 px tall, and own photos are at most 1200 px).
    nonisolated static func maxPixelSize(for size: CGSize, scale: CGFloat) -> Int {
        let longSide = max(size.width, size.height) * scale
        guard longSide.isFinite, longSide > 0 else { return 0 }
        let steps = (longSide / 64).rounded(.up)
        return Int(min(max(steps * 64, 64), 1200))
    }

    var body: some View {
        GeometryReader { proxy in
            let pixels = Self.maxPixelSize(for: proxy.size, scale: displayScale)
            content(shown.map { Image(decorative: $0.cgImage, scale: displayScale) })
                .frame(width: proxy.size.width, height: proxy.size.height)
                .task(id: Request(source: source, pixels: pixels, revision: revision)) { await load(pixels: pixels) }
        }
        .task(id: source) {
            for await next in loader.revisions(for: source) where next != revision { revision = next }
        }
    }

    /// The loaded image, unless it belongs to another source (a recycled cell shows nothing, not the old card).
    private var shown: DecodedImage? { decodedSource == source ? decoded : nil }

    private func load(pixels: Int) async {
        guard pixels > 0 else { return }
        if let hit = loader.cachedImage(for: source, maxPixelSize: pixels) {
            decoded = hit
            decodedSource = source
            return
        }
        let image = await loader.image(for: source, maxPixelSize: pixels)
        guard !Task.isCancelled else { return }
        decoded = image
        decodedSource = image == nil ? nil : source
    }
}
