// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// Set detail (route `collections/set/{setId}?languages={languages}`): the set as a grid with one slot per number,
/// owned solid and missing hollow, with the languages, the value of the owned cards and the milestones. Port of
/// `ui/collections/SetDetailScreen.kt` and the set-detail parts of `CollectionsViewModels.kt`; the pieces are in
/// `Features/Collections/SetDetail/`.
///
/// - `setId`, `languages`: the route's arguments; `languages` are the ones chosen on Collections (#218), sorted, empty
///   for all.
/// - `source`: overrides where the set is read from; unset the screen asks the environment's `setDetailSource`, then
///   `AppContainer`, and says the set is not on this device when there is nothing to ask.
/// - The share entry point comes from `EnvironmentValues.setDetailShare`.
struct SetDetailView: View {
    let setId: String
    /// Languages chosen on Collections (#218), sorted; empty for all.
    let languages: [String]
    private let source: (any SetDetailSource)?

    @Environment(AppContainer.self) private var container: AppContainer?
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.setDetailSource) private var environmentSource
    @Environment(\.setDetailShare) private var share

    init(setId: String, languages: [String], source: (any SetDetailSource)? = nil) {
        self.setId = setId
        self.languages = languages
        self.source = source
    }

    var body: some View {
        let resolved = source ?? environmentSource ?? container?.setDetailSource ?? NoSetDetailSource()
        SetDetailHost(
            setId: setId,
            languages: Set(languages),
            source: resolved,
            settings: container?.settings,
            share: share,
            onBack: { router?.popBack() },
            onOpenCard: { cardId, language in
                router?.navigate(.collectionsCard(cardId: cardId, language: language))
            }
        )
        // The services arrive after the first frame: a screen built for the old ones starts over.
        .id(container?.collections.map { ObjectIdentifier($0) })
    }
}

/// Owns the view model, so the filter, the language choice and the open bar survive the screen being covered by a card
/// and coming back.
private struct SetDetailHost: View {
    @State private var model: SetDetailViewModel
    private let share: (@MainActor @Sendable (SetDetailShare) -> Void)?
    private let onBack: () -> Void
    private let onOpenCard: (String, String) -> Void

    init(
        setId: String,
        languages: Set<String>,
        source: any SetDetailSource,
        settings: (any SetDetailSettings)?,
        share: (@MainActor @Sendable (SetDetailShare) -> Void)?,
        onBack: @escaping () -> Void,
        onOpenCard: @escaping (String, String) -> Void
    ) {
        let settings: any SetDetailSettings = settings ?? MemorySetDetailSettings()
        let celebrator = SetDetailCelebrator(settings: settings, allCopies: { await source.allCopies() })
        _model = State(
            initialValue: SetDetailViewModel(
                setId: setId,
                languages: languages,
                source: source,
                settings: settings,
                celebrate: { setId, language, copies in
                    await celebrator.celebrate(setId: setId, language: language, copiesInSet: copies)
                }
            )
        )
        self.share = share
        self.onBack = onBack
        self.onOpenCard = onOpenCard
    }

    var body: some View {
        SetDetailScreen(model: model, onBack: onBack, onOpenCard: onOpenCard, onShare: share)
            .task { await model.run() }
            // The Pearl bar is drawn by the scaffold.
            .toolbar(.hidden, for: .navigationBar)
    }
}

// MARK: - Previews

#Preview("Compact") {
    SetDetailView(setId: SetDetailLibrary.setId, languages: [], source: MemorySetDetailSource(.preview151))
}

#Preview("English only, dark") {
    SetDetailView(setId: SetDetailLibrary.setId, languages: ["en"], source: MemorySetDetailSource(.preview151))
        .preferredColorScheme(.dark)
}

#Preview("Large text") {
    SetDetailView(setId: SetDetailLibrary.setId, languages: [], source: MemorySetDetailSource(.preview151))
        .environment(\.dynamicTypeSize, .accessibility2)
}
