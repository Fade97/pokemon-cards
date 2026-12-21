// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import Observation

/// Android `CollectionDetailUiState`.
struct CollectionDetailUiState: Equatable, Sendable {
    var loading = true
    /// Nil for All cards.
    var collection: CollectionEntity? = nil
    var missing = false
    var copies: [CopyWithCard] = []
    var sort: CollectionDetail.CopySort = .value
    var value: CollectionValue? = nil
    /// Current price of each copy (by copy id) in the main market, per card.
    var quotes: [Int64: PriceQuote] = [:]
    /// A custom collection's cover (#172), picked or automatic; nil for All cards and empty binders.
    var cover: CollectionDetail.BinderCover? = nil
    /// What the automatic cover shows, for the picker's Automatic choice (#172).
    var automaticCover: CopyWithCard? = nil
    /// The cards the cover picker offers (#172), one per print, most valuable first.
    var coverChoices: [CopyWithCard] = []
    var photos = OwnPhotos()

    var cardCount: Int { CollectionDetail.cardCount(copies) }
}

/// A custom collection or All cards (#139, #172, #173, #174): the copies in it, sortable, each with its price and that
/// price's weekly change (#173; direction only without Pro, #186). Port of `CollectionDetailViewModel` in
/// `ui/collections/CollectionsViewModels.kt`.
///
/// `run()` observes everything for as long as the screen is on; the screen starts it with `.task`. Pro, the main market
/// and the own-photo preference are settings the screen passes in (`setPro`, `setSource`, `setPreferOwnPhotos`).
@MainActor
@Observable
final class CollectionDetailViewModel {
    /// A collection row id, or `AppRoute.allCards`.
    let collectionId: Int64

    private(set) var state = CollectionDetailUiState()
    /// The weekly change of each copy's price as its row shows it (per card, that market and printing), by copy id: Pro
    /// (#173) with the amounts from the history, free users (#186) only the direction, from the week-ago prices in the
    /// cached price files. Copies without a week of prices are missing.
    private(set) var weeklyChanges: [Int64: any WeeklyTrend] = [:]
    /// Names of the other binders, so a rename can't make two look the same (#221).
    private(set) var otherBinderNames: Set<String> = []
    private(set) var isPro: Bool
    private(set) var source: PriceSource

    @ObservationIgnored private let services: CollectionDetailServices
    @ObservationIgnored private let chooseScanTarget: @MainActor (CollectionEntity?) -> Void
    @ObservationIgnored private let clock: @Sendable () -> Instant
    @ObservationIgnored private var running = false
    @ObservationIgnored private var observers: [Task<Void, Never>] = []
    @ObservationIgnored private var copiesTask: Task<Void, Never>?
    @ObservationIgnored private var historyTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    // The inputs `state` is combined from.
    @ObservationIgnored private var collection: CollectionEntity?
    @ObservationIgnored private var rawCopies: [CopyWithCard] = []
    @ObservationIgnored private var loadedSource = false
    @ObservationIgnored private var priceMap: [String: [CachedPriceEntity]] = [:]
    @ObservationIgnored private var historyRows: [String: [PriceHistoryEntity]] = [:]
    @ObservationIgnored private var cardIds: Set<String> = []

    /// `chooseScanTarget`: makes a collection the scan target (`ScanTargetChoice.choose`); nil is All Cards.
    init(
        services: CollectionDetailServices,
        collectionId: Int64,
        isPro: Bool = false,
        source: PriceSource = .cardmarket,
        preferOwnPhotos: Bool = false,
        chooseScanTarget: @escaping @MainActor (CollectionEntity?) -> Void = { _ in },
        clock: @escaping @Sendable () -> Instant = { .now() }
    ) {
        self.services = services
        self.collectionId = collectionId
        self.isPro = isPro
        self.source = source
        self.chooseScanTarget = chooseScanTarget
        self.clock = clock
        state.photos.preferOwn = preferOwnPhotos
    }

    var isAllCards: Bool { collectionId == AppRoute.allCards }

    /// Observes the collection, prices and settings-dependent parts until the calling task is cancelled.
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
        if running {
            applyPro()
            recompute()
        }
    }

    /// The user's main market (`primaryPriceSource`).
    func setSource(_ market: PriceSource) {
        guard market != source else { return }
        source = market
        if running { recompute() }
    }

    func setPreferOwnPhotos(_ prefer: Bool) {
        if state.photos.preferOwn != prefer { state.photos.preferOwn = prefer }
    }

    // MARK: Actions

    func setSort(_ sort: CollectionDetail.CopySort) {
        guard sort != state.sort else { return }
        state.sort = sort
        if running { recompute() }
    }

    /// Makes this collection the scan target and then `openScan()`s (#174), so the first scans of an empty binder land
    /// in it. All cards keeps the current target: every scan goes there anyway.
    func scanHere(openScan: () -> Void) {
        if let collection = state.collection { chooseScanTarget(collection) }
        openScan()
    }

    /// Saves the edit sheet: name, description and the cover, a copy uuid or nil for the automatic one (#172).
    func update(name: String, description: String?, coverCopyUuid: String?) {
        guard let store = services.store else { return }
        let id = collectionId
        Task { try? await store.updateCollection(id: id, name: name, description: description, coverCopyUuid: coverCopyUuid) }
    }

    func delete() {
        guard let store = services.store else { return }
        let id = collectionId
        Task { try? await store.deleteCollection(id: id) }
    }

    // MARK: Observation

    private func start() {
        guard !running else { return }
        running = true
        if let store = services.store {
            if isAllCards {
                copiesTask = observe(store.observeAllCopies()) { [weak self] in self?.applyCopies($0) }
            } else {
                // `observeCollection(id).flatMapLatest { observeCopiesInCollection(id) }`
                observers.append(observe(store.observeCollection(id: collectionId)) { [weak self] in self?.applyCollection($0) })
            }
            let id = collectionId
            observers.append(observe(store.observeCustomCollections()) { [weak self] list in
                self?.otherBinderNames = Set(list.filter { $0.id != id }.map { CollectionDetail.binderNameKey($0.name) })
            })
        } else {
            loadedSource = true
            state.loading = false
            state.missing = !isAllCards
        }
        if let prices = services.prices {
            observers.append(observe(prices.observeAll()) { [weak self] in
                self?.priceMap = $0
                self?.recompute()
            })
        }
        if let images = services.images {
            observers.append(observe(images.observeCopiesWithPhoto()) { [weak self] in
                self?.state.photos.copyUuids = $0
            })
        }
        applyPro()
    }

    private func stop() {
        running = false
        for task in observers { task.cancel() }
        observers = []
        for task in [copiesTask, historyTask, refreshTask] { task?.cancel() }
        copiesTask = nil
        historyTask = nil
        refreshTask = nil
    }

    private func applyCollection(_ next: CollectionEntity?) {
        collection = next
        guard let store = services.store else { return }
        if next == nil {
            copiesTask?.cancel()
            copiesTask = nil
            rawCopies = []
            loadedSource = true
            recompute()
        } else if copiesTask == nil {
            copiesTask = observe(store.observeCopiesInCollection(id: collectionId)) { [weak self] in self?.applyCopies($0) }
            recompute()
        } else {
            recompute()
        }
    }

    private func applyCopies(_ copies: [CopyWithCard]) {
        rawCopies = copies
        loadedSource = true
        recompute()
    }

    /// The `combine(source, sort, prices, primarySource, photos)` of Android's `state`, and the weekly changes after it.
    private func recompute() {
        guard loadedSource else { return }
        let copies = rawCopies
        let market = source
        let quotes = copies.reduce(into: [Int64: PriceQuote]()) { result, item in
            if let quote = PriceSelection.copyQuote(priceMap[item.card.id] ?? [], primary: market, copy: item.copy) {
                result[item.copy.id] = quote
            }
        }
        let value = PriceSelection.total(copies.map(\.copy), pricesByCard: priceMap, source: market)
        let collection = collection
        var next = state
        next.loading = false
        next.collection = collection
        next.missing = !isAllCards && collection == nil
        next.copies = CollectionDetail.sortCopies(copies, sort: state.sort, quotes: quotes, totalCurrency: value.currency)
        next.value = value
        next.quotes = quotes
        next.cover = collection.flatMap {
            CollectionDetail.binderCover(copies, pickedUuid: $0.coverCopyUuid, quotes: quotes, currency: value.currency)
        }
        next.automaticCover = collection.flatMap {
            _ in CollectionDetail.binderCover(copies, pickedUuid: nil, quotes: quotes, currency: value.currency)?.copy
        }
        next.coverChoices = collection.map {
            CollectionDetail.coverChoices(copies, pickedUuid: $0.coverCopyUuid, quotes: quotes, currency: value.currency)
        } ?? []
        if next != state { state = next }
        updateCardIds(Set(copies.map(\.card.id)))
        updateWeeklyChanges()
    }

    // MARK: Weekly change

    private func today() -> LocalDate {
        services.history?.today() ?? clock().localDate(in: TimeZone(identifier: "UTC") ?? .gmt)
    }

    /// Pro (#173): the cached history from the week's first day on; the rows are observed while Pro is on.
    private func applyPro() {
        historyTask?.cancel()
        historyTask = nil
        historyRows = [:]
        guard isPro, let history = services.history else { return }
        let from = WeeklyPriceChange.from(history.today())
        historyTask = observe(history.observeAll(from: from)) { [weak self] rows in
            self?.historyRows = rows
            self?.updateWeeklyChanges()
        }
        refreshHistory()
    }

    private func updateCardIds(_ ids: Set<String>) {
        guard ids != cardIds else { return }
        cardIds = ids
        refreshHistory()
    }

    /// Usually cached by the Collections screen's portfolio chart already; this fills what it lacks (a card added since).
    /// Months the cache has are not asked again.
    private func refreshHistory() {
        refreshTask?.cancel()
        refreshTask = nil
        guard running, isPro, !cardIds.isEmpty, let history = services.history else { return }
        let ids = cardIds
        refreshTask = Task {
            _ = await history.refresh(cardIds: ids, from: WeeklyPriceChange.from(history.today()))
        }
    }

    /// "Today" is read on every update, so a screen left open past midnight (UTC) still judges staleness by the real
    /// date.
    private func updateWeeklyChanges() {
        let today = today()
        var changes: [Int64: any WeeklyTrend] = [:]
        for item in state.copies {
            guard let quote = state.quotes[item.copy.id] else { continue }
            if !isPro {
                if let direction = WeeklyPriceChange.directionOfQuote(priceMap[item.card.id] ?? [], quote: quote, today: today) {
                    changes[item.copy.id] = direction
                }
            } else if services.history != nil,
                      let change = WeeklyPriceChange.ofQuote(historyRows[item.card.id] ?? [], quote: quote, today: today) {
                changes[item.copy.id] = change
            }
        }
        weeklyChanges = changes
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
