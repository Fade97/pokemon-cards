// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// What the collection detail reads and writes of the collection: the copies of All Cards or of one custom
/// collection, the other binders' names and the rename and delete of a binder. Android hands
/// `CollectionDetailViewModel` the whole `CollectionRepository`; this is the part it uses, so previews and tests
/// don't implement all of `CollectionStore`. The real one is `CollectionStoreDetailStore`.
protocol CollectionDetailStore: Sendable {
    /// All Cards: every owned copy, newest first.
    func observeAllCopies() -> AsyncStream<[CopyWithCard]>
    /// The custom collection `id`; nil once it is gone.
    func observeCollection(id: Int64) -> AsyncStream<CollectionEntity?>
    func observeCopiesInCollection(id: Int64) -> AsyncStream<[CopyWithCard]>
    func observeCustomCollections() -> AsyncStream<[CollectionSummary]>
    func updateCollection(id: Int64, name: String, description: String?, coverCopyUuid: String?) async throws
    func deleteCollection(id: Int64) async throws
}

/// `CollectionDetailStore` over the FoilarkCore `CollectionStore`.
struct CollectionStoreDetailStore: CollectionDetailStore {
    let store: any CollectionStore

    func observeAllCopies() -> AsyncStream<[CopyWithCard]> { store.observeAllCopies() }
    func observeCollection(id: Int64) -> AsyncStream<CollectionEntity?> { store.observeCollection(id: id) }
    func observeCopiesInCollection(id: Int64) -> AsyncStream<[CopyWithCard]> { store.observeCopiesInCollection(id: id) }
    func observeCustomCollections() -> AsyncStream<[CollectionSummary]> { store.observeCustomCollections() }

    func updateCollection(id: Int64, name: String, description: String?, coverCopyUuid: String?) async throws {
        try await store.updateCollection(id: id, name: name, description: description, coverCopyUuid: coverCopyUuid)
    }

    func deleteCollection(id: Int64) async throws { try await store.deleteCollection(id: id) }
}

/// The services the collection detail reads, each nil while `AppContainer` has none: no store shows the empty "not on
/// this device" state, no prices leave every copy without a price, no history the free weekly direction only, no image
/// cache no own photos in the cover picker.
struct CollectionDetailServices: Sendable {
    var store: (any CollectionDetailStore)?
    var prices: (any PriceRepository)?
    var history: (any PriceHistoryRepository)?
    var images: (any ImageCache)?

    init(
        store: (any CollectionDetailStore)? = nil,
        prices: (any PriceRepository)? = nil,
        history: (any PriceHistoryRepository)? = nil,
        images: (any ImageCache)? = nil
    ) {
        self.store = store
        self.prices = prices
        self.history = history
        self.images = images
    }
}

private struct CollectionDetailServicesKey: EnvironmentKey {
    static let defaultValue: CollectionDetailServices? = nil
}

extension EnvironmentValues {
    /// Overrides where the collection detail reads from (previews, tests). Unset, the screen asks `AppContainer`.
    var collectionDetailServices: CollectionDetailServices? {
        get { self[CollectionDetailServicesKey.self] }
        set { self[CollectionDetailServicesKey.self] = newValue }
    }
}

extension AppContainer {
    /// The collection detail's services from the container's slots, as the platform layer fills them: the collections
    /// service as a `CollectionStore`, the prices service as the price contracts, the images service as the
    /// `ImageCache`.
    var collectionDetailServices: CollectionDetailServices {
        CollectionDetailServices(
            store: (collections as? any CollectionStore).map { CollectionStoreDetailStore(store: $0) },
            prices: prices as? any PriceRepository,
            history: prices as? any PriceHistoryRepository,
            images: images as? any ImageCache
        )
    }
}

/// What the screen hands the sheet that edits a binder (Android `CollectionSheet`'s parameters): the binder, the names
/// of the other binders, the cover choices (#172) and what saving and deleting do. A custom collection can be renamed,
/// re-described, given a cover and deleted; its copies stay in All Cards.
struct CollectionEditRequest {
    var collection: CollectionEntity
    /// `binderNameKey`s of the other binders: a name already taken can't be saved (#221).
    var takenNames: Set<String>
    /// The picked or automatic cover; nil for an empty binder.
    var cover: CollectionDetail.BinderCover?
    /// What the automatic cover shows, for the picker's Automatic choice.
    var automaticCover: CopyWithCard?
    /// The cards the cover picker offers, one per print, most valuable first.
    var coverChoices: [CopyWithCard]
    var photos: OwnPhotos
    var onSave: @MainActor (_ name: String, _ description: String?, _ coverCopyUuid: String?) -> Void
    var onDelete: @MainActor () -> Void
    var onDismiss: @MainActor () -> Void
}

/// Builds the sheet that edits a binder. The collection sheet feature sets it with
/// `.environment(\.collectionEditSheet, …)`; without one the screen shows `CollectionSheet(request:)` (rename mode).
struct CollectionEditSheetBuilder: Sendable {
    let make: @MainActor (CollectionEditRequest) -> AnyView

    init(_ make: @escaping @MainActor (CollectionEditRequest) -> AnyView) {
        self.make = make
    }
}

private struct CollectionEditSheetKey: EnvironmentKey {
    static let defaultValue: CollectionEditSheetBuilder? = nil
}

extension EnvironmentValues {
    var collectionEditSheet: CollectionEditSheetBuilder? {
        get { self[CollectionEditSheetKey.self] }
        set { self[CollectionEditSheetKey.self] = newValue }
    }
}
