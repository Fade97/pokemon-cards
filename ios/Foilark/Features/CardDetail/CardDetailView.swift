// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// Card detail (Pearl study "Card details", #99): the art as the hero, the collector number first under it with the
/// Wishlist after the name, then the price, Pro history and alerts, and the user's copies. "Add a copy", the one solid
/// button, sits in a bottom bar that stays in thumb reach however far the page scrolls (#166). Tapping the art opens
/// the full-screen card viewer, a copy row or Add a copy the copy sheet (both through the presenters in the
/// environment). Port of `ui/collections/CardDetailScreen.kt`; routes `collections/card/{cardId}/{language}` and
/// `search/card/{cardId}/{language}`, and the deep link `foilark://card/{cardId}/{language}`.
///
/// Android has no wide layout for this screen: on iPad it stays one column with the hero capped at 400 pt, as there.
struct CardDetailView: View {
    let cardId: String
    let language: String

    @Environment(AppContainer.self) private var container: AppContainer?
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.cardDetailServices) private var environmentServices
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let settings = container?.settings
        CardDetailHost(
            services: environmentServices ?? container?.cardDetailServices ?? CardDetailServices(),
            cardId: cardId,
            language: language,
            isPro: ProAccess.isPro(settings),
            source: ProAccess.primarySource(settings),
            preferOwnPhotos: settings?.preferOwnPhotos ?? false,
            onBack: {
                if router?.popBack() != true { dismiss() }
            }
        )
        // The services arrive after the first frame: a screen built for the old ones starts over.
        .id(ServiceIdentity(container: container))
    }

    /// Which services the container holds, so the screen restarts when a slot gets filled.
    private struct ServiceIdentity: Hashable {
        let collections: ObjectIdentifier?
        let prices: ObjectIdentifier?
        let images: ObjectIdentifier?

        @MainActor
        init(container: AppContainer?) {
            collections = container?.collections.map { ObjectIdentifier($0) }
            prices = container?.prices.map { ObjectIdentifier($0) }
            images = container?.images.map { ObjectIdentifier($0) }
        }
    }
}

/// Owns the view model and wires the screen to the presenters and the settings.
private struct CardDetailHost: View {
    @State private var model: CardDetailViewModel
    private let isPro: Bool
    private let source: PriceSource
    private let preferOwnPhotos: Bool
    private let onBack: () -> Void

    @Environment(\.cardViewerPresenter) private var viewer
    @Environment(\.copySheetPresenter) private var copySheet

    init(
        services: CardDetailServices, cardId: String, language: String, isPro: Bool, source: PriceSource, preferOwnPhotos: Bool,
        onBack: @escaping () -> Void
    ) {
        _model = State(initialValue: CardDetailViewModel(
            services: services, cardId: cardId, language: language, isPro: isPro, source: source, preferOwnPhotos: preferOwnPhotos
        ))
        self.isPro = isPro
        self.source = source
        self.preferOwnPhotos = preferOwnPhotos
        self.onBack = onBack
    }

    var body: some View {
        CardDetailScreen(
            model: model,
            onBack: onBack,
            onView: { page in openViewer(page) },
            onEditCopy: { copy in
                guard let request = model.copySheetRequest(for: copy, viewPhoto: { page in openViewer(page) }) else { return }
                copySheet?.present(request)
            },
            onFirstAlert: {
                Task { await AlertNotifications.requestIfNeeded() }
            }
        )
        .task { await model.run() }
        .onChange(of: isPro) { model.setPro(isPro) }
        .onChange(of: source) { model.setSource(source) }
        .onChange(of: preferOwnPhotos) { model.setPreferOwnPhotos(preferOwnPhotos) }
        // The Pearl bar is drawn by the scaffold.
        .toolbar(.hidden, for: .navigationBar)
    }

    private func openViewer(_ page: Int) {
        guard let request = model.viewerRequest(page: page) else { return }
        viewer?.present(request)
    }
}

/// The screen: scaffold with the Add bar, the hero, prices, Pro blocks and copies.
struct CardDetailScreen: View {
    let model: CardDetailViewModel
    var onBack: () -> Void = {}
    /// Opens the card viewer on a page of `model.detailImages`.
    var onView: (Int) -> Void = { _ in }
    /// Opens the copy sheet for a copy, or for a new one (id 0).
    var onEditCopy: (OwnedCopyEntity) -> Void = { _ in }
    /// The user's first price alert was created: the moment to ask for notifications (#76).
    var onFirstAlert: () -> Void = {}
    /// Lays the page out at full height without a scroll view, for `ImageRenderer` (it cannot draw scroll views).
    var scrollable = true
    /// "Now" for the price dates; fixed in the screenshot tests.
    var now: Instant = .now()

    @State private var heroGone = false

    private static let listSpace = "cardDetailList"

    init(
        model: CardDetailViewModel,
        onBack: @escaping () -> Void = {},
        onView: @escaping (Int) -> Void = { _ in },
        onEditCopy: @escaping (OwnedCopyEntity) -> Void = { _ in },
        onFirstAlert: @escaping () -> Void = {},
        scrollable: Bool = true,
        now: Instant = .now()
    ) {
        self.model = model
        self.onBack = onBack
        self.onView = onView
        self.onEditCopy = onEditCopy
        self.onFirstAlert = onFirstAlert
        self.scrollable = scrollable
        self.now = now
    }

    var body: some View {
        let state = model.state
        DetailScaffold(
            title: title,
            onBack: onBack,
            actions: { EmptyView() },
            bottomBar: {
                if let detail = state.detail {
                    AddCopyBar { onEditCopy(CardDetailRules.newCopy(of: detail.card)) }
                }
            },
            content: {
                if state.loading {
                    Color.clear
                } else if let detail = state.detail {
                    page(detail)
                } else {
                    PlaceholderText(PriceLabels.string("collections_card_unknown"))
                        .padding(Spacing.gutter)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        )
    }

    /// The set while the hero shows the card's name; once the name has passed under the bar, the bar names the card, so
    /// the prices and copies below never lose whose they are (#221).
    private var title: String {
        guard let detail = model.state.detail else { return "" }
        if heroGone { return padCollectorNumber(detail.card.localId, detail.set?.printedTotal) + " " + detail.card.name }
        return detail.set?.name ?? detail.card.name
    }

    private func page(_ detail: CardDetail) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                if scrollable {
                    PearlScrollView { list(detail, width: proxy.size.width, viewport: proxy.size.height) }
                } else {
                    list(detail, width: proxy.size.width, viewport: proxy.size.height)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
                // As on Review: the list fades into the Add bar instead of a line being cut at it (#218).
                FooterFade()
            }
        }
        .coordinateSpace(.named(Self.listSpace))
    }

    @ViewBuilder
    private func list(_ detail: CardDetail, width: CGFloat, viewport: CGFloat) -> some View {
        let state = model.state
        let owned = detail.ownedHereAndElsewhere
        let images = model.detailImages
        let pages = images.map { CardDetailLabels.viewerImages(detail, images: $0) } ?? []
        // Without art the placeholder stands in; other prints' photos open from it, named as such.
        let heroDescription: String? = pages.isEmpty
            ? nil
            : images?.heroIndex.map { pages[min($0, pages.count - 1)].description } ?? PriceLabels.string("card_detail_placeholder_photos")
        VStack(alignment: .leading, spacing: 0) {
            CardDetailHeader(
                detail: detail,
                photos: state.photos,
                heroDescription: heroDescription,
                openLabel: PriceLabels.string(images?.heroIndex == nil ? "viewer_open_photos" : "viewer_open"),
                onView: { onView(images?.heroIndex ?? 0) },
                wanted: model.wanted,
                onWanted: { model.setWanted($0) },
                width: width,
                viewport: viewport,
                listSpace: Self.listSpace,
                onNameGone: { heroGone = scrollable && $0 }
            )

            // Price the printing the user owns in this language, or the print's default if they own none.
            let printing = detail.pricedPrinting
            Group {
                // Right under an owned card's name the header's fade room is the gap already (#250).
                SectionHeader(PriceLabels.string("price_title"), first: !detail.copies.isEmpty)
                PriceBox(
                    prices: state.prices,
                    primary: state.source,
                    finish: printing.finish,
                    edition: printing.edition,
                    cardLanguage: detail.card.language,
                    load: state.priceLoad,
                    onRetry: { model.retryPrices() },
                    now: now
                )
                if let history = model.history {
                    SectionHeader(PriceLabels.string("history_title"))
                    PriceHistoryBlock(state: history) { model.setHistoryRange($0) }
                }
                if let alerts = model.alerts {
                    SectionHeader(PriceLabels.string("alerts_title"))
                    PriceAlertsBlock(
                        alerts: alerts,
                        quotes: model.alertQuotes,
                        onCreate: { quote, direction, threshold in
                            Task {
                                if await model.createAlert(quote, direction: direction, thresholdMinor: threshold) { onFirstAlert() }
                            }
                        },
                        onDelete: { model.deleteAlert($0) }
                    )
                }
                SectionHeader(CardDetailLabels.copiesHeading(here: owned.here, elsewhere: owned.elsewhere))
                if !detail.copies.isEmpty {
                    Rectangle().fill(Pearl.outlineVariant).frame(height: 1)
                }
            }
            .padding(.horizontal, Spacing.gutter)

            // Rows that would read the same (same printing, condition, binders, language and day) get a number.
            let ordinals = CardDetailRules.copyOrdinals(detail.copies, memberships: state.memberships)
            ForEach(detail.copies, id: \.copy.id) { item in
                CopyRow(
                    item: item,
                    memberships: state.memberships[item.copy.id] ?? [],
                    ordinal: ordinals[item.copy.id],
                    shownLanguage: detail.card.language,
                    width: width,
                    onClick: { onEditCopy(item.copy) }
                )
                .accessibilityIdentifier("card.copy")
            }
            // An owned card is rarely wished for: a quiet action after its copies (#250). Not offered for a print the
            // user owns in this language, where a want would read "You own it now" at once; one already on the
            // wishlist can still be taken off.
            if !detail.copies.isEmpty && (model.wanted || owned.here == 0) {
                WishlistToggle(wanted: model.wanted, owned: true) { model.setWanted($0) }
                    .padding(.horizontal, Spacing.gutter)
                    .padding(.top, Spacing.sm)
            }
            // At least the fade's height, so the last row rests clear of it.
            Color.clear.frame(height: FooterFadeHeight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The art as the hero (#166): full width inside the screen gutter, on the page itself, and capped so the collector
/// number, the name and the print line still show under it on a phone and the card stays in view in landscape. When
/// there is an image to show (`heroDescription`, what VoiceOver says for it), tapping it opens the viewer. Then the
/// collector number as the strongest type (ADR 0010/0014), the name, set and language, what the user owns, and the
/// Wishlist for a card they own none of. Android `CardHeader`.
private struct CardDetailHeader: View {
    let detail: CardDetail
    let photos: OwnPhotos
    let heroDescription: String?
    let openLabel: String
    let onView: () -> Void
    let wanted: Bool
    let onWanted: (Bool) -> Void
    let width: CGFloat
    let viewport: CGFloat
    let listSpace: String
    let onNameGone: (Bool) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    /// The hero never gets wider than this (tablets) …
    static let heroMaxWidth: CGFloat = 400
    /// … and the art and its text get at least this much height on a very short window, so the art never vanishes.
    static let heroBlockMin: CGFloat = 320
    /// The art's least height at the accessibility sizes, where the text takes the rest of the screen.
    static let heroMinImageHeight: CGFloat = 240

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The text takes what it needs as laid out (a name may wrap), the art the rest of the visible height (#218).
            // At the accessibility sizes the text alone is taller than the screen: the art keeps a height of its own
            // there, and the page scrolls, instead of the art shrinking to nothing.
            HeroLayout(
                maxHeight: max(viewport, Self.heroBlockMin), maxImageWidth: Self.heroMaxWidth, inset: Spacing.gutter, top: Spacing.sm,
                minImageHeight: typeSize.isAccessibilitySize ? Self.heroMinImageHeight : 0
            ) {
                hero
                identity
            }
            // Under the card it belongs to while the user owns none; for an owned card it moves under "Your copies",
            // so the prices follow the card's name directly (#250).
            if detail.copies.isEmpty {
                WishlistToggle(wanted: wanted, owned: false, onChange: onWanted)
                    .padding(.horizontal, Spacing.gutter)
                    .padding(.bottom, Spacing.lg)
            }
        }
    }

    @ViewBuilder
    private var hero: some View {
        let shape = RoundedRectangle.pearl(PearlShapes.small)
        // Only a photo of a copy in the shown language: under this print's name and language, another language's copy
        // would pass for it. Those photos stay in the viewer, labelled (#250).
        let source = photos.source(
            imageBase: detail.card.imageUrl,
            copies: detail.copies.filter { $0.card.language == detail.card.language }.map(\.copy.uuid),
            quality: .high
        )
        let image = CardImage(source: source, localId: detail.card.localId, printedTotal: detail.set?.printedTotal)
        if let heroDescription {
            Button(action: onView) {
                image
                    // A quiet mark that the art opens larger (#221); the tap goes to the art under it.
                    .overlay(alignment: .bottomTrailing) { ExpandMark().padding(Spacing.sm) }
                    .contentShape(shape)
                    // In the label: outside the button its focus is not visible to the ring.
                    .focusRing(shape)
            }
            .buttonStyle(PearlPlainButtonStyle())
            .focusEffectDisabled()
            .accessibilityLabel(heroDescription)
            .accessibilityHint(openLabel)
            .accessibilityIdentifier("card.image")
        } else {
            image
        }
    }

    private var identity: some View {
        let owned = detail.ownedHereAndElsewhere
        let ownedParts = CardDetailLabels.ownedParts(here: owned.here, elsewhere: owned.elsewhere)
        return VStack(alignment: .leading, spacing: 0) {
            CollectorNumber(localId: detail.card.localId, printedTotal: detail.set?.printedTotal, style: .displayLarge)
            Text(detail.card.name)
                .pearlText(.headlineMedium)
                .foregroundStyle(Pearl.onSurface)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Spacing.sm)
                .accessibilityAddTraits(.isHeader)
                .onGeometryChange(for: Bool.self) { proxy in
                    proxy.frame(in: .named(listSpace)).maxY <= 0
                } action: { gone in
                    onNameGone(gone)
                }
            Text(PriceLabels.format("collections_print", detail.set?.name ?? "", SearchLabels.languageName(detail.card.language)))
                .pearlText(.bodyMedium)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Spacing.xs)
            // Owned or not, without scrolling to "Your copies" (#221): a check and plain text, a fact, not an action.
            // Copies in other languages are named apart, so the count matches Search's (#250).
            if !ownedParts.isEmpty {
                HStack(spacing: Spacing.xs) {
                    PearlIconView(.check, size: 18)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                    JoinedText(parts: ownedParts, style: .bodyMedium, color: Pearl.onSurface)
                }
                .padding(.top, Spacing.xs)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, Spacing.gutter)
        // Room for the fade above the Add bar, so the print line stays clear of it (#218).
        .padding(.top, Spacing.xl)
        .padding(.bottom, FooterFadeHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The hero block (Android: a column at most the visible height whose text takes what it needs and whose art gets the
/// rest, #218): the art centred on top, at most `maxImageWidth` wide and inside the gutter, as large as the height left
/// over by the text allows; the text under it at full width. A layout rather than a measurement, so the first frame is
/// already right.
private struct HeroLayout: Layout {
    let maxHeight: CGFloat
    let maxImageWidth: CGFloat
    let inset: CGFloat
    let top: CGFloat
    var minImageHeight: CGFloat = 0

    private func measure(width: CGFloat, subviews: Subviews) -> (image: CGSize, text: CGSize) {
        let text = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let imageHeight = max(maxHeight - text.height - top, minImageHeight, 0)
        let imageWidth = max(min(maxImageWidth, width - 2 * inset, imageHeight * cardAspect), 0)
        return (CGSize(width: imageWidth, height: imageWidth / cardAspect), text)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 393
        let sizes = measure(width: width, subviews: subviews)
        return CGSize(width: width, height: top + sizes.image.height + sizes.text.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = measure(width: bounds.width, subviews: subviews)
        subviews[0].place(
            at: CGPoint(x: bounds.midX, y: bounds.minY + top),
            anchor: .top,
            proposal: ProposedViewSize(sizes.image)
        )
        subviews[1].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY + top + sizes.image.height),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: sizes.text.height)
        )
    }
}

/// Wishlist (#134) for the shown print: a quieter button, since wanting a card adds no copy. When it is on the
/// wishlist, a line says so above the button that takes it off. For a card the user already owns it is a text action:
/// it is rarely wanted then and should not sit above the price (#250). Android `WishlistToggle`.
private struct WishlistToggle: View {
    let wanted: Bool
    let owned: Bool
    let onChange: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if wanted {
                Text(PriceLabels.string("wishlist_on"))
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .padding(.bottom, Spacing.xs)
            }
            let label = PriceLabels.string(wanted ? "wishlist_remove" : "wishlist_add")
            if owned {
                TextAction(label, alignToText: true) { onChange(!wanted) }
            } else {
                SecondaryButton(label, icon: wanted ? .remove : .add) { onChange(!wanted) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "Add a copy" in a bar under the list (#166), so it is in thumb reach on a tall phone without scrolling past the
/// prices and copies. It stays the page's one solid button (ADR 0014). Android `AddCopyBar`.
private struct AddCopyBar: View {
    let onAdd: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Pearl.outlineVariant).frame(height: 1)
            PrimaryButton(PriceLabels.string("collections_add_copy"), icon: .add, fillWidth: true, action: onAdd)
                .padding(.horizontal, Spacing.gutter)
                .padding(.vertical, Spacing.sm)
        }
        .background(Pearl.surfaceContainerLow.ignoresSafeArea(edges: .bottom))
    }
}

/// One copy in a list: "2× Holo, Near mint" with its collections and purchase date, and the purchase price on the
/// right. With `showCard` the row leads with the collector number and card name, for lists that mix cards. `trailing`
/// replaces the purchase price; it is told whether the row is stacked. Port of `CopyRow`.
///
/// On a narrow row (`CardDetailRules.isNarrowRow`, e.g. a large text size, #121) the number, the details and the price
/// go under each other at full width instead of side by side.
struct CopyRow: View {
    let item: CopyWithCard
    let memberships: [String]
    var showCard = false
    /// "Copy 2" when this row would otherwise read exactly like another one in the list (#221).
    var ordinal: Int? = nil
    /// The language the screen already names (card detail's print): said again only for a copy in another one.
    var shownLanguage: String? = nil
    /// The row's width when the screen knows it; measured otherwise.
    var width: CGFloat? = nil
    var trailing: ((_ stacked: Bool) -> AnyView)? = nil
    let onClick: () -> Void

    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1
    @State private var measuredWidth: CGFloat?

    init(
        item: CopyWithCard, memberships: [String], showCard: Bool = false, ordinal: Int? = nil, shownLanguage: String? = nil,
        width: CGFloat? = nil, trailing: ((_ stacked: Bool) -> AnyView)? = nil, onClick: @escaping () -> Void
    ) {
        self.item = item
        self.memberships = memberships
        self.showCard = showCard
        self.ordinal = ordinal
        self.shownLanguage = shownLanguage
        self.width = width
        self.trailing = trailing
        self.onClick = onClick
    }

    var body: some View {
        let copy = item.copy
        let stacked = CardDetailRules.isNarrowRow(width: width ?? measuredWidth ?? 393, textScale: textScale)
        Button(action: onClick) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if showCard && !stacked {
                        CollectorNumber(localId: item.card.localId, printedTotal: item.set.printedTotal, style: .titleMedium)
                            .padding(.trailing, Spacing.md)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        if showCard && stacked {
                            CollectorNumber(localId: item.card.localId, printedTotal: item.set.printedTotal, style: .titleMedium)
                        }
                        Text(showCard ? item.card.name : CardDetailLabels.copyLine(copy))
                            .pearlText(.titleSmall)
                            .foregroundStyle(Pearl.onSurface)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        // Where the copy is, then where it came from: when they don't fit one line, each group gets its
                        // own (#250). No line limit: at a large text size two lines cut off the purchase date (#101).
                        JoinedText(
                            groups: CardDetailLabels.copyMeta(
                                item, memberships: memberships, showCard: showCard, shownLanguage: shownLanguage, ordinal: ordinal
                            ),
                            style: .bodySmall,
                            color: Pearl.onSurfaceVariant
                        )
                        if stacked {
                            price(stacked: true).padding(.top, Spacing.xs)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !stacked { price(stacked: false) }
                    // The row opens the copy sheet; the chevron says so, as on the other list rows.
                    PearlIconView(.chevronRight, size: 20)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .padding(.leading, Spacing.xs)
                }
                .frame(minHeight: 56)
                .padding(.vertical, Spacing.md)
                Rectangle().fill(Pearl.outlineVariant).frame(height: 1)
            }
            .padding(.horizontal, Spacing.gutter)
            .contentShape(Rectangle())
            // In the label: outside the button its focus is not visible to the ring.
            .focusRing(RoundedRectangle.pearl(PearlShapes.small), gap: -2)
        }
        .buttonStyle(PearlPlainButtonStyle())
        .focusEffectDisabled()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measuredWidth = $0 }
    }

    /// The caller's `trailing`, else what the copy was bought for.
    @ViewBuilder
    private func price(stacked: Bool) -> some View {
        if let trailing {
            trailing(stacked)
        } else if let paid = item.copy.purchasePriceCents, let currency = item.copy.purchaseCurrency {
            if stacked {
                Text(PriceLabels.format("collections_paid_each_inline", Money.format(paid, currency: currency)))
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.onSurfaceVariant)
            } else {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(Money.format(paid, currency: currency))
                        .pearlText(.titleSmall)
                        .foregroundStyle(Pearl.onSurface)
                    Text(PriceLabels.string("collections_paid_each"))
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .multilineTextAlignment(.trailing)
                }
                .padding(.leading, Spacing.sm)
            }
        }
    }
}

#Preview("Owned, Pro") {
    let model = CardDetailViewModel(
        services: PreviewCardDetail.services(), cardId: PreviewCardDetail.cardId, language: "en", isPro: true, source: .tcgplayer
    )
    return CardDetailScreen(model: model, now: PreviewPrices.today.startOfDayUTC.plus(hours: 12))
        .task { await model.run() }
}

#Preview("Not owned, free") {
    let model = CardDetailViewModel(
        services: PreviewCardDetail.services(owned: false, wanted: true), cardId: PreviewCardDetail.cardId, language: "en", source: .cardmarket
    )
    return CardDetailScreen(model: model, now: PreviewPrices.today.startOfDayUTC.plus(hours: 12))
        .task { await model.run() }
}
