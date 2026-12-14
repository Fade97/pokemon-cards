// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// Search (#99, Pearl study "Search cards"): find any card of the installed language packs by name, set or collector
/// number, then open it to see its price or add a copy. Port of `ui/search/SearchScreen.kt` (route `search/home`) and,
/// with `onBack`, of the picker Review opens for "Find the card" (#129, route `review/pick/...`).
///
/// - `initialQuery`: the text the field starts with (the picker is prefilled with the number read from the scan).
/// - `onBack`: makes the screen a picker: it gets a back button and `title`, and `onOpenCard` hands the chosen card
///   back instead of opening it. Without it the screen is the Search tab: a result opens `AppRoute.searchCard`.
/// - `onOpenCard`: overrides what a tap on a result does (`ReviewPickView` calls `AppRouter.returnPickedCard`).
/// - `source`: overrides where the cards are read from; unset the screen asks `AppContainer` (or the environment's
///   `searchSource`) and shows the "no languages installed" notice when there is nothing to ask.
struct SearchView: View {
    private let initialQuery: String
    private let title: String?
    private let onBack: (() -> Void)?
    private let onOpenCard: ((_ cardId: String, _ language: String) -> Void)?
    private let source: (any SearchSource)?

    @Environment(AppContainer.self) private var container: AppContainer?
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.searchSource) private var environmentSource

    init(
        initialQuery: String = "",
        title: String? = nil,
        onBack: (() -> Void)? = nil,
        onOpenCard: ((_ cardId: String, _ language: String) -> Void)? = nil,
        source: (any SearchSource)? = nil
    ) {
        self.initialQuery = initialQuery
        self.title = title
        self.onBack = onBack
        self.onOpenCard = onOpenCard
        self.source = source
    }

    var body: some View {
        let resolved = source ?? environmentSource ?? container?.searchSource ?? NoSearchSource()
        SearchHost(
            source: resolved,
            initialQuery: initialQuery,
            title: title,
            onBack: onBack,
            onOpenCard: onOpenCard ?? { cardId, language in
                SearchNavigation.openCard(cardId: cardId, language: language, router: router)
            },
            // The way out of "No cards found" (#174); none where scanning makes no sense, such as picking a card in Review.
            onOpenScan: onBack == nil ? { SearchNavigation.openScan(router: router) } : nil,
            onOpenLanguages: { SearchNavigation.openLanguages(router: router) }
        )
        // The services arrive after the first frame: a screen built for the old ones starts over.
        .id(container?.collections.map { ObjectIdentifier($0) })
    }
}

/// Where the Search tab leads (`SearchNavigation.kt`: a found card opens inside this tab, so the tab bar stays on Search
/// and Back returns to the results; the other two leave the tab).
@MainActor
enum SearchNavigation {
    /// `navController.navigate(SearchRoutes.card(id, language))`.
    static func openCard(cardId: String, language: String, router: AppRouter?) {
        router?.navigate(.searchCard(cardId: cardId, language: language))
    }

    /// Opens Settings, where the card languages are chosen (`onOpenLanguages`).
    static func openLanguages(router: AppRouter?) {
        router?.navigateTopLevel(.settings)
    }

    /// Opens the Scan tab, the way out of "No cards found" (`onOpenScan`).
    static func openScan(router: AppRouter?) {
        router?.navigateTopLevel(.scan)
    }
}

/// Owns the view model, so the text and the results survive the screen being covered by a card and coming back.
private struct SearchHost: View {
    @State private var model: SearchViewModel
    private let title: String?
    private let onBack: (() -> Void)?
    private let onOpenCard: (String, String) -> Void
    private let onOpenScan: (() -> Void)?
    private let onOpenLanguages: () -> Void

    init(
        source: any SearchSource,
        initialQuery: String,
        title: String?,
        onBack: (() -> Void)?,
        onOpenCard: @escaping (String, String) -> Void,
        onOpenScan: (() -> Void)?,
        onOpenLanguages: @escaping () -> Void
    ) {
        _model = State(initialValue: SearchViewModel(source: source, query: initialQuery))
        self.title = title
        self.onBack = onBack
        self.onOpenCard = onOpenCard
        self.onOpenScan = onOpenScan
        self.onOpenLanguages = onOpenLanguages
    }

    var body: some View {
        SearchScreen(
            model: model,
            title: title,
            onBack: onBack,
            onOpenCard: onOpenCard,
            onOpenLanguages: onOpenLanguages,
            onOpenScan: onOpenScan
        )
        .task { await model.run() }
        // The Pearl bar is drawn by the scaffold.
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// The screen: scaffold, the field pinned above the results, and the results.
struct SearchScreen: View {
    let model: SearchViewModel
    var title: String? = nil
    var onBack: (() -> Void)? = nil
    let onOpenCard: (_ cardId: String, _ language: String) -> Void
    let onOpenLanguages: () -> Void
    var onOpenScan: (() -> Void)? = nil
    /// Lays the results out at full height without a scroll view, for `ImageRenderer` (it cannot draw lazy stacks).
    var scrollable = true
    /// Draws the field as if it had the keyboard, for the screenshot test.
    var fieldHighlighted = false

    var body: some View {
        if let onBack {
            DetailScaffold(title: title ?? String(localized: "search_title"), onBack: onBack, pinnedBelow: true) {
                SearchBody(
                    model: model, onOpenCard: onOpenCard, onOpenLanguages: onOpenLanguages, onOpenScan: onOpenScan,
                    scrollable: scrollable, fieldHighlighted: fieldHighlighted
                )
            }
        } else {
            TopLevelScaffold(title: String(localized: "nav_search"), pinnedBelow: true) {
                SearchBody(
                    model: model, onOpenCard: onOpenCard, onOpenLanguages: onOpenLanguages, onOpenScan: onOpenScan,
                    scrollable: scrollable, fieldHighlighted: fieldHighlighted
                )
            }
        }
    }
}

/// The widest the content gets on an iPad, so rows do not stretch across the whole detail pane.
private let searchColumnWidth: CGFloat = 720

private extension View {
    /// Centres the content in a column of at most `searchColumnWidth`.
    func searchColumn() -> some View {
        frame(maxWidth: searchColumnWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

private struct SearchBody: View {
    @Bindable var model: SearchViewModel
    let onOpenCard: (String, String) -> Void
    let onOpenLanguages: () -> Void
    let onOpenScan: (() -> Void)?
    let scrollable: Bool
    let fieldHighlighted: Bool

    @Environment(PearlBarState.self) private var barState: PearlBarState?
    @FocusState private var fieldFocused: Bool
    @State private var shownQuery: String?

    private static let topID = "search-top"

    /// Whether results run under the pinned block: it then takes the bar's raised tint (#221).
    private var scrolled: Bool { barState?.scrolled ?? false }

    private var foundQuery: String? {
        if case let .found(_, _, query) = model.state.results { return query }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            pinnedBlock
            // A new query's results start at their best match; "Show more" and coming back from a card keep the place (#221).
            ScrollViewReader { proxy in
                results
                    .onChange(of: foundQuery) { _, found in
                        guard let found, found != shownQuery else { return }
                        if shownQuery != nil { proxy.scrollTo(Self.topID, anchor: .top) }
                        shownQuery = found
                    }
            }
        }
    }

    // MARK: Pinned field

    /// The field stays pinned above the results, so a new query is one tap away after scrolling (#221). No headline
    /// under the bar: it named the screen a second time (#218). With results under it, the block takes the bar's raised
    /// tint and the edge moves below it, where the rows actually pass.
    private var pinnedBlock: some View {
        let backdrop = scrolled ? Pearl.surfaceContainer : Pearl.background
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                SearchField(
                    text: $model.fieldText,
                    focus: $fieldFocused,
                    highlighted: fieldHighlighted,
                    backdrop: backdrop,
                    snapshot: !scrollable
                )
                .padding(.top, Spacing.sm)
                if let languages = model.state.languages, !languages.isEmpty {
                    // The names are in the hint when there are more than two (#250).
                    Text(SearchLabels.scope(languages))
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .padding(.top, Spacing.sm)
                }
            }
            .padding(.horizontal, Spacing.gutter)
            .padding(.bottom, Spacing.sm)
            .searchColumn()
            Rectangle()
                .fill(scrolled ? Pearl.outlineVariant : Color.clear)
                .frame(height: 1)
        }
        .frame(maxWidth: .infinity)
        .background(backdrop)
        .pearlAnimation(value: scrolled)
    }

    // MARK: Results

    @ViewBuilder
    private var results: some View {
        if scrollable {
            PearlScrollView {
                // Rows come in as they scroll in; a result list can run to several pages.
                LazyVStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id(Self.topID)
                    resultItems
                }
                .searchColumn()
            }
            .scrollDismissesKeyboard(.interactively)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 0).id(Self.topID)
                resultItems
            }
            .searchColumn()
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder
    private var resultItems: some View {
        let state = model.state
        if let languages = state.languages {
            if languages.isEmpty {
                StatusNotice(
                    String(localized: "search_no_languages"),
                    tone: .warning,
                    actionLabel: String(localized: "search_choose_languages"),
                    onAction: onOpenLanguages
                )
                .padding(.horizontal, Spacing.gutter)
                .padding(.vertical, Spacing.lg)
            } else {
                SearchResultsList(
                    results: state.results,
                    languages: languages,
                    currentQuery: model.query,
                    keyboardShown: fieldFocused,
                    onOpenCard: onOpenCard,
                    onRetry: model.retry,
                    onOpenScan: onOpenScan,
                    onShowMore: model.showMore
                )
            }
        }
    }
}

// MARK: - Field

/// Material's `OutlinedTextField`: 56 pt high on the medium corner, the label inside while the field is empty and
/// unfocused and on the border otherwise, the search icon at the start and, with text, a clear button at the end. The
/// border is the primary colour and 2 pt while the field has the keyboard.
private struct SearchField: View {
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    let highlighted: Bool
    /// What is behind the field, so the label's gap in the border matches it.
    let backdrop: Color
    /// Draws the text as plain text: `ImageRenderer` cannot draw the platform text field.
    var snapshot = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var focused: Bool { focus.wrappedValue || highlighted }

    var body: some View {
        let floated = focused || !text.isEmpty
        let shape = RoundedRectangle.pearl(PearlShapes.medium)
        let accent: Color = focused ? Pearl.primary : Pearl.onSurfaceVariant
        HStack(spacing: 0) {
            PearlIconView(.navSearch)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .padding(.leading, Spacing.md)
                .padding(.trailing, Spacing.md)
            if snapshot {
                Text(text)
                    .pearlText(.bodyLarge)
                    .foregroundStyle(Pearl.onSurface)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // At the accessibility sizes the floating label would sit on the typed text: the label is the placeholder
                // there instead, and shrinks to fit the line.
                TextField(typeSize.isAccessibilitySize ? String(localized: "search_field") : "", text: $text)
                    .pearlText(.bodyLarge)
                    .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.5 : 1)
                    .foregroundStyle(Pearl.onSurface)
                    .tint(Pearl.primary)
                    .focused(focus)
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.search)
                    .onSubmit { focus.wrappedValue = false }
                    .accessibilityLabel(String(localized: "search_field"))
            }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    PearlIconView(.close)
                }
                .buttonStyle(PearlIconButtonStyle(tint: Pearl.onSurfaceVariant))
                .focusEffectDisabled()
                .accessibilityLabel(String(localized: "search_clear"))
            } else {
                Color.clear.frame(width: Spacing.lg, height: 1)
            }
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = true }
        .overlay(shape.strokeBorder(focused ? Pearl.primary : Pearl.outline, lineWidth: focused ? 2 : 1))
        .overlay(alignment: .topLeading) {
            if !typeSize.isAccessibilitySize {
            Text(String(localized: "search_field"))
                .pearlText(floated ? .bodySmall : .bodyLarge)
                .foregroundStyle(accent)
                .lineLimit(1)
                .padding(.horizontal, floated ? Spacing.xs : 0)
                .background(floated ? backdrop : Color.clear)
                // Floated: centred on the top border, 12 pt in. Resting: where the typed text would start.
                .offset(x: floated ? Spacing.md : 24 + Spacing.md * 2, y: floated ? -9 : 16)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .animation(reduceMotion ? nil : PearlMotion.quick, value: floated)
            }
        }
    }
}

// MARK: - Results list

private struct SearchResultsList: View {
    let results: SearchResults
    let languages: [String]
    let currentQuery: String
    /// Result rows sit closer while the keyboard is up, so more of them fit above it (#250).
    let keyboardShown: Bool
    let onOpenCard: (String, String) -> Void
    let onRetry: () -> Void
    let onOpenScan: (() -> Void)?
    let onShowMore: () -> Void

    var body: some View {
        switch results {
        case .idle:
            SearchHint(languages: languages)
        case .loading:
            SearchNote(String(localized: "search_loading"))
        case .failed:
            StatusNotice(
                String(localized: "search_failed"),
                tone: .error,
                actionLabel: String(localized: "packs_retry"),
                onAction: onRetry
            )
            .padding(.horizontal, Spacing.gutter)
            .padding(.vertical, Spacing.lg)
        case let .found(hits, more, query):
            // An older query's "No cards found" never stands under new text: the search is still running (#250).
            if hits.isEmpty && query != currentQuery {
                SearchNote(String(localized: "search_loading"))
            } else if hits.isEmpty {
                NoMatch(onOpenScan: onOpenScan)
            } else {
                // Hits of older text while the next search runs: shown faded, not pickable, so a tap never opens a card
                // the field no longer asks for (#221). Their count is not said for the new text either (#250).
                let stale = query != currentQuery
                CountLine(
                    text: SearchLabels.count(hitCount: hits.count, more: more, stale: stale),
                    stale: stale,
                    keyboardShown: keyboardShown
                )
                ForEach(hits, id: \.card.key) { hit in
                    SearchResultRow(hit: hit, enabled: !stale, keyboardShown: keyboardShown) {
                        onOpenCard(hit.card.id, hit.card.language)
                    }
                }
                // The list is cut at a page: the next page of the same query, so a broad query never hides a match (#218).
                if more {
                    SecondaryButton(String(localized: "search_show_more"), enabled: !stale, fillWidth: true, action: onShowMore)
                        .padding(.horizontal, Spacing.gutter)
                        .padding(.vertical, Spacing.lg)
                }
            }
        }
    }
}

/// The count above the hits, with the edge under it. Announced as it changes, so VoiceOver users typing in the field
/// hear what the query found (#218).
private struct CountLine: View {
    let text: String
    let stale: Bool
    let keyboardShown: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text)
                .pearlText(.labelMedium)
                .foregroundStyle(Pearl.onSurfaceVariant)
                // A smaller gap (#221): with the keyboard open at large text, a third result fits. Tighter while the
                // keyboard is up, so a third result shows whole at 1.3x (#250).
                .padding(.horizontal, Spacing.gutter)
                .padding(.top, keyboardShown ? Spacing.sm : Spacing.md)
                .padding(.bottom, Spacing.sm)
                .onChange(of: text) { _, new in
                    if !stale { AccessibilityNotification.Announcement(new).post() }
                }
            Rectangle()
                .fill(Pearl.outlineVariant)
                .frame(height: 1)
                .padding(.horizontal, Spacing.gutter)
        }
    }
}

private struct SearchNote: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .pearlText(.bodyMedium)
            .foregroundStyle(Pearl.onSurfaceVariant)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.gutter)
            .padding(.vertical, Spacing.xl)
    }
}

/// What the field takes, with examples that break only between them (#250).
private struct SearchHint: View {
    let languages: [String]

    private static func texts(_ keys: [String]) -> [String] {
        keys.map { NSLocalizedString($0, comment: "") }
    }

    var body: some View {
        let style = PearlTextStyle.bodyMedium
        let color = Pearl.onSurfaceVariant
        VStack(alignment: .leading, spacing: 0) {
            Text(String(localized: "search_hint")).pearlText(style).foregroundStyle(color)
            JoinedText(
                parts: Self.texts(["search_hint_examples_1", "search_hint_examples_2", "search_hint_examples_3", "search_hint_examples_4"]),
                style: style,
                color: color
            )
            Text(String(localized: "search_hint_narrow"))
                .pearlText(style)
                .foregroundStyle(color)
                .padding(.top, Spacing.lg)
            JoinedText(
                parts: Self.texts(["search_hint_narrow_examples_1", "search_hint_narrow_examples_2"]),
                style: style,
                color: color
            )
            // With more than two languages the line above the results gives a count; the names are here (#250).
            if languages.count > 2 {
                Text(SearchLabels.scopeNames(languages))
                    .pearlText(style)
                    .foregroundStyle(color)
                    .padding(.top, Spacing.lg)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Spacing.gutter)
        .padding(.vertical, Spacing.xl)
    }
}

private struct NoMatch: View {
    let onOpenScan: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            PearlIconView(.navSearch, size: 32)
                .foregroundStyle(Pearl.onSurfaceVariant)
            Text(String(localized: "search_none_title"))
                .pearlText(.titleMedium)
                .foregroundStyle(Pearl.onSurface)
                .padding(.top, Spacing.md)
                // Heard while typing, like the result count.
                .accessibilityAddTraits(.isHeader)
                .onAppear { AccessibilityNotification.Announcement(String(localized: "search_none_title")).post() }
            Text(String(localized: "search_none_hint"))
                .pearlText(.bodyMedium)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .padding(.top, Spacing.xs)
            if let onOpenScan {
                SecondaryButton(String(localized: "search_none_scan"), action: onOpenScan)
                    .padding(.top, Spacing.md)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.gutter)
        .padding(.vertical, Spacing.xxl)
    }
}

// MARK: - Row

/// One found card: its art (or the numbered placeholder), the collector number as the strongest text, the name, then
/// set and language, and how many copies of this print the user owns. One button for VoiceOver.
private struct SearchResultRow: View {
    let hit: CardSearchHit
    let enabled: Bool
    let keyboardShown: Bool
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private var card: CardEntity { hit.card }

    var body: some View {
        // Two lines each, until the text is large: then a name or a set is shown whole instead of cut.
        let lines: Int? = typeSize.isAccessibilitySize ? nil : 2
        VStack(alignment: .leading, spacing: 0) {
            Button(action: action) {
                HStack(alignment: .center, spacing: 0) {
                    CardImage(
                        url: cardImageUrl(card.imageUrl, quality: .low).flatMap { URL(string: $0) },
                        localId: card.localId,
                        printedTotal: hit.printedTotal
                    )
                    .frame(width: 44)
                    Spacer().frame(width: Spacing.md)
                    VStack(alignment: .leading, spacing: 0) {
                        CollectorNumber(localId: card.localId, printedTotal: hit.printedTotal, style: .titleMedium)
                        Text(card.name)
                            .pearlText(.titleSmall)
                            .foregroundStyle(Pearl.onSurface)
                            .lineLimit(lines)
                            .truncationMode(.tail)
                        // "151, English" as on Review's candidates and the card's own screen (#250).
                        Text(SearchLabels.setAndLanguage(setName: hit.setName, language: card.language))
                            .pearlText(.bodySmall)
                            .foregroundStyle(Pearl.onSurfaceVariant)
                            .lineLimit(lines)
                            .truncationMode(.tail)
                        if hit.owned > 0 {
                            // Last, with the check, as on the card's own screen: number and name stay together at any
                            // text size, and the count reads as a fact about the print, not as part of "/165" (#250).
                            HStack(spacing: Spacing.xs) {
                                PearlIconView(.check, size: 16)
                                    .foregroundStyle(Pearl.onSurfaceVariant)
                                Text(SearchLabels.plural("card_owned_copies", hit.owned))
                                    .pearlText(.bodySmall)
                                    .foregroundStyle(Pearl.onSurface)
                            }
                            .padding(.top, Spacing.xxs)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    PearlIconView(.chevronRight, size: 20)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .padding(.leading, Spacing.xs)
                }
                .padding(.horizontal, Spacing.gutter)
                .padding(.vertical, keyboardShown ? Spacing.sm : Spacing.md)
                .frame(minHeight: 72)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(SearchRowButtonStyle())
            .disabled(!enabled)
            // One label for the whole row: merged, the number's own description would replace the name, set and language.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(SearchLabels.spoken(hit))
            .accessibilityAddTraits(.isButton)
            Rectangle()
                .fill(Pearl.outlineVariant)
                .frame(height: 1)
                .padding(.horizontal, Spacing.gutter)
        }
        .opacity(enabled ? 1 : 0.5)
    }
}

/// A row's press feedback: Material's 12 % state layer.
private struct SearchRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Pearl.onSurface.opacity(configuration.isPressed ? 0.12 : 0))
    }
}

// MARK: - Previews

#Preview("Results") {
    SearchView(initialQuery: "pika", source: PreviewSearchSource())
}

#Preview("No packs, dark") {
    SearchView(source: PreviewSearchSource(languages: []))
        .preferredColorScheme(.dark)
}

#Preview("Picker, large text") {
    SearchView(initialQuery: "charizard", title: "Find the card", onBack: {}, source: PreviewSearchSource())
        .environment(\.dynamicTypeSize, .xxxLarge)
}
