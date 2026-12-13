// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import Observation

/// State and rules of the copy sheet: the draft of one copy, the typed price, the chosen collections, and what Save
/// stores. Port of the `remember` state and checks in android `CopySheet.kt`.
///
/// A saved copy is edited in place; a new copy (id 0) is added. The price stays text until Save, so "12," can be typed
/// on the way to "12,50".
@MainActor
@Observable
final class CopySheetModel {
    /// The copy as it was when the sheet opened: what "changed" compares with.
    let original: OwnedCopyEntity
    let initialCollections: Set<Int64>
    /// The price as the field first showed it (`24,50`), empty without one.
    let initialPrice: String
    /// The currency a price gets when the copy has none yet.
    let localCurrency: String

    var draft: OwnedCopyEntity
    private(set) var priceText: String
    private(set) var chosenCollections: Set<Int64>

    init(
        copy: OwnedCopyEntity, initialCollections: Set<Int64> = [],
        locale: Locale = .current, localCurrency: String? = nil
    ) {
        original = copy
        self.initialCollections = initialCollections
        let price = copy.purchasePriceCents.map { Money.formatPlain($0, locale: locale) } ?? ""
        initialPrice = price
        self.localCurrency = localCurrency ?? Money.localCurrency(locale: locale)
        draft = copy
        priceText = price
        chosenCollections = initialCollections
    }

    // MARK: Derived state

    /// A new copy: the sheet says "Add copy", and the photo and delete actions are not offered.
    var isNew: Bool { original.id == 0 }

    var isGraded: Bool { draft.grader != nil }

    /// An empty price is fine (no price); anything else must parse.
    var priceValid: Bool { priceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || Money.parseMinor(priceText) != nil }

    /// A graded copy needs its grade.
    var gradeValid: Bool { !isGraded || !(draft.grade ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var canSave: Bool { priceValid && gradeValid }

    /// An edit of a saved copy says so above the buttons, so leaving with Cancel or Back is a clear choice.
    var changed: Bool {
        !isNew && (draft != original || priceText != initialPrice || chosenCollections != initialCollections)
    }

    /// The currency shown next to the price field.
    var currency: String { draft.purchaseCurrency ?? localCurrency }

    // MARK: Edits

    func decrementQuantity() { draft.quantity = max(draft.quantity - 1, 1) }
    func incrementQuantity() { draft.quantity += 1 }
    var canDecrement: Bool { draft.quantity > 1 }

    func setLanguage(_ code: String) { draft.cardLanguage = code }
    func setFinish(_ finish: Finish) { draft.finish = finish }
    func setEdition(_ edition: Edition) { draft.edition = edition }
    func setCondition(_ condition: Condition) { draft.condition = condition }

    /// Graded on: PSA, no condition. Off: no grader or grade, back to near mint.
    func setGraded(_ on: Bool) {
        if on {
            draft.grader = .psa
            draft.condition = nil
        } else {
            draft.grader = nil
            draft.grade = nil
            draft.condition = .nearMint
        }
    }

    func setGrader(_ grader: Grader) { draft.grader = grader }

    /// At most 8 characters, as the field on Android.
    func setGrade(_ text: String) { draft.grade = String(text.prefix(8)) }

    /// At most 12 characters.
    func setPriceText(_ text: String) { priceText = String(text.prefix(12)) }

    func setPurchaseDate(_ date: LocalDate?) { draft.purchaseDate = date }

    func clearCollections() { chosenCollections = [] }

    func toggleCollection(_ id: Int64) {
        if chosenCollections.contains(id) { chosenCollections.remove(id) } else { chosenCollections.insert(id) }
    }

    // MARK: Result

    /// The copy Save hands over: the typed price in cents with its currency (the copy's own, else the phone's region),
    /// no currency without a price.
    func savedCopy() -> OwnedCopyEntity {
        var saved = draft
        let cents = Money.parseMinor(priceText)
        saved.purchasePriceCents = cents
        saved.purchaseCurrency = cents.map { _ in draft.purchaseCurrency ?? localCurrency }
        return saved
    }

    /// The languages the card can be switched to and the finishes its printing offers (`finishOrder`): printings are the
    /// same in every language, but the chosen print's row may still lack them, so any print's will do.
    func finishes(prints: [CardEntity]) -> [Finish] {
        let printings = prints.first { $0.language == draft.cardLanguage }?.printings
            ?? prints.lazy.compactMap(\.printings).first
        return finishOrder(printings)
    }
}

/// A new copy of `card` with the defaults a scan would use (`newCopyOf`).
func newCopyOf(_ card: CardEntity) -> OwnedCopyEntity {
    OwnedCopyEntity(
        cardId: card.id, cardLanguage: card.language, finish: CopyDefaults.finishFor(printings: card.printings),
        createdAt: .epoch
    )
}
