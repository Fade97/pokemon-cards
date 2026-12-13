// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The card detail's built texts: copy descriptions and lines, the owned line, the copies heading. Port of the
/// helpers in `ui/collections/CopyLabels.kt` and `CardDetailScreen.kt`, in an enum of their own so they don't clash
/// with other features' helpers.
enum CardDetailLabels {
    static func finish(_ finish: Finish) -> String {
        switch finish {
        case .normal: PriceLabels.string("finish_normal")
        case .holo: PriceLabels.string("finish_holo")
        case .reverseHolo: PriceLabels.string("finish_reverse_holo")
        case .other: PriceLabels.string("finish_other")
        }
    }

    static func edition(_ edition: Edition) -> String {
        switch edition {
        case .unlimited: PriceLabels.string("edition_unlimited")
        case .firstEdition: PriceLabels.string("edition_first")
        case .shadowless: PriceLabels.string("edition_shadowless")
        }
    }

    /// In full words everywhere ("Lightly played"), as Review has them: "LP" was read out as letters (#218).
    static func condition(_ condition: Condition) -> String {
        switch condition {
        case .nearMint: PriceLabels.string("review_condition_nm")
        case .lightlyPlayed: PriceLabels.string("review_condition_lp")
        case .moderatelyPlayed: PriceLabels.string("review_condition_mp")
        case .heavilyPlayed: PriceLabels.string("review_condition_hp")
        case .poor: PriceLabels.string("review_condition_poor")
        }
    }

    static func grader(_ grader: Grader) -> String {
        grader == .other ? PriceLabels.string("grader_other") : grader.rawValue
    }

    /// "1st edition Holo, PSA 9" or "Reverse holo, Near mint": the print and state of a copy in one line
    /// (`copyDescription`).
    static func copyDescription(_ copy: OwnedCopyEntity) -> String {
        var parts: [String] = []
        let finish = finish(copy.finish)
        parts.append(copy.edition == .unlimited ? finish : edition(copy.edition) + " " + finish)
        if let grader = copy.grader {
            parts.append([self.grader(grader), copy.grade].compactMap { $0 }.joined(separator: " "))
        } else if let condition = copy.condition {
            parts.append(self.condition(condition))
        }
        return parts.joined(separator: ", ")
    }

    /// "2× Holo, Near mint" (`collections_copy_line`).
    static func copyLine(_ copy: OwnedCopyEntity) -> String {
        PriceLabels.format("collections_copy_line", copy.quantity, copyDescription(copy))
    }

    /// "1 copy in your collection · 2 more in other languages": the owned line under the print (#221, #250). Empty when
    /// the user owns no copy of the card.
    static func ownedParts(here: Int, elsewhere: Int) -> [String] {
        var parts: [String] = []
        if here > 0 { parts.append(PriceLabels.plural("card_owned_copies", here)) }
        if elsewhere > 0 {
            parts.append(PriceLabels.plural(here > 0 ? "card_owned_more_languages" : "card_owned_other_languages", elsewhere))
        }
        return parts
    }

    /// "Your copies (2)" or, with copies in other languages, "Your copies, all languages (3)".
    static func copiesHeading(here: Int, elsewhere: Int) -> String {
        PriceLabels.format(elsewhere > 0 ? "collections_your_copies_all_languages" : "collections_your_copies", here + elsewhere)
    }

    /// The meta line of a copy row (`CopyRow`), as groups for `JoinedText`: where the copy is, then where it came from
    /// (#250). On the card detail (`showCard` false) "where" is its binders, and its language when it isn't the shown
    /// one; in lists that mix cards it is the set and the copy line. "Where from" is the day it was bought, else (card
    /// detail only) the day it was added, and the ordinal. Dates never split across lines.
    static func copyMeta(
        _ item: CopyWithCard, memberships: [String], showCard: Bool = false, shownLanguage: String?, ordinal: Int?,
        zone: TimeZone = .current, locale: Locale = .current
    ) -> [[String]] {
        var place: [String]
        if showCard {
            place = [item.set.name, copyLine(item.copy)]
        } else {
            place = [memberships.isEmpty ? PriceLabels.string("collections_in_no_binder") : memberships.joined(separator: ", ")]
        }
        if item.card.language != shownLanguage { place.append(SearchLabels.languageName(item.card.language)) }
        var provenance: [String] = []
        if let bought = item.copy.purchaseDate {
            provenance.append(PriceLabels.format("collections_bought_on", PriceLabels.unbreakableDate(bought, locale: locale)))
        } else if !showCard {
            let added = PriceLabels.unbreakableDate(item.copy.createdAt.localDate(in: zone), locale: locale)
            provenance.append(PriceLabels.format("collections_added_on", added))
        }
        if let ordinal { provenance.append(PriceLabels.format("collections_copy_ordinal", ordinal)) }
        return [place, provenance]
    }

    /// "Card image of 003 Venusaur ex, 151" and the own-photo labels of the viewer pages (`viewerImages`).
    static func viewerImages(_ detail: CardDetail, images: DetailImages) -> [CardViewerImage] {
        images.images.map { image in
            switch image {
            case let .official(_, foil):
                return CardViewerImage(
                    source: image.source,
                    label: detail.viewerTitle,
                    description: PriceLabels.format("viewer_official_description", detail.title),
                    key: "official",
                    foil: foil,
                    ownPhoto: false
                )
            case let .ownPhoto(item):
                let copy = [copyLine(item.copy), SearchLabels.languageName(item.card.language)].joined(separator: ", ")
                return CardViewerImage(
                    source: image.source,
                    label: PriceLabels.format("viewer_own_photo", copy),
                    description: PriceLabels.format("viewer_own_photo_description", detail.title, copy),
                    key: "photo:" + item.copy.uuid,
                    foil: nil,
                    ownPhoto: true
                )
            }
        }
    }
}
