// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The user's choices for one review item. Port of `ui/review/ReviewDraft.kt`. Finish, edition and condition start at
/// `CopyDefaults`, the same values a live-scanned copy gets: the camera never detects them, so the screen calls them
/// defaults until the user picks one. Finish and edition are nil while the item asks to "check this": then Confirm stays
/// blocked until both are picked, so a guess can't slip into the collection unseen.
struct ReviewDraft: Equatable, Sendable {
    static let maxQuantity = 999

    /// Rank of the chosen candidate; 0 is the pipeline's best match.
    var rank: Int = 0
    var finish: Finish? = CopyDefaults.finish
    var edition: Edition? = CopyDefaults.edition
    var condition: Condition = CopyDefaults.condition
    var quantity: Int = 1
    /// Which of finish, edition and condition the user picked; the others still show as defaults.
    var finishChosen = false
    var editionChosen = false
    var conditionChosen = false

    init(
        rank: Int = 0,
        finish: Finish? = CopyDefaults.finish,
        edition: Edition? = CopyDefaults.edition,
        condition: Condition = CopyDefaults.condition,
        quantity: Int = 1,
        finishChosen: Bool = false,
        editionChosen: Bool = false,
        conditionChosen: Bool = false
    ) {
        self.rank = rank
        self.finish = finish
        self.edition = edition
        self.condition = condition
        self.quantity = quantity
        self.finishChosen = finishChosen
        self.editionChosen = editionChosen
        self.conditionChosen = conditionChosen
    }

    var variantMissing: Bool { finish == nil || edition == nil }
    var canConfirm: Bool { !variantMissing && (1...Self.maxQuantity).contains(quantity) }

    func withQuantity(_ delta: Int) -> ReviewDraft {
        var out = self
        out.quantity = min(max(quantity + delta, 1), Self.maxQuantity)
        return out
    }

    func withFinish(_ value: Finish) -> ReviewDraft {
        var out = self
        out.finish = value
        out.finishChosen = true
        return out
    }

    func withEdition(_ value: Edition) -> ReviewDraft {
        var out = self
        out.edition = value
        out.editionChosen = true
        return out
    }

    func withCondition(_ value: Condition) -> ReviewDraft {
        var out = self
        out.condition = value
        out.conditionChosen = true
        return out
    }

    func withRank(_ value: Int) -> ReviewDraft {
        var out = self
        out.rank = value
        return out
    }

    /// The draft for the chosen card (#143, #219). `checkVariant` is that card's own check (`needsVariantCheck`), not
    /// the item's: switching to a candidate or a search pick with a 1st edition opens finish and edition, so Confirm
    /// waits for the user, and switching to one without goes back to the defaults. Until the user picks a finish, it is
    /// the card's only finish if it has one, else the default (`CopyDefaults.finishFor`). Picked values stay.
    func forCard(_ printings: Printings?, checkVariant: Bool? = nil) -> ReviewDraft {
        let check = checkVariant ?? (printings?.hasFirstEdition == true)
        var out = self
        out.finish = finishChosen ? finish : check ? nil : CopyDefaults.finishFor(printings: printings)
        out.edition = editionChosen ? edition : check ? nil : CopyDefaults.edition
        return out
    }

    static func forItem(checkVariant: Bool) -> ReviewDraft {
        checkVariant ? ReviewDraft(finish: nil, edition: nil) : ReviewDraft()
    }

    /// The draft stored on `item` (#141), on top of `forItem`. A stored rank whose candidate is gone falls back to the
    /// card found in search, if any (#140), else to the best match: a wrong pipeline match must not take the place of
    /// a hand pick.
    static func restore(_ item: ReviewItemEntity, ranks: [Int], pickedRank: Int?) -> ReviewDraft {
        let base = forItem(checkVariant: item.checkVariant)
        var out = base
        out.rank = item.draftRank.flatMap { ranks.contains($0) ? $0 : nil } ?? pickedRank ?? base.rank
        out.finish = item.draftFinish ?? base.finish
        out.edition = item.draftEdition ?? base.edition
        out.condition = item.draftCondition ?? base.condition
        out.quantity = item.draftQuantity.map { min(max($0, 1), maxQuantity) } ?? base.quantity
        out.finishChosen = item.draftFinish != nil
        out.editionChosen = item.draftEdition != nil
        out.conditionChosen = item.draftCondition != nil
        return out
    }

    /// What `ReviewItemEntity` stores of a draft: only the picked fields, the rank and the quantity (#141).
    func stored() -> StoredDraft {
        StoredDraft(
            rank: rank,
            finish: finishChosen ? finish : nil,
            edition: editionChosen ? edition : nil,
            condition: conditionChosen ? condition : nil,
            quantity: quantity
        )
    }
}

/// The columns of a stored draft; nil is not picked.
struct StoredDraft: Equatable, Sendable {
    var rank: Int?
    var finish: Finish?
    var edition: Edition?
    var condition: Condition?
    var quantity: Int?
}

/// What tells a review item's candidates apart (#161): the collector number, the set and the card language, each true
/// when the candidates don't all share it. Port of `ui/review/CandidateDifferences.kt`. The review rows emphasise those
/// parts instead of a similarity score, which says little to the user (the scores stay in Lab). A single candidate
/// differs in nothing.
struct CandidateDifferences: Equatable, Sendable {
    var number: Bool
    var set: Bool
    var language: Bool

    static let none = CandidateDifferences(number: false, set: false, language: false)
}

func candidateDifferences(_ candidates: [ReviewCandidate]) -> CandidateDifferences {
    if candidates.count < 2 { return .none }
    func differs<T: Hashable>(_ part: (ReviewCandidate) -> T) -> Bool { Set(candidates.map(part)).count > 1 }
    return CandidateDifferences(
        number: differs { slotNumberKey($0.card.localId) },
        set: differs { $0.set.id },
        language: differs { $0.card.language.lowercased() }
    )
}
