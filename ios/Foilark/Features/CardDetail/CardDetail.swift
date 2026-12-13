// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// One card: its print in the requested language (or any), all its prints, and the user's copies of it in every
/// language, newest first. Android `data/collections/CardDetail`.
struct CardDetail: Sendable, Hashable {
    var card: CardEntity
    var set: CardSetEntity?
    var prints: [CardEntity]
    var copies: [CopyWithCard]

    /// `CollectionRepository.observeCardDetail`: the print in `language` (`CollectionRules.cardDetailPrint`) with its
    /// set; nil when neither the catalog nor a copy knows the card.
    static func resolve(
        language: String, prints: [CardEntity], copies: [CopyWithCard], set: (String) -> CardSetEntity?
    ) -> CardDetail? {
        guard let card = CollectionRules.cardDetailPrint(language: language, prints: prints, copies: copies) else { return nil }
        return CardDetail(card: card, set: set(card.setId), prints: prints, copies: copies)
    }

    /// The copy whose printing the card detail prices: one in the shown language; nil when none is, so the shown print
    /// is priced as itself (its default printing), never with another language's finish or edition (#250).
    var pricedCopy: OwnedCopyEntity? {
        copies.first { $0.card.language == card.language }?.copy
    }

    /// The finish and edition the card detail prices, charts and alerts: `pricedCopy`'s, else the shown print's default
    /// printing, the only finish it was printed in (a holo-only rare) or Normal, unlimited (#250).
    var pricedPrinting: (finish: Finish, edition: Edition) {
        if let copy = pricedCopy { return (copy.finish, copy.edition) }
        return (CardDetailRules.defaultFinish(card.printings), .unlimited)
    }

    /// Copies of the shown print in its language, and of the same card in the user's other languages.
    var ownedHereAndElsewhere: (here: Int, elsewhere: Int) {
        var here = 0
        var elsewhere = 0
        for item in copies {
            if item.card.language == card.language { here += item.copy.quantity } else { elsewhere += item.copy.quantity }
        }
        return (here, elsewhere)
    }

    /// "003 Venusaur ex, 151": the card as the copy sheet and the viewer name it (`cardTitle`).
    var title: String {
        let number = padCollectorNumber(card.localId, set?.printedTotal)
        return ["\(number) \(card.name)", set?.name].compactMap { $0 }.joined(separator: ", ")
    }

    /// "003/165 Venusaur ex, 151": the number as everywhere else on screen, for the viewer's header (`viewerTitle`).
    var viewerTitle: String {
        let number = numberWithTotal(card.localId, set?.printedTotal)
        return ["\(number) \(card.name)", set?.name].compactMap { $0 }.joined(separator: ", ")
    }
}

/// The rules of the card detail screen that are not storage. Port of the helpers in `CardDetailScreen.kt`,
/// `CardDetailImages.kt` and `CopySheet.kt`.
enum CardDetailRules {
    /// `CopyDefaults.finishFor`: the only finish the card was printed in, else Normal (#143).
    static func defaultFinish(_ printings: Printings?) -> Finish {
        printings?.onlyFinish ?? .normal
    }

    /// `newCopyOf`: a new copy of the shown print with the defaults, not stored yet (id 0).
    static func newCopy(of card: CardEntity) -> OwnedCopyEntity {
        OwnedCopyEntity(cardId: card.id, cardLanguage: card.language, finish: defaultFinish(card.printings), createdAt: .epoch)
    }

    /// "Copy 1", "Copy 2" for copies whose rows would otherwise be identical: same printing and condition, binders,
    /// language and day bought or added (#221). Copies that differ get none. Android `copyOrdinals`.
    static func copyOrdinals(_ copies: [CopyWithCard], memberships: [Int64: [String]], zone: TimeZone = .current) -> [Int64: Int] {
        struct Key: Hashable {
            let quantity: Int
            let finish: Finish
            let edition: Edition
            let condition: Condition?
            let grader: Grader?
            let grade: String?
            let language: String
            let memberships: [String]
            let day: LocalDate
        }
        var order: [Key] = []
        var groups: [Key: [Int64]] = [:]
        for item in copies {
            let copy = item.copy
            let key = Key(
                quantity: copy.quantity, finish: copy.finish, edition: copy.edition, condition: copy.condition,
                grader: copy.grader, grade: copy.grade, language: item.card.language,
                memberships: memberships[copy.id] ?? [], day: copy.purchaseDate ?? copy.createdAt.localDate(in: zone)
            )
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(copy.id)
        }
        var ordinals: [Int64: Int] = [:]
        for key in order {
            guard let ids = groups[key], ids.count > 1 else { continue }
            for (index, id) in ids.enumerated() { ordinals[id] = index + 1 }
        }
        return ordinals
    }

    /// Whether a list row is too narrow for a side column (`isNarrowRow`): its width at the default text size
    /// (`width` / `textScale`) is under 300 pt.
    static func isNarrowRow(width: CGFloat, textScale: CGFloat) -> Bool {
        width / max(textScale, 0.01) < 300
    }
}

// MARK: Images (CardDetailImages.kt)

/// The tilt light over the official art (#167, ADR 0015), Android `FoilFinish`. The light itself is the card viewer's.
enum CardDetailFoil: Sendable, Hashable {
    /// A broad, coloured band: holo cards catch the light in a wide sweep.
    case holo
    /// A narrower, paler band.
    case reverseHolo

    /// The light for a print the user owns in `finishes`: Holo wins over Reverse Holo; Normal and Other get none.
    static func of<S: Sequence>(_ finishes: S) -> CardDetailFoil? where S.Element == Finish {
        let owned = Set(finishes)
        if owned.contains(.holo) { return .holo }
        if owned.contains(.reverseHolo) { return .reverseHolo }
        return nil
    }
}

/// One image of a card detail that the card viewer can show (#166). Android `DetailImage`.
enum DetailImage: Sendable, Hashable {
    /// The official art from the CDN, in high quality, with the tilt light for an owned holo print.
    case official(url: URL, foil: CardDetailFoil?)
    /// The user's own photo of one of their copies.
    case ownPhoto(copy: CopyWithCard)

    var source: CardImageSource {
        switch self {
        case let .official(url, _): .cdn(url)
        case let .ownPhoto(copy): .ownPhoto(copyUuid: copy.copy.uuid)
        }
    }
}

/// The viewer's pages for a card detail and the one the hero shows, which the viewer opens on. `heroIndex` is nil when
/// the hero shows the numbered placeholder (no official art and no photo of a copy in the shown language), so it must
/// not be described as any page (#250). Android `DetailImages`.
struct DetailImages: Sendable, Hashable {
    let images: [DetailImage]
    let heroIndex: Int?

    /// The page of the photo of the copy with `copyUuid`, if it has one.
    func indexOfPhoto(_ copyUuid: String) -> Int? {
        images.firstIndex {
            if case let .ownPhoto(copy) = $0 { return copy.copy.uuid == copyUuid }
            return false
        }
    }

    /// The official art first, then the photo of each copy that has one: copies in the shown language first, as the
    /// hero picks them. The hero shows the first own photo when the user prefers their photos or the CDN has no image;
    /// otherwise the official art. Android `detailImages`.
    static func of(_ detail: CardDetail, photos: OwnPhotos) -> DetailImages {
        let official = cardImageUrl(detail.card.imageUrl, quality: .high).flatMap(URL.init(string:)).map {
            DetailImage.official(url: $0, foil: officialFoil(detail))
        }
        let own: [CopyWithCard] = heroCopyOrder(detail).filter { photos.of($0.copy.uuid) != nil }
        let images = (official.map { [$0] } ?? []) + own.map { DetailImage.ownPhoto(copy: $0) }
        // Only a photo of a copy in the shown language stands in for the print on the hero (#250); others stay pages.
        let heroShowsOwn = own.first?.card.language == detail.card.language && (photos.preferOwn || official == nil)
        let heroIndex: Int? = if official != nil { heroShowsOwn ? 1 : 0 } else if heroShowsOwn { 0 } else { nil }
        return DetailImages(images: images, heroIndex: heroIndex)
    }

    /// The copies in the order the hero looks for a photo: the shown language first, then the rest, each as listed.
    static func heroCopyOrder(_ detail: CardDetail) -> [CopyWithCard] {
        detail.copies.filter { $0.card.language == detail.card.language } + detail.copies.filter { $0.card.language != detail.card.language }
    }

    /// The tilt light over the official art: only when the user owns the shown print (same card, same language) as Holo
    /// or Reverse Holo. Copies in other languages are other prints with their own art.
    static func officialFoil(_ detail: CardDetail) -> CardDetailFoil? {
        CardDetailFoil.of(detail.copies.filter { $0.card.id == detail.card.id && $0.card.language == detail.card.language }.map(\.copy.finish))
    }
}
