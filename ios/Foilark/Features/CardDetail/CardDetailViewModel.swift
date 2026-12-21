// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import Observation

/// Android `CardDetailUiState`.
struct CardDetailUiState: Equatable, Sendable {
    var loading = true
    var detail: CardDetail? = nil
    var collections: [CollectionSummary] = []
    var memberships: [Int64: [String]] = [:]
    /// Collection id → copy ids, for the copy sheet's collection choice.
    var collectionCopyIds: [Int64: Set<Int64>] = [:]
    var photos = OwnPhotos()
    var prices: [CachedPriceEntity] = []
    var source: PriceSource = .cardmarket
    /// This screen's own price refresh, so a failure without a saved price can say so and offer a retry (#133).
    var priceLoad: PriceLoad = .loading
}

/// The card detail screen's state (#99, #133, #17, #76, #134). Port of `CardDetailViewModel` in
/// `ui/collections/CollectionsViewModels.kt`: the card with its prints and copies, the custom collections and
/// memberships, the own photos, the cached prices and their refresh, the Pro price history of the printing the price
/// box shows, this card's Pro alerts, and the wishlist state of the shown print.
///
/// `run()` observes everything for as long as the screen is on; the screen starts it with `.task`. Pro, the main market
/// and the own-photo preference are settings the screen passes in (`setPro`, `setSource`, `setPreferOwnPhotos`).
@MainActor
@Observable
final class CardDetailViewModel {
    let cardId: String
    let language: String

    private(set) var state = CardDetailUiState()
    /// Whether the shown print is on the wishlist (#134).
    private(set) var wanted = false
    /// Pro (#76): this card's price alerts. Nil without Pro or without an alert store.
    private(set) var alerts: [PriceAlert]?
    private(set) var isPro: Bool
    /// The Pro chart's range and fetch state (#17).
    let chart: HistoryChart
    /// The cached history rows of this card from the chart's first day on.
    private(set) var historyRows: [PriceHistoryEntity] = []

    @ObservationIgnored private let services: CardDetailServices
    @ObservationIgnored private let clock: @Sendable () -> Instant
    @ObservationIgnored private var running = false
    @ObservationIgnored private var observers: [Task<Void, Never>] = []
    @ObservationIgnored private var wantedTask: Task<Void, Never>?
    @ObservationIgnored private var wantedKey: CardKey?
    @ObservationIgnored private var alertsTask: Task<Void, Never>?
    @ObservationIgnored private var historyTask: Task<Void, Never>?
    @ObservationIgnored private var priceTask: Task<Void, Never>?

    init(
        services: CardDetailServices,
        cardId: String,
        language: String,
        isPro: Bool = false,
        source: PriceSource = .cardmarket,
        preferOwnPhotos: Bool = false,
        clock: @escaping @Sendable () -> Instant = { .now() }
    ) {
        self.services = services
        self.cardId = cardId
        self.language = language
        self.isPro = isPro
        self.clock = clock
        chart = HistoryChart(repository: services.history)
        state.source = source
        state.photos.preferOwn = preferOwnPhotos
    }

    /// Observes the card, prices and settings-dependent parts until the calling task is cancelled.
    func run() async {
        start()
        defer { stop() }
        do {
            while true { try await Task.sleep(for: .seconds(86_400)) }
        } catch {
            // Cancelled: the screen went.
        }
    }

    // MARK: Inputs from settings

    func setPro(_ pro: Bool) {
        guard pro != isPro else { return }
        isPro = pro
        if running { applyPro() }
    }

    /// The user's main market (`primaryPriceSource`).
    func setSource(_ source: PriceSource) {
        if state.source != source { state.source = source }
    }

    func setPreferOwnPhotos(_ prefer: Bool) {
        if state.photos.preferOwn != prefer { state.photos.preferOwn = prefer }
    }

    // MARK: Prices and history

    /// Pro (#17): the daily price of the printing the price box shows. Nil without Pro.
    var history: HistoryUiState? {
        guard isPro else { return nil }
        let source = state.source.forLanguage(language)
        let printing = state.detail?.pricedPrinting ?? (finish: .normal, edition: .unlimited)
        let from = chart.from
        let points = PriceHistorySelection.series(historyRows, source: source, finish: printing.finish, edition: printing.edition)
            .filter { !$0.date.isBefore(from) }
        return HistoryUiState(range: chart.range, points: points, currency: source.currency, status: chart.status)
    }

    func setHistoryRange(_ range: HistoryRange) {
        chart.setRange(range)
        observeHistoryRows()
    }

    /// The prices the alerts can watch: the price box's main and secondary quote.
    var alertQuotes: [PriceQuote] {
        guard let detail = state.detail else { return [] }
        let printing = detail.pricedPrinting
        let pair = PriceSelection.pair(
            state.prices, primary: state.source, finish: printing.finish, edition: printing.edition, cardLanguage: detail.card.language
        )
        return [pair.main, pair.secondary].compactMap { $0 }
    }

    /// Try again after a failed refresh (#133).
    func retryPrices() {
        if state.priceLoad != .loading { loadPrices() }
    }

    // MARK: Wishlist

    /// Puts the shown print on the wishlist or takes it off; no copy is added or removed.
    func setWanted(_ want: Bool) {
        guard let store = services.store, let key = state.detail?.card.key else { return }
        Task {
            if want { try? await store.addToWishlist(key) } else { try? await store.removeFromWishlist(key) }
        }
    }

    // MARK: Alerts

    /// Adds an alert on `quote`'s market and printing; true when the screen should ask for notifications: the user's
    /// first alert (`PriceAlertRepository.create`), or a further one while the system still hasn't asked, as after a
    /// restore brought armed alerts in without a prompt (review d5b).
    @discardableResult
    func createAlert(_ quote: PriceQuote, direction: AlertDirection, thresholdMinor: Int64) async -> Bool {
        guard let store = services.alerts,
              let alert = PriceAlert.new(
                  cardId: cardId, cardLanguage: language, source: quote.source, variant: quote.variant, direction: direction,
                  thresholdMinor: thresholdMinor, currency: quote.currency, now: clock()
              )
        else { return false }
        let first = ((try? await store.count()) ?? 0) == 0
        do {
            try await store.save(alert)
        } catch {
            return false
        }
        if first { return true }
        return await services.notificationsUndetermined()
    }

    func deleteAlert(_ uuid: String) {
        guard let store = services.alerts else { return }
        Task { try? await store.delete(uuid: uuid) }
    }

    // MARK: Copies (the copy sheet's writes)

    func collectionIds(of copyId: Int64) -> Set<Int64> {
        guard copyId != 0 else { return [] }
        return Set(state.collectionCopyIds.compactMap { $0.value.contains(copyId) ? $0.key : nil })
    }

    /// Saves the copy and its collections; throws what the store threw, so the sheet can stay open and say so.
    func save(_ copy: OwnedCopyEntity, collectionIds: Set<Int64>) async throws {
        guard let store = services.store else { throw CopyStoreMissing() }
        _ = try await store.saveCopy(copy, collectionIds: collectionIds)
    }

    func delete(copyId: Int64) async throws {
        guard let store = services.store else { throw CopyStoreMissing() }
        try await store.deleteCopy(id: copyId)
    }

    func createCollection(name: String, description: String?) {
        guard let store = services.store else { return }
        Task { _ = try? await store.createCollection(name: name, description: description) }
    }

    /// Stores a picked photo (JPEG) as the copy's own image.
    func setPhoto(copyUuid: String, jpeg: Data) {
        guard let images = services.images else { return }
        Task { try? await images.saveScan(copyUuid: copyUuid, jpeg: jpeg) }
    }

    func removePhoto(copyUuid: String) {
        guard let images = services.images else { return }
        Task { try? await images.deleteScan(copyUuid: copyUuid) }
    }

    // MARK: What the screen opens

    /// The viewer's pages and the one the hero shows (#166).
    var detailImages: DetailImages? {
        state.detail.map { DetailImages.of($0, photos: state.photos) }
    }

    /// The viewer opened on `page`, nil when there is nothing to view.
    func viewerRequest(page: Int) -> CardViewerRequest? {
        guard let detail = state.detail, let images = detailImages, !images.images.isEmpty else { return nil }
        let pages = CardDetailLabels.viewerImages(detail, images: images)
        return CardViewerRequest(images: pages, initialPage: min(max(page, 0), pages.count - 1))
    }

    /// The copy sheet for `copy` (id 0: a new copy); `viewPhoto` opens the viewer on the copy's photo.
    func copySheetRequest(for copy: OwnedCopyEntity, viewPhoto: @escaping @MainActor (Int) -> Void) -> CopySheetRequest? {
        guard let detail = state.detail else { return nil }
        let uuid = copy.uuid
        let copyId = copy.id
        var photo: CopyPhotoActions?
        var onDelete: (@MainActor () async throws -> Void)?
        // Photos and deleting belong to saved copies only, so a cancelled new copy leaves nothing behind.
        if copyId != 0 {
            photo = CopyPhotoActions(
                hasPhoto: state.photos.of(uuid) != nil,
                onView: { [weak self] in
                    if let page = self?.detailImages?.indexOfPhoto(uuid) { viewPhoto(page) }
                },
                onPick: { [weak self] jpeg in self?.setPhoto(copyUuid: uuid, jpeg: jpeg) },
                onRemove: { [weak self] in self?.removePhoto(copyUuid: uuid) }
            )
            onDelete = { [weak self] in try await self?.delete(copyId: copyId) }
        }
        return CopySheetRequest(
            title: detail.title,
            copy: copy,
            prints: detail.prints,
            collections: state.collections,
            initialCollectionIds: collectionIds(of: copyId),
            onSave: { [weak self] saved, ids in try await self?.save(saved, collectionIds: ids) },
            onDelete: onDelete,
            onCreateCollection: { [weak self] name, description in self?.createCollection(name: name, description: description) },
            photo: photo
        )
    }

    // MARK: Observation

    private func start() {
        guard !running else { return }
        running = true
        if let store = services.store {
            observers.append(observe(store.observeCardDetail(cardId: cardId, language: language)) { [weak self] in self?.apply($0) })
            observers.append(observe(store.observeCustomCollections()) { [weak self] in self?.state.collections = $0 })
            observers.append(observe(store.observeMemberships()) { [weak self] in self?.state.memberships = $0 })
            observers.append(observe(store.observeCollectionCopyIds()) { [weak self] in self?.state.collectionCopyIds = $0 })
        } else {
            // Nothing knows the card: "This card is not on this device".
            state.loading = false
        }
        if let images = services.images {
            observers.append(observe(images.observeCopiesWithPhoto()) { [weak self] in self?.state.photos.copyUuids = $0 })
        }
        if let prices = services.prices {
            observers.append(observe(prices.observe(cardId: cardId)) { [weak self] in self?.state.prices = $0 })
        }
        loadPrices()
        applyPro()
    }

    private func stop() {
        running = false
        for task in observers { task.cancel() }
        observers = []
        for task in [wantedTask, alertsTask, historyTask, priceTask] { task?.cancel() }
        wantedTask = nil
        wantedKey = nil
        alertsTask = nil
        historyTask = nil
        priceTask = nil
        chart.stop()
    }

    private func apply(_ detail: CardDetail?) {
        state.detail = detail
        state.loading = false
        // `wanted`: `map { card key }.distinctUntilChanged().flatMapLatest { observeWanted }`.
        let key = detail?.card.key
        guard key != wantedKey else { return }
        wantedKey = key
        wantedTask?.cancel()
        wantedTask = nil
        guard let key, let store = services.store else {
            wanted = false
            return
        }
        wantedTask = observe(store.observeWanted(key)) { [weak self] in self?.wanted = $0 }
    }

    private func applyPro() {
        chart.update(isPro: isPro, cardIds: [cardId])
        alertsTask?.cancel()
        alertsTask = nil
        if isPro, let store = services.alerts {
            let cardId = cardId
            alertsTask = observe(store.observeAll()) { [weak self] all in self?.alerts = all.filter { $0.cardId == cardId } }
        } else {
            alerts = nil
        }
        observeHistoryRows()
    }

    /// The history rows of the chart's range; the old rows stay until the new range's arrive.
    private func observeHistoryRows() {
        historyTask?.cancel()
        historyTask = nil
        guard running, isPro, let repository = services.history else { return }
        historyTask = observe(repository.observeCard(cardId: cardId, from: chart.from)) { [weak self] in self?.historyRows = $0 }
    }

    private func loadPrices() {
        priceTask?.cancel()
        guard let prices = services.prices else {
            state.priceLoad = .failed
            return
        }
        state.priceLoad = .loading
        let ids: Set<String> = [cardId]
        priceTask = Task { [weak self] in
            let result = await prices.refresh(cardIds: ids, force: false)
            guard !Task.isCancelled else { return }
            self?.state.priceLoad = PriceLoad(result)
        }
    }

    private func observe<T: Sendable>(_ stream: AsyncStream<T>, _ apply: @escaping @MainActor @Sendable (T) -> Void) -> Task<Void, Never> {
        Task {
            for await value in stream {
                if Task.isCancelled { return }
                apply(value)
            }
        }
    }
}

/// The copy sheet's write had no store to go to (no database in this build).
struct CopyStoreMissing: Error {}
