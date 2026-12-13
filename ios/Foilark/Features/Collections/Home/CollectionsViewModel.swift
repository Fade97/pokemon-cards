// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import Observation

/// Cards fanned on the featured set cover.
private let featuredArt = 3

/// A set on the collections screen: completion, the owned slot numbers, its value, and a few owned cards for the
/// featured cover's artwork (newest first). Port of `SetRowUi` in `CollectionsViewModels.kt`.
struct SetRowUi: Sendable, Hashable {
    var completion: SetCompletion
    /// Owned slots as `slotNumberKey`s (Kotlin `numberKey`), the same keys the set detail's checklist uses.
    var ownedSlots: Set<String>
    var value: CollectionValue? = nil
    /// Oldest date among the prices `value` sums, shown with it so a set's value keeps its basis in view (#218).
    var priceDate: Instant? = nil
    var series: String? = nil
    var art: [CardEntity] = []
    /// The market `value` comes from, named even when nothing is priced there ("No TCGplayer price", #221).
    var source: PriceSource = .cardmarket

    /// Owned numbers counted like the set detail's header (`006` and `6` are one slot), so the row, the cover and the
    /// set detail always agree: base numbers of the printed total, secret rares apart (#132).
    var progress: SetProgress { setProgress(ownedSlots, printedTotal: completion.printedTotal) }
}

/// Port of `CollectionsUiState`.
struct CollectionsUiState: Sendable, Equatable {
    var loading = true
    var languages: [String] = []
    var selectedLanguages: Set<String> = []
    var totalCopies = 0
    /// Every set in the language filter, by region and name; the featured one is among them.
    var sets: [SetRowUi] = []
    /// The set on the foil cover (#156), see `CollectionsHome.featuredSet`.
    var featured: SetRowUi? = nil
    /// Whether `featured` is the user's pinned set rather than the most valuable one.
    var featuredPinned = false
    var collections: [CollectionSummary] = []
    /// Value of every copy in the main market, all languages (the header says so).
    var value: CollectionValue? = nil
    var source: PriceSource = .cardmarket
    /// Oldest date among the prices the value sums (`PriceSelection.totalDate`).
    var priceDate: Instant? = nil
    /// Each custom collection's cover by collection id (#172); empty binders have none.
    var covers: [Int64: CollectionsHome.BinderCover] = [:]
    /// The All cards row's cover: the most valuable card overall.
    var allCardsCover: CollectionsHome.BinderCover? = nil
    /// Own photos, so a cover shows the user's photo where they prefer it (ADR 0009).
    var photos = OwnPhotos()

    /// The sets below the foil cover: every set except the featured one, in their order.
    var otherSets: [SetRowUi] { sets.filter { $0.completion.setId != featured?.completion.setId } }
}

/// The three views of the Collections home (#164), switched below the value header so binders and the wishlist don't
/// sink below every set. In switch order. Kotlin `CollectionsView`; renamed because `CollectionsView` is the screen.
enum CollectionsViewKind: String, CaseIterable, Sendable {
    case sets = "SETS"
    case binders = "BINDERS"
    case wishlist = "WISHLIST"

    /// The view stored under `name` (`AppSettings.collectionsView`); sets when nothing or an unknown name is stored.
    static func fromStored(_ name: String?) -> CollectionsViewKind {
        allCases.first { $0.rawValue == name } ?? .sets
    }
}

/// A recap the Collections home offers (#175); `new` until opened.
struct RecapEntry: Sendable, Hashable {
    let period: RecapPeriod
    let new: Bool
}

/// The Collections home (Pearl, ADR 0014). Port of `CollectionsViewModel` plus the home's `WishlistViewModel`:
/// the value summary, the sets with their completion and weekly trend, the binders with their covers, the wishlist and
/// the recaps.
///
/// `run()` observes the collection for as long as the screen is on; the screen starts it with `.task`. Every input
/// keeps its latest value and the state is rebuilt from all of them, as Kotlin's `combine` does.
@MainActor
@Observable
final class CollectionsViewModel {
    private(set) var state = CollectionsUiState()
    /// The view below the value header (#164); starts on the one shown last, see `showView`.
    private(set) var view: CollectionsViewKind
    /// Each set's value change over the last 7 days, by set id (#173, #186). Sets without a week of prices are missing.
    private(set) var weeklyChanges: [String: any WeeklyTrend] = [:]
    /// Recaps ready to look at (#175).
    private(set) var recaps: [RecapEntry] = []
    /// The recap on screen, computed only while one is open.
    private(set) var recap: Recap?
    /// Wishlist entries (#134); nil while they load.
    private(set) var wishlist: [WantedWithCard]?

    /// Wishlist entries the user has no copy of yet, for the wishlist row (`observeWishlistCount`).
    var wishlistCount: Int { wishlist?.filter { !$0.found }.count ?? 0 }

    @ObservationIgnored private let source: any CollectionsHomeSource
    @ObservationIgnored private let saveView: (String) -> Void
    @ObservationIgnored private let markRecapOpened: (String) -> Void
    @ObservationIgnored private let localToday: () -> LocalDate
    @ObservationIgnored private let zone: TimeZone

    // Inputs (`combine` sources)
    @ObservationIgnored private var selected: Set<String> = []
    @ObservationIgnored private var copies: [CopyWithCard]?
    @ObservationIgnored private var collections: [CollectionSummary]?
    @ObservationIgnored private var members: [Int64: Set<Int64>]?
    @ObservationIgnored private var prices: [String: [CachedPriceEntity]] = [:]
    @ObservationIgnored private var photoUuids: Set<String> = []
    @ObservationIgnored private var weekHistory: [String: [PriceHistoryEntity]]?
    @ObservationIgnored private var recapHistory: [String: [PriceHistoryEntity]]?
    @ObservationIgnored private var opened: Set<String>
    @ObservationIgnored private var openPeriod: RecapPeriod?
    @ObservationIgnored private(set) var priceSource: PriceSource
    @ObservationIgnored private(set) var isPro: Bool
    @ObservationIgnored private var pinnedSet: String?
    @ObservationIgnored private var preferOwnPhotos: Bool

    /// The Pro portfolio chart's range and fetch state (#17), and the cached history from its first day on.
    let portfolioChart: HistoryChart
    private(set) var portfolioRows: [String: [PriceHistoryEntity]] = [:]
    @ObservationIgnored private var portfolioTask: Task<Void, Never>?
    /// Which `run` owns the background tasks: SwiftUI may start a new `.task` before the cancelled one has cleaned up.
    @ObservationIgnored private var runGeneration = 0

    @ObservationIgnored private var refreshedIds: Set<String>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var historyTask: Task<Void, Never>?
    @ObservationIgnored private var recapTask: Task<Void, Never>?

    init(
        source: any CollectionsHomeSource,
        priceSource: PriceSource = .cardmarket,
        isPro: Bool = false,
        pinnedSet: String? = nil,
        storedView: String? = nil,
        saveView: @escaping (String) -> Void = { _ in },
        openedRecaps: Set<String> = [],
        markRecapOpened: @escaping (String) -> Void = { _ in },
        preferOwnPhotos: Bool = false,
        today: @escaping () -> LocalDate = { Instant.now().localDate(in: .current) },
        zone: TimeZone = .current
    ) {
        self.source = source
        self.portfolioChart = HistoryChart(repository: source.historyRepository)
        self.priceSource = priceSource
        self.isPro = isPro
        self.pinnedSet = pinnedSet
        self.view = CollectionsViewKind.fromStored(storedView)
        self.saveView = saveView
        self.opened = openedRecaps
        self.markRecapOpened = markRecapOpened
        self.preferOwnPhotos = preferOwnPhotos
        self.localToday = today
        self.zone = zone
    }

    // MARK: Observing

    /// Observes the collection, prices, photos and wishlist until the calling task is cancelled.
    func run() async {
        let source = source
        runGeneration += 1
        let generation = runGeneration
        startHistory()
        observePortfolio()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { for await value in source.observeAllCopies() { await self.receiveCopies(value) } }
            group.addTask { for await value in source.observeCustomCollections() { await self.receiveCollections(value) } }
            group.addTask { for await value in source.observeCollectionCopyIds() { await self.receiveMembers(value) } }
            group.addTask { for await value in source.observePrices() { await self.receivePrices(value) } }
            group.addTask { for await value in source.observeCopiesWithPhoto() { await self.receivePhotos(value) } }
            group.addTask { for await value in source.observeWishlist() { await self.receiveWishlist(value) } }
        }
        // A newer run started meanwhile (the view's task restarted): its tasks are not ours to stop.
        guard generation == runGeneration else { return }
        refreshTask?.cancel()
        historyTask?.cancel()
        recapTask?.cancel()
        portfolioTask?.cancel()
        portfolioChart.stop()
    }

    private func receiveCopies(_ value: [CopyWithCard]) {
        copies = value
        recompute()
        portfolioChart.update(isPro: isPro, cardIds: Set(value.map(\.card.id)))
        // Keep the cached prices of owned cards fresh (Android `init`: `collectLatest { prices.refresh(it) }`).
        let ids = Set(value.map(\.card.id))
        if ids != refreshedIds {
            refreshedIds = ids
            refreshTask?.cancel()
            let source = source
            let pro = isPro
            refreshTask = Task {
                await source.refreshPrices(cardIds: ids)
                // Pro: the weekly amounts come from the history the portfolio chart's refresh fetches on Android.
                if pro, !ids.isEmpty, !Task.isCancelled {
                    await source.refreshHistory(cardIds: ids, from: WeeklyPriceChange.from(source.today()))
                }
            }
        }
    }

    private func receiveCollections(_ value: [CollectionSummary]) {
        collections = value
        recompute()
    }

    private func receiveMembers(_ value: [Int64: Set<Int64>]) {
        members = value
        recompute()
    }

    private func receivePrices(_ value: [String: [CachedPriceEntity]]) {
        prices = value
        recompute()
    }

    private func receivePhotos(_ value: Set<String>) {
        photoUuids = value
        recompute()
    }

    private func receiveWishlist(_ value: [WantedWithCard]) {
        wishlist = value
    }

    /// The history window of the weekly change, only with Pro (`isPro.flatMapLatest`).
    private func startHistory() {
        historyTask?.cancel()
        historyTask = nil
        weekHistory = nil
        guard isPro else { return }
        let source = source
        historyTask = Task { [weak self] in
            for await rows in source.observeHistory(from: WeeklyPriceChange.from(source.today())) {
                guard let self, !Task.isCancelled else { return }
                self.weekHistory = rows
                self.recomputeWeekly()
            }
        }
    }

    // MARK: Portfolio (#17)

    /// Every copy, as in the value header, valued with each day's prices (Android `portfolio`). Nil without Pro.
    var portfolio: HistoryUiState? {
        guard isPro, let copies else { return nil }
        let points = PriceHistorySelection.portfolio(
            copies.map(\.copy), historyByCard: portfolioRows, source: priceSource, from: portfolioChart.from
        ).map { PricePoint(date: $0.date, amountMinor: $0.valueMinor) }
        return HistoryUiState(
            range: portfolioChart.range, points: points, currency: priceSource.currency, status: portfolioChart.status
        )
    }

    func setPortfolioRange(_ range: HistoryRange) {
        portfolioChart.setRange(range)
        observePortfolio()
    }

    /// The cached history of the chart's range, again after every change; only with Pro.
    private func observePortfolio() {
        portfolioTask?.cancel()
        portfolioTask = nil
        guard isPro else {
            portfolioRows = [:]
            return
        }
        let source = source
        let from = portfolioChart.from
        portfolioTask = Task { [weak self] in
            for await rows in source.observeHistory(from: from) {
                guard let self, !Task.isCancelled else { return }
                self.portfolioRows = rows
            }
        }
    }

    // MARK: Inputs from settings

    /// The main market changed in Settings.
    func setPriceSource(_ value: PriceSource) {
        guard value != priceSource else { return }
        priceSource = value
        recompute()
    }

    /// Pro turned on or off (`isPro.distinctUntilChanged()`).
    func setPro(_ value: Bool) {
        guard value != isPro else { return }
        isPro = value
        startHistory()
        observePortfolio()
        recomputeWeekly()
        refreshedIds = nil
        if let copies { receiveCopies(copies) }
    }

    /// The set pinned to the foil cover in the set detail (`settings.featuredSetFlow`).
    func setPinnedSet(_ value: String?) {
        guard value != pinnedSet else { return }
        pinnedSet = value
        recompute()
    }

    func setPreferOwnPhotos(_ value: Bool) {
        guard value != preferOwnPhotos else { return }
        preferOwnPhotos = value
        recompute()
    }

    // MARK: Actions

    /// Switches the home to `view` and remembers it for the next start.
    func showView(_ view: CollectionsViewKind) {
        self.view = view
        saveView(view.rawValue)
    }

    func toggleLanguage(_ language: String?) {
        if let language {
            if selected.contains(language) { selected.remove(language) } else { selected.insert(language) }
        } else {
            selected = []
        }
        recompute()
    }

    func createCollection(name: String, description: String?) {
        let source = source
        Task { try? await source.createCollection(name: name, description: description) }
    }

    func removeFromWishlist(_ entry: WantedWithCard) {
        let source = source
        Task { try? await source.removeFromWishlist(entry.card.key) }
    }

    /// Opens the recap of `period`; with Pro it also loads the price history back to its start.
    func showRecap(_ period: RecapPeriod) {
        openPeriod = period
        markRecapOpened(period.key)
        opened.insert(period.key)
        recapHistory = nil
        recomputeRecaps()
        recomputeRecap()
        recapTask?.cancel()
        recapTask = nil
        guard isPro else { return }
        let source = source
        let ids = Set((copies ?? []).map(\.copy.cardId))
        recapTask = Task { [weak self] in
            if !ids.isEmpty { await source.refreshHistory(cardIds: ids, from: period.start) }
            for await rows in source.observeHistory(from: period.start) {
                guard let self, !Task.isCancelled else { return }
                self.recapHistory = rows
                self.recomputeRecap()
            }
        }
    }

    func closeRecap() {
        openPeriod = nil
        recap = nil
        recapTask?.cancel()
        recapTask = nil
    }

    // MARK: State (`combine` bodies)

    private func recompute() {
        recomputeState()
        recomputeWeekly()
        recomputeRecaps()
        recomputeRecap()
    }

    private func recomputeState() {
        guard let copies, let collections, let members else { return }
        let source = priceSource
        let chosen = selected
        let languages = CollectionRules.ownedLanguages(copies.map(\.copy))
        let inFilter = copies.filter { chosen.isEmpty || chosen.contains($0.card.language) }
        var bySet: [String: [CopyWithCard]] = [:]
        for item in inFilter { bySet[item.set.id, default: []].append(item) }
        let completion = CollectionRules.setCompletion(copies, languages: chosen.isEmpty ? nil : chosen)
        let sets = completion.map { completion -> SetRowUi in
            let setCopies = bySet[completion.setId] ?? []
            var seenArt = Set<String>()
            let cards = setCopies.map(\.card).filter { seenArt.insert($0.id).inserted }
            // `sortedBy { imageUrl == null }`: cards with art first, each group in its order.
            let art = cards.filter { $0.imageUrl != nil } + cards.filter { $0.imageUrl == nil }
            return SetRowUi(
                completion: completion,
                ownedSlots: Set(setCopies.map { slotNumberKey($0.card.localId) }),
                value: PriceSelection.total(setCopies.map(\.copy), pricesByCard: prices, source: source),
                priceDate: PriceSelection.totalDate(setCopies.map(\.copy), pricesByCard: prices, source: source),
                series: setCopies.first.map(\.set.series).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 },
                art: Array(art.prefix(featuredArt)),
                source: source
            )
        }
        let featured = CollectionsHome.featuredSet(sets, pinnedId: pinnedSet)
        // Binder covers (#172) from every copy, whatever the language filter: a binder looks the same in every view.
        var quotes: [Int64: PriceQuote] = [:]
        for item in copies {
            if let quote = PriceSelection.copyQuote(prices[item.card.id] ?? [], primary: source, copy: item.copy) {
                quotes[item.copy.id] = quote
            }
        }
        var covers: [Int64: CollectionsHome.BinderCover] = [:]
        for collection in collections {
            guard let ids = members[collection.id] else { continue }
            let inBinder = copies.filter { ids.contains($0.copy.id) }
            if let cover = CollectionsHome.binderCover(
                inBinder, pickedUuid: collection.coverCopyUuid, quotes: quotes, currency: source.currency
            ) {
                covers[collection.id] = cover
            }
        }
        state = CollectionsUiState(
            loading: false,
            languages: languages,
            selectedLanguages: chosen.intersection(languages),
            totalCopies: copies.reduce(0) { $0 + $1.copy.quantity },
            sets: sets,
            featured: featured,
            featuredPinned: featured != nil && featured?.completion.setId == pinnedSet,
            collections: collections,
            value: PriceSelection.total(copies.map(\.copy), pricesByCard: prices, source: source),
            source: source,
            priceDate: PriceSelection.totalDate(copies.map(\.copy), pricesByCard: prices, source: source),
            covers: covers,
            allCardsCover: CollectionsHome.binderCover(copies, pickedUuid: nil, quotes: quotes, currency: source.currency),
            photos: OwnPhotos(copyUuids: photoUuids, preferOwn: preferOwnPhotos)
        )
    }

    /// `weeklyChanges`: for the same copies and market as the set row's value (the language filter applies). Pro gets
    /// the amounts from the history, free users only the direction from the week-ago prices in the cached price files.
    private func recomputeWeekly() {
        guard let copies else { return }
        let chosen = selected
        let today = source.today()
        var bySet: [String: [OwnedCopyEntity]] = [:]
        for item in copies where chosen.isEmpty || chosen.contains(item.card.language) {
            bySet[item.set.id, default: []].append(item.copy)
        }
        var out: [String: any WeeklyTrend] = [:]
        for (setId, setCopies) in bySet {
            if isPro {
                guard let rows = weekHistory else { continue }
                if let change = WeeklyPriceChange.ofCopies(
                    setCopies, pricesByCard: prices, historyByCard: rows, source: priceSource, today: today
                ) {
                    out[setId] = change
                }
            } else if let direction = WeeklyPriceChange.directionOfCopies(
                setCopies, pricesByCard: prices, source: priceSource, today: today
            ) {
                out[setId] = direction
            }
        }
        weeklyChanges = out
    }

    /// `recaps`: last month all through this month, last year in January, each only when something was added in it.
    private func recomputeRecaps() {
        guard let copies else { return }
        let zone = zone
        recaps = RecapPeriod.ready(localToday())
            .filter { period in copies.contains { period.contains($0.copy.createdAt, zone: zone) } }
            .map { RecapEntry(period: $0, new: !opened.contains($0.key)) }
    }

    /// `recap`: from the collection as it is now and, with Pro, the cached price history (ADR 0012).
    private func recomputeRecap() {
        guard let period = openPeriod, let copies else { return }
        recap = Recaps.build(
            period, copies: copies, pricesByCard: prices, source: priceSource,
            history: isPro ? (recapHistory ?? [:]) : nil, zone: zone
        )
    }
}
