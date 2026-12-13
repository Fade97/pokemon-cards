// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Width to height of a card (63 × 88 mm).
let cardAspect: CGFloat = 63.0 / 88.0

/// The stand-in for a card without an image (ADR 0010): a muted card shape with its collector number, on a quiet outline
/// so it reads as a card in both themes. The number grows with the shape, so a large placeholder (card detail) still
/// says clearly which card it stands for; small ones (lists, slots) keep the label size.
struct CardPlaceholder: View {
    let localId: String
    let printedTotal: Int?

    init(localId: String, printedTotal: Int?) {
        self.localId = localId
        self.printedTotal = printedTotal
    }

    var body: some View {
        GeometryReader { proxy in
            let shape = RoundedRectangle.pearl(PearlShapes.small)
            ZStack {
                shape.fill(Pearl.surfaceVariant)
                shape.strokeBorder(Pearl.outlineVariant, lineWidth: 1)
                Text(padCollectorNumber(localId, printedTotal))
                    .pearlText(Self.numberStyle(forWidth: proxy.size.width).tabularFigures)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    // A number that grows with the text shrinks to the card instead of being cut ("025" at AX5).
                    .minimumScaleFactor(0.3)
                    .padding(2)
            }
        }
        .aspectRatio(cardAspect, contentMode: .fit)
        .clipShape(RoundedRectangle.pearl(PearlShapes.small))
        .accessibilityHidden(true)
    }

    /// Large placeholders say the number in a headline, small ones in the label size.
    static func numberStyle(forWidth width: CGFloat) -> PearlTextStyle {
        if width >= 140 { return .headlineMedium }
        if width >= 80 { return .titleMedium }
        return .labelMedium
    }
}

/// A card face from an image URL (the TCGdex CDN) or the user's own photo. The numbered placeholder sits underneath, so
/// it shows while loading, offline before the first load, and for cards without an image. `missing` cards are drawn in
/// black and white, as in the set grid's Cards view (ADR 0010). The choice between own photo and CDN image
/// (`cardImageModel` on Android) is `CardImageSource.choose`; the memory and disk cache are `CardImageLoader`'s
/// (`Platform/Images`), which `CachedCardImage` reads from the environment.
struct CardImage: View {
    let source: CardImageSource
    let localId: String
    let printedTotal: Int?
    var missing = false
    @Environment(\.colorScheme) private var colorScheme

    init(source: CardImageSource, localId: String, printedTotal: Int?, missing: Bool = false) {
        self.source = source
        self.localId = localId
        self.printedTotal = printedTotal
        self.missing = missing
    }

    /// A CDN image by URL; nil shows the placeholder only.
    init(url: URL?, localId: String, printedTotal: Int?, missing: Bool = false) {
        self.init(source: url.map(CardImageSource.cdn) ?? .placeholder, localId: localId, printedTotal: printedTotal, missing: missing)
    }

    var body: some View {
        // Fainter on a dark page, where a grey card at the light theme's strength outshone the owned art (#218).
        let missingAlpha = colorScheme == .dark ? 0.4 : 0.55
        let shape = RoundedRectangle.pearl(PearlShapes.small)
        Color.clear
            .aspectRatio(cardAspect, contentMode: .fit)
            .overlay {
                ZStack {
                    CardPlaceholder(localId: localId, printedTotal: printedTotal)
                    if source != .placeholder {
                        CachedCardImage(source: source) { image in
                            if let image {
                                ZStack {
                                    // Once the image is in, the placeholder goes: under a faded missing card its number
                                    // showed through the art (#218). The plain card colour stays behind the faded image.
                                    if missing { Pearl.surfaceVariant }
                                    image
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .grayscale(missing ? 1 : 0)
                                        .opacity(missing ? missingAlpha : 1)
                                }
                                .background(Pearl.surfaceVariant)
                            } else {
                                Color.clear
                            }
                        }
                    }
                }
            }
            .clipShape(shape)
            // The surrounding row or slot describes the card; the image adds nothing for screen readers.
            .accessibilityHidden(true)
    }
}
