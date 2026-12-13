// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// A custom collection or All cards (route `collections/collection/{collectionId}`): the copies in it with their value
/// and weekly change, sortable; tapping a copy opens its card, an empty one offers scanning straight into it, Edit
/// renames or deletes a custom collection. Port of `ui/collections/CollectionDetailScreen.kt`; the screen itself is
/// `CollectionDetailScreen`.
struct CollectionDetailView: View {
    /// A collection row id, or `AppRoute.allCards`.
    let collectionId: Int64

    @Environment(AppContainer.self) private var container: AppContainer?
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.collectionDetailServices) private var environmentServices
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let settings = container?.settings
        CollectionDetailHost(
            services: environmentServices ?? container?.collectionDetailServices ?? CollectionDetailServices(),
            collectionId: collectionId,
            isPro: ProAccess.isPro(settings),
            source: ProAccess.primarySource(settings),
            preferOwnPhotos: settings?.preferOwnPhotos ?? false,
            chooseScanTarget: { collection in
                // `ScanTargetChoice.choose`: the collection's uuid while it is custom; All Cards keeps the target.
                if let collection, let settings { settings.scanTargetCollection = ScanTarget.settingFor(collection) }
            },
            onBack: {
                if router?.popBack() != true { dismiss() }
            },
            onOpenCard: { cardId, language in
                router?.navigate(.collectionsCard(cardId: cardId, language: language))
            },
            onOpenScan: { router?.navigateTopLevel(.scan) }
        )
        // The services arrive after the first frame, and each collection is its own screen: one built for the old ones
        // starts over.
        .id(Identity(collectionId: collectionId, collections: container?.collections.map { ObjectIdentifier($0) }))
    }

    private struct Identity: Hashable {
        let collectionId: Int64
        let collections: ObjectIdentifier?
    }
}

/// Owns the view model and wires the screen to the settings.
private struct CollectionDetailHost: View {
    @State private var model: CollectionDetailViewModel
    private let isPro: Bool
    private let source: PriceSource
    private let preferOwnPhotos: Bool
    private let onBack: () -> Void
    private let onOpenCard: (String, String) -> Void
    private let onOpenScan: () -> Void

    init(
        services: CollectionDetailServices,
        collectionId: Int64,
        isPro: Bool,
        source: PriceSource,
        preferOwnPhotos: Bool,
        chooseScanTarget: @escaping @MainActor (CollectionEntity?) -> Void,
        onBack: @escaping () -> Void,
        onOpenCard: @escaping (String, String) -> Void,
        onOpenScan: @escaping () -> Void
    ) {
        _model = State(initialValue: CollectionDetailViewModel(
            services: services, collectionId: collectionId, isPro: isPro, source: source, preferOwnPhotos: preferOwnPhotos,
            chooseScanTarget: chooseScanTarget
        ))
        self.isPro = isPro
        self.source = source
        self.preferOwnPhotos = preferOwnPhotos
        self.onBack = onBack
        self.onOpenCard = onOpenCard
        self.onOpenScan = onOpenScan
    }

    var body: some View {
        CollectionDetailScreen(model: model, onBack: onBack, onOpenCard: onOpenCard, onOpenScan: onOpenScan)
            .task { await model.run() }
            .onChange(of: isPro) { model.setPro(isPro) }
            .onChange(of: source) { model.setSource(source) }
            .onChange(of: preferOwnPhotos) { model.setPreferOwnPhotos(preferOwnPhotos) }
            // The Pearl bar is drawn by the scaffold.
            .toolbar(.hidden, for: .navigationBar)
    }
}
