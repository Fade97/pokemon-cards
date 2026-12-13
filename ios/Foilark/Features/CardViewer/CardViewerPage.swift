// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation

/// One image in the `CardViewer` (#166, Android `CardViewerImage`): the official card art or one of the user's own
/// photos of a copy.
struct CardViewerPage: Sendable, Hashable, Identifiable {
    /// What the image loader loads: the CDN image or the photo of a copy.
    var source: CardImageSource
    /// The short name in the viewer's bar, e.g. "Card image" or "Your photo, 1× Holo, NM".
    var label: String
    /// What VoiceOver says for the image.
    var description: String
    /// Stable per image, e.g. `official` or `photo:<uuid>`.
    var key: String
    /// The user's own photo, stored on the device: when it fails, a connection is not the reason.
    var ownPhoto: Bool
    /// The simulated light drawn over this image (#167, ADR 0015); only for the official art of a print the user owns
    /// as Holo or Reverse Holo, never for own photos.
    var foil: FoilFinish?

    var id: String { key }

    init(source: CardImageSource, label: String, description: String, key: String? = nil, ownPhoto: Bool = false, foil: FoilFinish? = nil) {
        self.source = source
        self.label = label
        self.description = description
        self.key = key ?? Self.defaultKey(for: source)
        self.ownPhoto = ownPhoto
        // ADR 0015: the user's own photos stay as taken.
        self.foil = ownPhoto ? nil : foil
    }

    private static func defaultKey(for source: CardImageSource) -> String {
        switch source {
        case .cdn(let url): url.absoluteString
        case .ownPhoto(let uuid): "photo:" + uuid
        case .placeholder: "placeholder"
        }
    }
}

/// What a screen asks the viewer to show: its pages and the one to open on. Present it with `.cardViewer(_:)`.
struct CardViewerPresentation: Identifiable, Hashable, Sendable {
    let id: UUID
    var images: [CardViewerPage]
    var initialPage: Int

    init(images: [CardViewerPage], initialPage: Int = 0) {
        id = UUID()
        self.images = images
        self.initialPage = initialPage
    }
}

/// How one page's image is doing.
enum ViewerImageLoad: Sendable {
    case loading
    case loaded(DecodedImage)
    case failed

    var image: DecodedImage? {
        if case .loaded(let image) = self { return image }
        return nil
    }

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }

    /// The image's size in pixels, which the zoom bounds need; nil until it has loaded.
    var intrinsicSize: CGSize? {
        image.map { CGSize(width: $0.cgImage.width, height: $0.cgImage.height) }
    }
}
