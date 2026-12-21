// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// Collections (Pearl, ADR 0014). Port of `ui/collections/CollectionsScreen.kt`: the value summary, then a switch
/// between three views (#164) that stays at the top while the list scrolls, so binders and the wishlist never sink
/// below a long list of sets:
/// - Sets: one featured set on the foil cover and compact rows for every other set. The featured set is the one the
///   user pinned in the set detail, else the most valuable set (#156).
/// - Binders: All cards and the user's own collections.
/// - Wishlist: the wanted cards (#134), as on the wishlist screen.
/// The last view is remembered across starts (`collections_view`). With no cards yet the screen shows the empty state
/// instead, with any collections and the wishlist below it.
///
/// `scrollable: false` lays the screen out at its full height without a scroll view, for `ImageRenderer` shots.
struct CollectionsScreen: View {
    let model: CollectionsViewModel
    var scrollable = true
    var onOpenSet: (_ setId: String, _ languages: [String]) -> Void = { _, _ in }
    var onOpenCollection: (Int64) -> Void = { _ in }
    var onOpenScan: () -> Void = {}
    var onOpenWishlist: () -> Void = {}
    var onOpenCard: (_ cardId: String, _ language: String) -> Void = { _, _ in }
    var onOpenSearch: () -> Void = {}
    /// Debug builds: "Add sample data" under the empty state (`DebugTools.addSampleData`); hidden while nil.
    var onAddSampleData: (() -> Void)? = nil

    @State private var creating = false
    @State private var recapShown = false
    /// The view switch is pinned under the bar: the two read as one raised block (#221). An observable box the body
    /// never reads, so a flip redraws the switch and the bar, not the whole list (review d5b).
    @State private var pin = CollectionsSwitchPin()
    @Environment(\.horizontalSizeClass) private var sizeClass

    private static let switchId = "view-switch"

    var body: some View {
        TopLevelScaffold(
            title: CollectionsHome.text("nav_collections"),
            wordmark: true,
            actions: {
                ScanShortcut(action: onOpenScan)
                // The word's end on the 20 pt gutter (#218).
                TextAction(
                    CollectionsHome.text("collections_new"),
                    accessibilityLabel: CollectionsHome.text("collections_new_description")
                ) { creating = true }
                    .padding(.trailing, Spacing.xs)
            },
            content: { content }
        )
        // The sheet follows the open recap; closing it by a swipe closes the recap.
        .onChange(of: model.recap != nil) { _, open in recapShown = open }
        .sheet(isPresented: $recapShown, onDismiss: { model.closeRecap() }) {
            if let recap = model.recap {
                CollectionsHome.RecapSheet(recap: recap, onDone: { model.closeRecap() })
                    .escapeDismisses()
                    .presentationDetents([.large])
            }
        }
        .sheet(isPresented: $creating) {
            // c10's shared collection sheet, as the copy sheet's "New collection" uses it.
            CollectionSheet(
                mode: .create,
                takenNames: Set(model.state.collections.map { binderNameKey($0.name) }),
                onDismiss: { creating = false },
                onSave: { name, description, _ in
                    model.createCollection(name: name, description: description)
                    creating = false
                    // A new collection lives under Binders: show it there, not behind another view (#164).
                    model.showView(.binders)
                }
            )
        }
    }

    @ViewBuilder
    private var content: some View {
        if scrollable {
            ScrollViewReader { proxy in
                let show: (CollectionsViewKind) -> Void = { chosen in
                    let pastSwitch = pin.pinned
                    model.showView(chosen)
                    // Scrolled into a view, the new view starts right under the switch, without animation.
                    if pastSwitch { proxy.scrollTo(Self.switchId, anchor: .top) }
                }
                PearlScrollView {
                    // A plain stack, not a lazy one (review d5b): at the accessibility sizes the featured set is many
                    // times taller than a set row, and a lazy stack's height estimates kept changing with the rows it
                    // realised, so the scroll view re-anchored its offset on every pass and the main thread never went
                    // idle once a scroll (the accessibility audit, VoiceOver, XCUITest) left it next to that card.
                    // A collection has tens of sets, not thousands; the rows are light.
                    VStack(alignment: .leading, spacing: 0) {
                        rows(show: show)
                    }
                    .readableWidth(sizeClass)
                }
                // The switch pinned under the bar once its place in the list has scrolled away (#164, #221).
                .overlay(alignment: .top) {
                    PinnedCollectionsSwitch(view: model.view, pin: pin, sizeClass: sizeClass, onSelect: show)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                rows { model.showView($0) }
            }
            .readableWidth(sizeClass)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder
    private func rows(show: @escaping (CollectionsViewKind) -> Void) -> some View {
        let state = model.state
        if !state.loading && state.totalCopies == 0 {
            HomeEmptyCollections(onOpenScan: onOpenScan, onAddSampleData: onAddSampleData)
            // Collections made before the first card stay reachable, so they can be renamed or deleted; so does the
            // wishlist (#134), shown even when empty, so a new collector finds it and its "Find a card" (#250).
            SectionHeader(
                CollectionsHome.text("collections_yours"),
                trailing: CollectionsHome.plural("collections_count", state.collections.count + 1)
            )
            .padding(.horizontal, CollectionsHome.screenPadding)
            HomeWishlistRow(wanted: model.wishlistCount, action: onOpenWishlist)
            ForEach(state.collections, id: \.id) { collection in
                HomeCollectionRow(collection: collection, cover: nil, photos: state.photos) { onOpenCollection(collection.id) }
            }
        } else if !state.loading {
            VStack(alignment: .leading, spacing: 0) {
                HomeValueHeader(
                    state: state, portfolio: model.portfolio, onPortfolioRange: { model.setPortfolioRange($0) }
                ) { onOpenCollection(AppRoute.allCards) }
                // Ready recaps (#175) wait here, above the switch.
                ForEach(model.recaps, id: \.period) { entry in
                    CollectionsHome.RecapRow(entry: entry) { model.showRecap(entry.period) }
                }
            }
            .modifier(SwitchPinTracker(pin: pin, enabled: scrollable))
            HomeCollectionsSwitch(view: model.view, pin: pin, inList: true, onSelect: show)
                .id(Self.switchId)
            switch model.view {
            case .sets: setItems(state)
            case .binders: binderItems(state)
            case .wishlist: wishlistItems(model.wishlist)
            }
            Color.clear.frame(height: Spacing.xl)
        }
    }

    // MARK: Views

    /// Sets view: the count, language chips, the featured set on the foil cover and a row for every other set.
    @ViewBuilder
    private func setItems(_ state: CollectionsUiState) -> some View {
        SectionHeader(
            CollectionsHome.text("collections_sets"),
            trailing: CollectionsHome.plural("collections_sets_count", state.sets.count)
        )
        .padding(.horizontal, CollectionsHome.screenPadding)
        CollectionsHome.LanguageChips(
            languages: state.languages,
            selected: state.selectedLanguages,
            onToggle: { model.toggleLanguage($0) }
        )
        .padding(.bottom, Spacing.sm)
        if state.sets.isEmpty {
            PlaceholderText(CollectionsHome.text("collections_no_sets_in_language"))
                .padding(.horizontal, CollectionsHome.screenPadding)
                .padding(.vertical, Spacing.md)
        }
        // The set opens in the languages chosen here, so its count and value match the row (#218).
        let languages = state.selectedLanguages.sorted()
        if let featured = state.featured {
            HomeFeaturedSet(
                row: featured,
                pinned: state.featuredPinned,
                change: model.weeklyChanges[featured.completion.setId]
            ) { onOpenSet(featured.completion.setId, languages) }
                .accessibilityIdentifier("collections.set.\(featured.completion.setId)")
                .padding(.horizontal, CollectionsHome.screenPadding)
                .padding(.vertical, Spacing.xs)
        }
        ForEach(state.otherSets, id: \.completion.setId) { row in
            HomeSetRow(row: row, change: model.weeklyChanges[row.completion.setId]) {
                onOpenSet(row.completion.setId, languages)
            }
            .accessibilityIdentifier("collections.set.\(row.completion.setId)")
        }
    }

    /// Binders view: All cards, then the user's own collections, or a hint to start one with New. Each row shows its
    /// cover (#172).
    @ViewBuilder
    private func binderItems(_ state: CollectionsUiState) -> some View {
        HomeCollectionRow(
            name: CollectionsHome.text("collections_all_cards"),
            description: nil,
            cards: state.totalCopies,
            cover: state.allCardsCover,
            photos: state.photos
        ) { onOpenCollection(AppRoute.allCards) }
        if state.collections.isEmpty {
            PlaceholderText(CollectionsHome.text("collections_binders_empty"))
                .padding(.horizontal, CollectionsHome.screenPadding)
                .padding(.vertical, Spacing.md)
        }
        ForEach(state.collections, id: \.id) { collection in
            HomeCollectionRow(collection: collection, cover: state.covers[collection.id], photos: state.photos) {
                onOpenCollection(collection.id)
            }
        }
    }

    /// Wishlist view: the wanted cards with Remove, as on the wishlist screen; nothing while they load.
    @ViewBuilder
    private func wishlistItems(_ entries: [WantedWithCard]?) -> some View {
        if let entries {
            HomeWishlistIntro(empty: entries.isEmpty, onFindCard: onOpenSearch)
            ForEach(entries, id: \.wanted.id) { entry in
                HomeWantedRow(
                    entry: entry,
                    onClick: { onOpenCard(entry.card.id, entry.card.language) },
                    onRemove: { model.removeFromWishlist(entry) }
                )
            }
        }
    }
}

// MARK: - Pieces

extension View {
    /// iPad: the list keeps a phone-like reading width in the middle of a wide window, as the Pearl study's single
    /// column; the bar stays full width.
    @ViewBuilder
    fileprivate func readableWidth(_ sizeClass: UserInterfaceSizeClass?) -> some View {
        if sizeClass == .regular {
            frame(maxWidth: 640).frame(maxWidth: .infinity)
        } else {
            self
        }
    }
}

/// The Sets / Binders / Wishlist switch (#164) on the page colour, so rows scrolling under it stay hidden, with the
/// divider that closes the value header below it. Pinned under the bar it takes the bar's raised tint and a full-width
/// hairline (#221).
private struct HomeCollectionsSwitch: View {
    let view: CollectionsViewKind
    let pin: CollectionsSwitchPin
    /// The switch's place in the list; the pinned copy is `PinnedCollectionsSwitch`.
    var inList = false
    let onSelect: (CollectionsViewKind) -> Void

    var body: some View {
        let pinned = !inList && pin.pinned
        VStack(spacing: 0) {
            CollectionsHome.ViewSwitch(
                labels: CollectionsViewKind.allCases.map { kind in
                    switch kind {
                    case .sets: CollectionsHome.text("collections_view_sets")
                    case .binders: CollectionsHome.text("collections_view_binders")
                    case .wishlist: CollectionsHome.text("collections_view_wishlist")
                    }
                },
                selectedIndex: CollectionsViewKind.allCases.firstIndex(of: view) ?? 0,
                onSelect: { onSelect(CollectionsViewKind.allCases[$0]) }
            )
            .padding(.horizontal, CollectionsHome.screenPadding)
            .padding(.vertical, Spacing.sm)
            CollectionsHome.Hairline()
                .padding(.horizontal, pinned ? 0 : CollectionsHome.screenPadding)
        }
        .frame(maxWidth: .infinity)
        .background(pinned ? Pearl.surfaceContainer : Pearl.background)
        // While the pinned copy shows, the one scrolled under it is not a second switch for VoiceOver.
        .accessibilityHidden(inList && pin.pinned)
    }
}

/// The switch over the top of the list while its place in the list is scrolled away: the bar's raised tint and a
/// full-width hairline, the list's reading width (#221).
private struct PinnedCollectionsSwitch: View {
    let view: CollectionsViewKind
    let pin: CollectionsSwitchPin
    let sizeClass: UserInterfaceSizeClass?
    let onSelect: (CollectionsViewKind) -> Void

    var body: some View {
        if pin.pinned {
            HomeCollectionsSwitch(view: view, pin: pin, onSelect: onSelect)
                .readableWidth(sizeClass)
                .background(Pearl.surfaceContainer)
        }
    }
}

/// Whether the Collections view switch is pinned under the bar.
@MainActor
@Observable
final class CollectionsSwitchPin {
    var pinned = false

    /// Pinned once the block above the switch has scrolled away (`maxY` at or above the scroll view's top), unpinned
    /// once it is back by more than `hysteresis`: a list that settles with the edge right at the top (a scroll to an
    /// element, the accessibility audit) does not flip it back and forth.
    static let hysteresis: CGFloat = 8

    static func next(pinned: Bool, blockMaxY maxY: CGFloat) -> Bool {
        pinned ? maxY <= hysteresis : maxY <= 0
    }
}

/// Follows the block above the switch and reports pinning to the switch and to the bar (`PearlBarState.pinnedBelow`).
private struct SwitchPinTracker: ViewModifier {
    let pin: CollectionsSwitchPin
    let enabled: Bool
    @Environment(PearlBarState.self) private var barState: PearlBarState?

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { proxy in
            proxy.frame(in: .scrollView).maxY
        } action: { maxY in
            let next = enabled && CollectionsSwitchPin.next(pinned: pin.pinned, blockMaxY: maxY)
            if next != pin.pinned { pin.pinned = next }
            if barState?.pinnedBelow != next { barState?.pinnedBelow = next }
        }
    }
}

/// The value summary (ADR 0010, Pearl layout): every copy in the main market, labelled with its source, the oldest
/// price date, and a link to All cards. Without Pro the header shows no change: the free weekly direction (#186) is on
/// the set rows.
private struct HomeValueHeader: View {
    let state: CollectionsUiState
    /// Pro (#17): the portfolio chart under the value; nil without Pro.
    var portfolio: HistoryUiState? = nil
    var onPortfolioRange: (HistoryRange) -> Void = { _ in }
    let onOpenAll: () -> Void

    var body: some View {
        // The same 8 pt under the bar as the set screen and Search (#221).
        VStack(alignment: .leading, spacing: 0) {
            CollectionsHome.ValueSummary(
                value: state.value,
                caption: CollectionsHome.plural("collections_summary", state.totalCopies),
                label: CollectionsHome.valueLabel(source: state.source, value: state.value),
                priceDate: state.priceDate,
                onCaptionClick: onOpenAll
            )
            if let portfolio {
                PriceHistoryBlock(state: portfolio, onRange: onPortfolioRange)
                    .padding(.top, Spacing.md)
                Text(CollectionsHome.text("history_portfolio_hint"))
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Spacing.xs)
            }
        }
        .padding(.horizontal, CollectionsHome.screenPadding)
        .padding(.top, Spacing.sm)
    }
}

/// The featured set on the foil cover: its series and name, up to three owned cards fanned (CDN art or the numbered
/// placeholder), the count, value and completion bar.
private struct HomeFeaturedSet: View {
    let row: SetRowUi
    let pinned: Bool
    let change: (any WeeklyTrend)?
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let set = row.completion
        // At the accessibility sizes the value goes under the count, left-aligned: beside it, it had a few letters of width.
        let stacked = typeSize.isAccessibilitySize
        let bottom = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
        let valueAlignment: TextAlignment = stacked ? .leading : .trailing
        FoilCover(onClickLabel: CollectionsHome.text("collections_open_set"), action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        let overline = [
                            row.series,
                            set.region == .jp ? CollectionsHome.text("collections_region_jp") : nil,
                            pinned ? CollectionsHome.text("collections_featured_pinned") : nil,
                        ].compactMap { $0 }.joined(separator: " · ")
                        if !overline.isEmpty {
                            Text(overline)
                                .pearlText(.labelSmall)
                                .foregroundStyle(Pearl.onSurfaceVariant)
                                .lineLimit(1)
                        }
                        Text(set.name)
                            .pearlText(.headlineLarge)
                            .foregroundStyle(Pearl.onSurface)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    PearlIconView(.chevronRight, size: 22)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .padding(.leading, Spacing.sm)
                }
                HomeCardFan(cards: row.art, printedTotal: set.printedTotal)
                    .padding(.vertical, Spacing.md)
                // Top-aligned: the count lines up with the value, not between it and its coverage line (#218).
                bottom {
                    // "collected" and "+N secret" under the count, so the value column keeps its width (#221).
                    VStack(alignment: .leading, spacing: 0) {
                        CollectionsHome.progressText(row.progress.base, set.printedTotal)
                            .pearlText(PearlTextStyle.labelLarge.tabularFigures)
                        Text(
                            [
                                CollectionsHome.text("collections_main_collected"),
                                set.copies > 0 ? CollectionsHome.cardsCount(set.copies) : nil,
                                CollectionsHome.secretText(row.progress),
                            ].compactMap { $0 }.joined(separator: "\n")
                        )
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    if let amount = CollectionsHome.amount(row) {
                        VStack(alignment: stacked ? .leading : .trailing, spacing: 0) {
                            // A partial value says so before its amount (#250).
                            if let coverage = CollectionsHome.valueCoverage(row) {
                                Text(coverage)
                                    .pearlText(.bodySmall)
                                    .foregroundStyle(Pearl.onSurfaceVariant)
                                    .multilineTextAlignment(valueAlignment)
                            }
                            Text(verbatim: amount)
                                .pearlText(.labelLarge)
                                .foregroundStyle(Pearl.onSurface)
                            if let parts = CollectionsHome.valueSourceParts(row) {
                                JoinedText(
                                    parts: parts,
                                    style: .bodySmall,
                                    color: Pearl.onSurfaceVariant,
                                    alignment: valueAlignment,
                                    separator: ", "
                                )
                            }
                            // With the value it describes, right-aligned, not over the completion bar (#250).
                            if let change {
                                CollectionsHome.WeeklyChangeLine(change: change, alignment: valueAlignment)
                                    .padding(.top, Spacing.xs)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: stacked ? .leading : .trailing)
                        .padding(.leading, stacked ? 0 : Spacing.sm)
                    } else if set.copies > 0 {
                        // Owned but unpriced: said here too, where a price would be.
                        Text(CollectionsHome.text("collections_not_priced", CollectionsHome.marketName(row.source)))
                            .pearlText(.bodySmall)
                            .foregroundStyle(Pearl.onSurfaceVariant)
                            .multilineTextAlignment(valueAlignment)
                            .frame(maxWidth: .infinity, alignment: stacked ? .leading : .trailing)
                            .padding(.leading, stacked ? 0 : Spacing.sm)
                    }
                }
                CompletionBar(owned: row.progress.base, total: set.printedTotal)
                    .padding(.top, Spacing.md)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CollectionsHome.setDescription(row, pinned: pinned, change: change))
            .accessibilityAddTraits(.isButton)
        }
    }
}

/// Up to three cards, the newest in front, the others tilted behind it as in the Pearl study.
private struct HomeCardFan: View {
    let cards: [CardEntity]
    let printedTotal: Int

    private static let cardWidth: CGFloat = 84
    private static let height: CGFloat = 132

    var body: some View {
        if !cards.isEmpty {
            // (index into cards, x offset, rotation), back to front.
            let layout: [(Int, CGFloat, Double)] = switch cards.count {
            case 1: [(0, 0, 0)]
            case 2: [(1, 34, 8), (0, -34, -4)]
            default: [(1, -62, -11), (2, 62, 11), (0, 0, 0)]
            }
            ZStack {
                ForEach(Array(layout.enumerated()), id: \.offset) { _, item in
                    let (index, x, angle) = item
                    let card = cards[index]
                    CardImage(
                        url: cardImageUrl(card.imageUrl, quality: .low).flatMap { URL(string: $0) },
                        localId: card.localId,
                        printedTotal: printedTotal
                    )
                    .frame(width: Self.cardWidth)
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
                    .rotationEffect(.degrees(angle))
                    .offset(x: x, y: angle == 0 ? 0 : Spacing.xs)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .accessibilityHidden(true)
        }
    }
}

/// A compact set row: name, cards and value, the weekly price change (#173; direction only without Pro, #186), and the
/// count with a thin completion bar under it.
private struct HomeSetRow: View {
    let row: SetRowUi
    let change: (any WeeklyTrend)?
    let action: () -> Void

    /// Width of the completion track, the widest common count ("100/165") at the default font (#221).
    @ScaledMetric(relativeTo: .headline) private var barMin: CGFloat = 72

    var body: some View {
        let set = row.completion
        let amount = CollectionsHome.amount(row)
        let partial = CollectionsHome.partial(row)
        // A partial value moves to the coverage line and follows it, so it never sits next to the full copy count (#250).
        let facts = [
            CollectionsHome.cardsCount(set.copies),
            partial ? nil : amount,
            CollectionsHome.secretText(row.progress),
            set.region == .jp ? CollectionsHome.text("collections_region_jp") : nil,
        ].compactMap { $0 }
        // Where the value comes from and how much it covers on a line of its own (#221, #250).
        let basis = partial
            ? [CollectionsHome.valueCoverage(row), amount, CollectionsHome.valueSource(row)].compactMap { $0 }
            : [CollectionsHome.valueSource(row), CollectionsHome.valueCoverage(row)].compactMap { $0 }
        CollectionsHome.ListRow(
            title: set.name,
            subtitleLines: [facts, basis],
            clickLabel: CollectionsHome.text("collections_open_set"),
            accessibilityText: CollectionsHome.setDescription(row, change: change),
            below: change.map { AnyView(CollectionsHome.WeeklyChangeLine(change: $0).padding(.top, Spacing.xxs)) },
            trailing: AnyView(
                // One track width down the list, so 1/16 and 10/103 compare by their bars (#221).
                VStack(alignment: .trailing, spacing: 0) {
                    CollectionsHome.progressText(row.progress.base, set.printedTotal)
                        .pearlText(PearlTextStyle.titleMedium.tabularFigures)
                        .lineLimit(1)
                        .fixedSize()
                    CompletionBar(owned: row.progress.base, total: set.printedTotal)
                        .padding(.top, Spacing.xs)
                }
                .frame(minWidth: barMin)
                .fixedSize(horizontal: true, vertical: false)
            ),
            action: action
        )
    }
}

/// A binder row (#172): its cover, the name, the description as an optional one-line subtitle, and the card count.
private struct HomeCollectionRow: View {
    let name: String
    let description: String?
    let cards: Int
    let cover: CollectionsHome.BinderCover?
    let photos: OwnPhotos
    let action: () -> Void

    init(
        name: String, description: String?, cards: Int, cover: CollectionsHome.BinderCover?, photos: OwnPhotos,
        action: @escaping () -> Void
    ) {
        self.name = name
        self.description = description
        self.cards = cards
        self.cover = cover
        self.photos = photos
        self.action = action
    }

    init(collection: CollectionSummary, cover: CollectionsHome.BinderCover?, photos: OwnPhotos, action: @escaping () -> Void) {
        self.init(
            name: collection.name, description: collection.description, cards: collection.cards, cover: cover,
            photos: photos, action: action
        )
    }

    var body: some View {
        let count = CollectionsHome.cardsCount(cards)
        let subtitle = description?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
        CollectionsHome.ListRow(
            title: name,
            subtitle: subtitle ?? count,
            subtitleMaxLines: 1,
            clickLabel: CollectionsHome.text("collections_open_collection"),
            leading: AnyView(CollectionsHome.CoverThumb(cover: cover?.copy, photos: photos)),
            below: subtitle.map { _ in
                AnyView(
                    Text(count)
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .padding(.top, Spacing.xxs)
                )
            },
            action: action
        )
    }
}

/// The wishlist (#134): its count is the cards still wanted, which are not part of any card count above.
private struct HomeWishlistRow: View {
    let wanted: Int
    let action: () -> Void

    var body: some View {
        CollectionsHome.ListRow(
            title: CollectionsHome.text("wishlist_title"),
            subtitle: wanted > 0
                ? CollectionsHome.plural("wishlist_wanted_count", wanted)
                : CollectionsHome.text("wishlist_row_empty"),
            clickLabel: CollectionsHome.text("collections_open_collection"),
            // Hollow like a missing slot (wanted cards are not owned yet), and in line with the binder covers.
            leading: AnyView(CollectionsHome.CoverThumb(cover: nil, photos: OwnPhotos())),
            action: action
        )
    }
}

/// First use: "Start with 10 cards" and the Scan button.
private struct HomeEmptyCollections: View {
    let onOpenScan: () -> Void
    let onAddSampleData: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(CollectionsHome.text("collections_empty_title"))
                .pearlText(.headlineSmall)
                .foregroundStyle(Pearl.onSurface)
                .accessibilityAddTraits(.isHeader)
            PlaceholderText(CollectionsHome.text("collections_empty_body"))
                .padding(.top, Spacing.sm)
            PrimaryButton(CollectionsHome.text("collections_empty_scan"), icon: .navScan, action: onOpenScan)
                .padding(.top, Spacing.lg)
            #if DEBUG
            if let onAddSampleData {
                SecondaryButton(CollectionsHome.text("collections_debug_sample"), action: onAddSampleData)
                    .padding(.top, Spacing.md)
            }
            #endif
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, CollectionsHome.screenPadding)
        .padding(.vertical, Spacing.xl)
    }
}

/// `WishlistIntro`: what the wishlist is, or with nothing on it, how to add a card.
private struct HomeWishlistIntro: View {
    let empty: Bool
    let onFindCard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PlaceholderText(CollectionsHome.text(empty ? "wishlist_empty" : "wishlist_hint"))
                .padding(.vertical, Spacing.md)
            if empty {
                SecondaryButton(CollectionsHome.text("wishlist_find"), action: onFindCard)
                    .padding(.bottom, Spacing.md)
            } else {
                CollectionsHome.Hairline()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, CollectionsHome.screenPadding)
    }
}

/// `WantedRow`: one wanted print, the collector number, the name, set and language, and Remove. On a narrow row
/// (#121) the number goes above the name.
private struct HomeWantedRow: View {
    let entry: WantedWithCard
    let onClick: () -> Void
    let onRemove: () -> Void

    @State private var width: CGFloat = 393
    @ScaledMetric private var fontScale: CGFloat = 1

    var body: some View {
        // `isNarrowRow`: width / fontScale < 300.
        let stacked = width / max(fontScale, 0.1) < 300
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: onClick) {
                    HStack(alignment: .center, spacing: 0) {
                        if !stacked {
                            number.padding(.trailing, Spacing.md)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            if stacked { number }
                            Text(entry.card.name)
                                .pearlText(.titleSmall)
                                .foregroundStyle(Pearl.onSurface)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text(details)
                                .pearlText(.bodySmall)
                                .foregroundStyle(Pearl.onSurfaceVariant)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 56)
                    .padding(.vertical, Spacing.sm)
                    .contentShape(Rectangle())
                    .focusRing(RoundedRectangle.pearl(PearlShapes.small), gap: -2)
                }
                .buttonStyle(PearlPlainButtonStyle())
                .focusEffectDisabled()
                .accessibilityElement(children: .combine)
                .accessibilityHint(CollectionsHome.text("collections_open_card"))
                TextAction(
                    CollectionsHome.text("wishlist_remove_short"),
                    accessibilityLabel: CollectionsHome.text("wishlist_remove_description", entry.card.name),
                    action: onRemove
                )
            }
            CollectionsHome.Hairline()
        }
        .padding(.horizontal, CollectionsHome.screenPadding)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var number: some View {
        CollectorNumber(localId: entry.card.localId, printedTotal: entry.set.printedTotal, style: .titleMedium)
    }

    private var details: String {
        [
            entry.set.name,
            SearchLabels.languageName(entry.card.language),
            entry.found ? CollectionsHome.text("wishlist_found") : nil,
        ].compactMap { $0 }.joined(separator: ", ")
    }
}

private extension String {
    var nilIfBlank: String? { isEmpty ? nil : self }
}
