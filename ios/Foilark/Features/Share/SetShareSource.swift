// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import SwiftUI

/// Where the share sheet reads a set from. Android's set screen builds `SetShareData` from its own view-model state
/// (`SetShare.build(detail, languages, state.wantedNumbers, languageCodes = …)`); on iOS the sheet is opened with the
/// set's id and the languages chosen on the screen, so it asks a source for the same snapshot. The real source is
/// `CollectionStoreSetShareSource`.
protocol SetShareSource: Sendable {
    /// The set as the set screen shows it with `languages` (empty = all), or nil while the set is unknown.
    func load(setId: String, languages: [String]) async -> SetShareData?
}

extension SetShare {
    /// The label of the languages a picture covers (`languageChipLabel`): the chosen ones as "DE, EN", else all of the
    /// set's languages; nil for none.
    static func languagesLabel(setLanguages: [String], selected: Set<String>) -> String? {
        let chosen = setLanguages.filter { selected.contains($0) }
        let codes = chosen.isEmpty ? setLanguages : chosen
        return codes.isEmpty ? nil : codes.map { $0.uppercased() }.joined(separator: ", ")
    }

    /// The share data of a set screen's state (`SetDetailScreen`): the detail, the languages chosen (empty = all) and
    /// the wishlist. Only wants in the languages shown mark a slot: an English want never marks a slot of a
    /// German-only image (#250).
    static func build(detail: SetDetail, selected: Set<String>, wishlist: [WantedWithCard], zone: TimeZone = .current) -> SetShareData {
        let wanted = Set(
            wishlist
                .filter { !$0.found && $0.set.id == detail.set.id && (selected.isEmpty || selected.contains($0.card.language)) }
                .map { slotNumberKey($0.card.localId) }
        )
        let codes = selected.isEmpty ? detail.languages : selected.sorted()
        return build(
            detail: detail,
            languages: languagesLabel(setLanguages: detail.languages, selected: selected),
            wantedKeys: wanted,
            zone: zone,
            languageCodes: codes.sorted()
        )
    }
}

/// `SetShareSource` over a `CollectionStore`: the set's grid and the wishlist, read once when the sheet opens.
struct CollectionStoreSetShareSource: SetShareSource {
    let store: any CollectionStore
    var zone: TimeZone = .current

    func load(setId: String, languages: [String]) async -> SetShareData? {
        let selected = Set(languages)
        var details = store.observeSetDetail(setId: setId, languages: selected.isEmpty ? nil : selected).makeAsyncIterator()
        guard let first = await details.next(), let detail = first else { return nil }
        var wishlist = store.observeWishlist().makeAsyncIterator()
        let wanted = await wishlist.next() ?? []
        return SetShare.build(detail: detail, selected: selected, wishlist: wanted, zone: zone)
    }
}

// MARK: Resolving the source

private struct SetShareSourceKey: EnvironmentKey {
    static let defaultValue: (any SetShareSource)? = nil
}

extension EnvironmentValues {
    /// Overrides where the share sheet reads the set from (previews, tests). Unset, the sheet asks `AppContainer`.
    var setShareSource: (any SetShareSource)? {
        get { self[SetShareSourceKey.self] }
        set { self[SetShareSourceKey.self] = newValue }
    }
}

extension AppContainer {
    /// The share source of the app: the collections service as a `CollectionStore`. Nil until the platform layer
    /// provides one.
    var setShareSource: (any SetShareSource)? {
        guard let store = collections as? any CollectionStore else { return nil }
        return CollectionStoreSetShareSource(store: store)
    }
}
