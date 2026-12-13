// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// The Collections tab's first screen (route `collections/home`): `CollectionsScreen` over the app's services. Port of
/// the `CollectionsScreen` call in `CollectionsNavigation.kt` with the view model factory of `CollectionsScreen.kt`.
///
/// `source` overrides where the collection is read from; unset the screen asks the environment's
/// `collectionsHomeSource` or `AppContainer`, and shows the first-use state while there is nothing to ask.
struct CollectionsView: View {
    private let source: (any CollectionsHomeSource)?

    @Environment(AppContainer.self) private var container: AppContainer?
    @Environment(\.collectionsHomeSource) private var environmentSource

    init(source: (any CollectionsHomeSource)? = nil) {
        self.source = source
    }

    var body: some View {
        let resolved = source ?? environmentSource ?? container?.collectionsHomeSource ?? EmptyCollectionsHomeSource()
        CollectionsHost(
            source: resolved, settings: container?.settings ?? AppSettingsStore.ephemeral(), router: container?.router,
            onAddSampleData: container?.addSampleDataAction
        )
            // The services arrive after the first frame: a screen built for the old ones starts over.
            .id(container?.collections.map { ObjectIdentifier($0) })
    }
}

extension CollectionsHome {
    /// The main market the user's setting means here (`container.primaryPriceSource`).
    @MainActor
    static func priceSource(_ settings: AppSettingsStore) -> PriceSource {
        // The app's own `PriceSourcePreference` hides the core one of the same name; both store the Android names.
        switch settings.priceSource {
        case .cardmarket: .cardmarket
        case .tcgplayer: .tcgplayer
        case .auto: PriceRegion.defaultSource()
        }
    }
}

/// Owns the view model, so the chosen languages and the open recap survive a card screen covering the home.
private struct CollectionsHost: View {
    @State private var model: CollectionsViewModel
    private let settings: AppSettingsStore
    private let router: AppRouter?
    private let onAddSampleData: (() -> Void)?

    init(source: any CollectionsHomeSource, settings: AppSettingsStore, router: AppRouter?, onAddSampleData: (() -> Void)?) {
        self.settings = settings
        self.router = router
        self.onAddSampleData = onAddSampleData
        _model = State(
            initialValue: CollectionsViewModel(
                source: source,
                priceSource: CollectionsHome.priceSource(settings),
                isPro: ProAccess.isPro(settings),
                pinnedSet: settings.featuredSet,
                storedView: settings.collectionsView,
                saveView: { settings.collectionsView = $0 },
                openedRecaps: settings.openedRecaps,
                markRecapOpened: { settings.openedRecaps = settings.openedRecaps.union([$0]) },
                preferOwnPhotos: settings.preferOwnPhotos
            )
        )
    }

    var body: some View {
        CollectionsScreen(
            model: model,
            onOpenSet: { setId, languages in router?.navigate(.set(setId: setId, languages: languages.sorted())) },
            onOpenCollection: { router?.navigate(.collection(id: $0)) },
            // The header shortcut always means Scan (ADR 0014).
            onOpenScan: { router?.navigateTopLevel(.scan) },
            onOpenWishlist: { router?.navigate(.wishlist) },
            onOpenCard: { cardId, language in router?.navigate(.collectionsCard(cardId: cardId, language: language)) },
            // "Find a card" promises the search field: Search from its start (#249).
            onOpenSearch: { router?.navigateTopLevel(.search, fresh: true) },
            onAddSampleData: onAddSampleData
        )
        .task { await model.run() }
        // Settings change while the home is in the tab stack: follow them as Android's flows do.
        .onChange(of: CollectionsHome.priceSource(settings)) { _, value in model.setPriceSource(value) }
        .onChange(of: ProAccess.isPro(settings)) { _, value in model.setPro(value) }
        .onChange(of: settings.featuredSet) { _, value in model.setPinnedSet(value) }
        .onChange(of: settings.preferOwnPhotos) { _, value in model.setPreferOwnPhotos(value) }
        // The Pearl bar is drawn by the scaffold.
        .toolbar(.hidden, for: .navigationBar)
    }
}
