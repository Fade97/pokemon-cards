// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

// The plain types of the set detail screen: Android `CollectionsViewModels.kt` (`SetViewMode`, `SlotFilter`,
// `SetLegend`, `SetDetailUiState`, `filteredBy`, `languageChipLabel`) and the helper `isSecretNumber` of
// `SetDetailScreen.kt`. No UI and no storage, so the rules are testable on their own.

/// How the grid draws its slots: numbers only, or small card images (ADR 0010). Android `SetViewMode`.
enum SetViewMode: String, Sendable, CaseIterable {
    case compact
    case cards
}

/// Which slots the grid lists. Android `SlotFilter`.
enum SlotFilter: String, Sendable, CaseIterable {
    case all
    case owned
    case missing
}

extension Array where Element == SetSlot {
    /// The slots the grid shows for `filter`; secret rares count like any other slot (#132).
    func filteredBy(_ filter: SlotFilter) -> [SetSlot] {
        switch filter {
        case .all: self
        case .owned: self.filter(\.owned)
        case .missing: self.filter { !$0.owned }
        }
    }
}

/// Label of the language chip on the filter row (#165): the chosen codes in the set's order, e.g. "DE, EN", or nil for
/// no choice, which the screen shows as "All languages". Android `languageChipLabel`.
func languageChipLabel(languages: [String], selected: Set<String>) -> String? {
    let chosen = languages.filter { selected.contains($0) }
    return chosen.isEmpty ? nil : chosen.map { $0.uppercased() }.joined(separator: ", ")
}

/// When the set detail screen explains its slots on its own (#165): on the first `firstVisits` visits of any set, so
/// the shapes are learned once and the grid then starts higher. Later the info button shows the legend.
/// Android `SetLegend`.
enum SetLegend {
    static let firstVisits = 3

    static func showsOnVisit(pastVisits: Int) -> Bool { pastVisits < firstVisits }

    /// One visit after `pastVisits` earlier ones: whether the legend shows, and `record` called only when it does.
    static func visit(pastVisits: Int, record: () -> Void) -> Bool {
        let shows = showsOnVisit(pastVisits: pastVisits)
        if shows { record() }
        return shows
    }
}

/// A number past the printed total, or a lettered one (`TG05`): a secret rare, as the header counts them.
/// Android `isSecretNumber`.
func isSecretNumber(_ localId: String, printedTotal: Int) -> Bool {
    guard printedTotal > 0 else { return false }
    guard let number = Int(slotNumberKey(localId)) else { return true }
    return !(1...printedTotal).contains(number)
}

/// Everything the screen draws, as one snapshot. Android `SetDetailUiState`.
struct SetDetailUiState: Sendable {
    var loading = true
    var detail: SetDetail?
    /// The languages `detail` was built for; empty means all of them.
    var selectedLanguages: Set<String> = []
    var mode: SetViewMode = .compact
    var filter: SlotFilter = .all
    var photos = OwnPhotos()
    /// Value of the owned copies in the chosen languages.
    var value: CollectionValue?
    /// Oldest price date behind `value`, shown with it (#176).
    var priceDate: Instant?
    /// The market `value` comes from; named when the copies have no price there ("No TCGplayer price", #221).
    var source: PriceSource = .cardmarket
    /// Whether the user pinned this set to the Collections foil cover (#156).
    var pinned = false
    /// Whether the slot legend shows under the filter row: on the first visits, then by the info button (#165).
    var legendShown = false
    /// Numbers (`slotNumberKey`) of this set's prints still on the wishlist (#134), in the languages of `detail`'s
    /// slots; the share images mark them (#170). Part of the same snapshot as the slots, so a language change never
    /// marks the previous grid with the new languages' wants (#250).
    var wantedNumbers: Set<String> = []
}

/// What the share entry point gets: the set as the screen shows it now (Android `SetShare.build(detail, languages,
/// wantedNumbers, languageCodes)`). The set-share task builds its images and texts from it.
struct SetDetailShare: Sendable {
    var detail: SetDetail
    /// The chosen languages as the chip names them ("DE, EN"), else all of the set's, else nil.
    var languages: String?
    var wantedNumbers: Set<String>
    /// The language codes the numbers were counted in, sorted.
    var languageCodes: [String]
}
