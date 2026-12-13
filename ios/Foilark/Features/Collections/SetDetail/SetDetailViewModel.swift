// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import Observation

/// Set detail (ADR 0010, Pearl in ADR 0014): the set as a grid with one slot per number. Port of
/// `SetDetailViewModel` in `CollectionsViewModels.kt`.
///
/// The screen starts `run()` with `.task`: it observes the set (re-subscribing when the languages change), the
/// wishlist, the prices and the own photos for as long as the screen is on. Android does its one-time work in the view
/// model's `init`; a SwiftUI model can be built more than once, so here it is `start()`, called once by `run()`.
@MainActor
@Observable
final class SetDetailViewModel {
    let setId: String

    private(set) var loading = true
    private(set) var detail: SetDetail?
    /// The languages `detail` was built for; empty means all of them. Lags the choice by one emission, so the header,
    /// the value and the share data always read the pair they belong to (#250).
    private(set) var selectedLanguages: Set<String>
    private(set) var wantedNumbers: Set<String> = []
    private(set) var legendShown: Bool
    var mode: SetViewMode = .compact
    private(set) var filter: SlotFilter = .all
    /// The slot whose bar is open (`localId`); only a slot the grid shows can be selected (#250).
    private(set) var selectedKey: String?

    /// A milestone of this set reached since it was last celebrated (#169); the screen shows it once, then
    /// `dismissMilestone`.
    private(set) var milestone: Milestone?
    /// Numbers (`slotNumberKey`) filled since the last visit (#169): each pulses once. None on the first visit.
    private(set) var newSlots: Set<String> = []

    private var prices: [String: [CachedPriceEntity]] = [:]
    private var photoUuids: Set<String> = []

    @ObservationIgnored private let source: any SetDetailSource
    @ObservationIgnored private let settings: any SetDetailSettings
    @ObservationIgnored private let celebrate: @MainActor (_ setId: String, _ language: String, _ copies: [CopyWithCard]) async -> Milestone?
    @ObservationIgnored private let lastVisit: Int64?
    @ObservationIgnored private let now: @Sendable () -> Int64
    /// The languages the user chose (`selected` in Android): the live choice, ahead of `selectedLanguages`.
    @ObservationIgnored private var chosen: Set<String>
    @ObservationIgnored private var started = false
    @ObservationIgnored private var settled = false
    @ObservationIgnored private var rawWanted: [WantedWithCard] = []
    @ObservationIgnored private var pulsed: Set<String> = []
    @ObservationIgnored private var selectionChanges: AsyncStream<Set<String>>.Continuation?
    @ObservationIgnored private var appliedTask: Task<Void, Never>?

    /// - `languages`: the ones chosen on Collections (#218), the route's `languages`; empty for all.
    /// - `celebrate`: the milestone check (`SetDetailCelebrator.celebrate`); none by default.
    init(
        setId: String,
        languages: Set<String> = [],
        source: any SetDetailSource,
        settings: any SetDetailSettings,
        celebrate: @escaping @MainActor (_ setId: String, _ language: String, _ copies: [CopyWithCard]) async -> Milestone? = { _, _, _ in nil },
        now: @escaping @Sendable () -> Int64 = { Instant.now().epochMilliseconds }
    ) {
        self.setId = setId
        self.source = source
        self.settings = settings
        self.celebrate = celebrate
        self.now = now
        // Read before this visit is recorded: what is new is what came after the last one.
        lastVisit = settings.setVisitedAt(setId)
        chosen = languages
        selectedLanguages = languages
        // Already right on the first frame, so the legend never pops in under the filters.
        legendShown = SetLegend.showsOnVisit(pastVisits: settings.setLegendVisits)
    }

    // MARK: Reading

    /// The market `value` comes from.
    var primarySource: PriceSource { settings.primaryPriceSource }

    /// Whether the user pinned this set to the Collections foil cover (#156).
    var pinned: Bool { settings.featuredSet == setId }

    var photos: OwnPhotos { OwnPhotos(copyUuids: photoUuids, preferOwn: settings.preferOwnPhotos) }

    /// The slots the grid shows for the current filter.
    var shownSlots: [SetSlot] { detail?.slots.filteredBy(filter) ?? [] }

    /// The missing slot whose bar is open, if the grid still shows it.
    var selectedSlot: SetSlot? {
        guard let selectedKey else { return nil }
        return shownSlots.first { $0.localId == selectedKey }
    }

    private var ownedCopies: [OwnedCopyEntity] {
        guard let detail else { return [] }
        return detail.copies
            .filter { selectedLanguages.isEmpty || selectedLanguages.contains($0.card.language) }
            .map(\.copy)
    }

    /// Value of the owned copies in the chosen languages (`PriceSelection.total`); nil until the set is there.
    var value: CollectionValue? {
        detail == nil ? nil : PriceSelection.total(ownedCopies, pricesByCard: prices, source: primarySource)
    }

    /// Oldest price date behind `value` (`PriceSelection.totalDate`).
    var priceDate: Instant? {
        detail == nil ? nil : PriceSelection.totalDate(ownedCopies, pricesByCard: prices, source: primarySource)
    }

    /// Everything the screen draws, as one snapshot (Android `SetDetailUiState`).
    var state: SetDetailUiState {
        SetDetailUiState(
            loading: loading,
            detail: detail,
            selectedLanguages: selectedLanguages,
            mode: mode,
            filter: filter,
            photos: photos,
            value: value,
            priceDate: priceDate,
            source: primarySource,
            pinned: pinned,
            legendShown: legendShown,
            wantedNumbers: wantedNumbers
        )
    }

    /// What the share entry point gets: the set as it is shown now (Android `SetDetailScreen`'s share sheet).
    var share: SetDetailShare? {
        guard let detail else { return nil }
        let codes = selectedLanguages.isEmpty ? detail.languages : selectedLanguages.sorted()
        let label = languageChipLabel(languages: detail.languages, selected: selectedLanguages)
            ?? (detail.languages.isEmpty ? nil : detail.languages.map { $0.uppercased() }.joined(separator: ", "))
        return SetDetailShare(
            detail: detail,
            languages: label,
            wantedNumbers: wantedNumbers,
            languageCodes: Array(Set(codes)).sorted()
        )
    }

    // MARK: Running

    /// Observes the set and what it is valued with until the calling task is cancelled.
    func run() async {
        start()
        let (changes, continuation) = AsyncStream<Set<String>>.makeStream()
        selectionChanges = continuation
        continuation.yield(chosen)
        defer {
            selectionChanges = nil
            continuation.finish()
            appliedTask?.cancel()
            appliedTask = nil
        }
        async let restricted: Void = restrictToSetLanguages()
        async let observedWishlist: Void = observeWishlist()
        async let observedPrices: Void = observePrices()
        async let observedPhotos: Void = observePhotos()
        // `flatMapLatest` on the chosen languages: a new choice drops the running subscription for a new one.
        for await languages in changes {
            appliedTask?.cancel()
            appliedTask = Task { [weak self] in await self?.observeSet(languages) }
        }
        _ = await (restricted, observedWishlist, observedPrices, observedPhotos)
    }

    /// The once-per-screen work of Android's `init`: this visit is recorded, the legend counted (#165).
    private func start() {
        guard !started else { return }
        started = true
        settings.markSetVisited(setId, atMillis: now())
        legendShown = SetLegend.visit(pastVisits: settings.setLegendVisits) { settings.setLegendVisits += 1 }
    }

    /// Only the languages this set has: a language chosen on Collections that the set lacks would be an invisible
    /// filter, which the language chip can't show or clear, and owned slots would read as missing.
    private func restrictToSetLanguages() async {
        guard !chosen.isEmpty else { return }
        for await all in source.observeSetDetail(setId: setId, languages: nil) {
            guard let all else { return }
            let available = Set(all.languages)
            let restricted = chosen.intersection(available)
            if restricted != chosen {
                chosen = restricted
                selectionChanges?.yield(restricted)
            }
            return
        }
    }

    private func observeSet(_ languages: Set<String>) async {
        for await next in source.observeSetDetail(setId: setId, languages: languages.isEmpty ? nil : languages) {
            if Task.isCancelled { return }
            apply(next, languages: languages)
        }
    }

    private func observeWishlist() async {
        for await wanted in source.observeWishlist() {
            if Task.isCancelled { return }
            rawWanted = wanted
            wantedNumbers = Self.wantedNumbers(rawWanted, setId: setId, languages: selectedLanguages)
        }
    }

    private func observePrices() async {
        for await next in source.observePrices() {
            if Task.isCancelled { return }
            prices = next
        }
    }

    private func observePhotos() async {
        for await next in source.observeCopiesWithPhoto() {
            if Task.isCancelled { return }
            photoUuids = next
        }
    }

    /// Takes a set emission with the languages it was built for, and the wishlist numbers for those languages with it.
    private func apply(_ next: SetDetail?, languages: Set<String>) {
        detail = next
        selectedLanguages = languages
        wantedNumbers = Self.wantedNumbers(rawWanted, setId: setId, languages: languages)
        loading = false
        // Only a slot the grid shows can be selected: a filter or language that hides it closes its bar (#250).
        if selectedKey != nil, next != nil, selectedSlot == nil { selectedKey = nil }
        if !settled, let next {
            settled = true
            Task { await settle(next) }
        }
    }

    /// Numbers of this set's prints still wanted, in the languages shown: an English want never marks a slot of a
    /// German-only grid (#250). Android's `applied` flow.
    static func wantedNumbers(_ wanted: [WantedWithCard], setId: String, languages: Set<String>) -> Set<String> {
        var numbers = Set<String>()
        for entry in wanted where !entry.found && entry.set.id == setId && (languages.isEmpty || languages.contains(entry.card.language)) {
            numbers.insert(slotNumberKey(entry.card.localId))
        }
        return numbers
    }

    /// The first time the set is there: which numbers are new since the last visit, and the milestone to celebrate (#169).
    private func settle(_ first: SetDetail) async {
        if let lastVisit {
            newSlots = Set(first.copies.filter { $0.copy.createdAt.epochMilliseconds > lastVisit }.map { slotNumberKey($0.card.localId) })
        }
        var best: Milestone?
        for language in Set(first.copies.map(\.copy.cardLanguage)).sorted() {
            guard let reached = await celebrate(setId, language, first.copies) else { continue }
            if best == nil || reached.level > best!.level { best = reached }
        }
        milestone = best
    }

    // MARK: Actions

    /// A language chip (`nil`: all languages). A choice applies at once.
    func toggleLanguage(_ language: String?) {
        if let language {
            if chosen.contains(language) { chosen.remove(language) } else { chosen.insert(language) }
        } else {
            chosen = []
        }
        selectionChanges?.yield(chosen)
    }

    func setFilter(_ value: SlotFilter) {
        filter = value
        if selectedKey != nil, detail != nil, selectedSlot == nil { selectedKey = nil }
    }

    func setMode(_ value: SetViewMode) { mode = value }

    func toggleLegend() { legendShown.toggle() }

    /// Pins this set to the Collections foil cover, or unpins it so the most valuable set returns (#156).
    func togglePinned() {
        settings.featuredSet = pinned ? nil : setId
    }

    func dismissMilestone() { milestone = nil }

    /// A tap on a slot. An owned slot opens its card, which is returned; a missing one opens the bar below the grid
    /// instead of a new screen, so the grid can be scanned quickly. Nil when no card opens.
    func tap(_ slot: SetSlot) -> CardKey? {
        if slot.owned, let card = slot.card {
            selectedKey = nil
            return card.key
        }
        selectedKey = slot.localId
        return nil
    }

    func closeSelection() { selectedKey = nil }

    /// Whether `slot` springs once on its first showing: filled since the last visit (#169), and not again when it
    /// scrolls back into view. Never with Reduce Motion.
    func claimPulse(_ slot: SetSlot, reduceMotion: Bool) -> Bool {
        let key = slotNumberKey(slot.localId)
        return slot.owned && newSlots.contains(key) && !reduceMotion && pulsed.insert(key).inserted
    }
}
