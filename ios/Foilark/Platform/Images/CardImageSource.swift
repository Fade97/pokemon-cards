// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// Which image a card face shows (Android `cardImageModel` in `ui/components/CardImage.kt`): the user's own photo when
/// they prefer it or the CDN has none (ADR 0009), else the TCGdex CDN image, else nothing, which the UI draws as the
/// numbered placeholder. There is no third source: a card without an `imageUrl` never gets a guessed URL.
enum CardImageSource: Sendable, Hashable {
    /// The photo of this copy in the `ScanImageStore`.
    case ownPhoto(copyUuid: String)
    /// The catalog image.
    case cdn(URL)
    /// Nothing to load: the placeholder stays.
    case placeholder

    /// `cardImageModel`: `imageBase` is the card's `imageUrl`; `ownPhotoCopyUuid` the copy whose photo may stand in.
    static func choose(
        imageBase: String?,
        ownPhotoCopyUuid: String?,
        preferOwnPhoto: Bool,
        quality: ImageQuality
    ) -> CardImageSource {
        let cdn = cardImageUrl(imageBase, quality: quality).flatMap { URL(string: $0) }
        if let ownPhotoCopyUuid, preferOwnPhoto || cdn == nil {
            return .ownPhoto(copyUuid: ownPhotoCopyUuid)
        }
        if let cdn { return .cdn(cdn) }
        return .placeholder
    }
}

/// Which copies have an own photo, and whether the user prefers those photos over the CDN images (Android
/// `OwnPhotos`). Android keeps a `File` per copy; here the uuid is enough, the `ImageCache` finds the bytes.
struct OwnPhotos: Sendable, Equatable {
    var copyUuids: Set<String> = []
    var preferOwn = false

    init(copyUuids: Set<String> = [], preferOwn: Bool = false) {
        self.copyUuids = copyUuids
        self.preferOwn = preferOwn
    }

    /// The uuid of the first of `copies` (best first) that has a photo.
    func firstOf(_ copies: [String]) -> String? { copies.first { copyUuids.contains($0) } }

    func of(_ copyUuid: String) -> String? { copyUuids.contains(copyUuid) ? copyUuid : nil }

    /// The source for a card whose copies are `copies`: the first copy with a photo may replace the CDN image.
    func source(imageBase: String?, copies: [String], quality: ImageQuality) -> CardImageSource {
        CardImageSource.choose(imageBase: imageBase, ownPhotoCopyUuid: firstOf(copies), preferOwnPhoto: preferOwn, quality: quality)
    }
}
