// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Whether content has scrolled under the bar, so the bar takes its raised tint and draws its hairline (#218). The
/// scaffolds provide it through the environment; `PearlScrollView` reports into it.
@MainActor
@Observable
final class PearlBarState {
    var scrolled = false
}

private struct PearlScrollOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// A vertical `ScrollView` that tells the surrounding scaffold's bar when content runs under it.
struct PearlScrollView<Content: View>: View {
    private let content: Content
    @Environment(PearlBarState.self) private var barState: PearlBarState?
    private static var space: String { "pearlScroll" }

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollView {
            content
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: PearlScrollOffsetKey.self,
                            value: -proxy.frame(in: .named(Self.space)).minY
                        )
                    }
                )
        }
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(PearlScrollOffsetKey.self) { [barState] offset in
            MainActor.assumeIsolated {
                let scrolled = offset > 1
                if barState?.scrolled != scrolled { barState?.scrolled = scrolled }
            }
        }
    }
}

/// Pearl's top app bar (ADR 0014): flat on the page colour, a quiet raised tint once content scrolls under it, title in
/// the heading weight on one line. 64 pt high, more when large text grows the actions; the bar's colour reaches up
/// under the status bar. `pinnedBelow`: a pinned block under the bar (search field, view switch) takes the tint and
/// draws the edge itself (#221).
struct LumifoilTopAppBar<Title: View, Navigation: View, Actions: View>: View {
    private let scrolled: Bool
    private let pinnedBelow: Bool
    private let hasNavigation: Bool
    private let title: Title
    private let navigation: Navigation
    private let actions: Actions

    init(
        scrolled: Bool = false,
        pinnedBelow: Bool = false,
        hasNavigation: Bool,
        @ViewBuilder title: () -> Title,
        @ViewBuilder navigation: () -> Navigation,
        @ViewBuilder actions: () -> Actions
    ) {
        self.scrolled = scrolled
        self.pinnedBelow = pinnedBelow
        self.hasNavigation = hasNavigation
        self.title = title()
        self.navigation = navigation()
        self.actions = actions()
    }

    var body: some View {
        let container = scrolled ? Pearl.surfaceContainer : Pearl.background
        // A hairline once content runs under the bar, like the bottom bars have. Always laid out, only coloured, so
        // nothing below moves when it shows. Under a pinned block it takes the raised tint (#221).
        let hairline: Color = !scrolled ? .clear : pinnedBelow ? Pearl.surfaceContainer : Pearl.outlineVariant
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                navigation
                // Material starts a bar title 4 pt after the navigation icon, or 16 pt in without one.
                title
                    .padding(.leading, hasNavigation ? Spacing.xs : Spacing.lg - Spacing.xs)
                    .frame(maxWidth: .infinity, alignment: .leading)
                actions
            }
            .padding(.horizontal, Spacing.xs)
            // At least 64 pt: at a large text size the actions (the Scan button) grow the bar instead of being cut.
            .frame(minHeight: 64)
            .background(container, ignoresSafeAreaEdges: .top)
            Rectangle().fill(hairline).frame(height: 1)
        }
        .pearlAnimation(value: scrolled)
        .accessibilityElement(children: .contain)
    }
}

/// The title of a bar: one line, so a long set name never pushes the actions off screen. At a large text size it first
/// shrinks to fit ("Delta-Herrschaft" whole at 1.3x on a 360 pt phone, #250); the ellipsis is the last resort.
struct AppBarTitle: View {
    private let text: String
    @ScaledMetric(relativeTo: .title3) private var size: CGFloat = 20
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The smallest a bar title shrinks to, in points so a large text setting cannot undo it.
    private static let minimumSize: CGFloat = 16

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .pearlText(.titleLarge)
            .foregroundStyle(Pearl.onSurface)
            // One line; at the accessibility sizes the title wraps (the bar grows) rather than shrink to nothing or end
            // in an ellipsis.
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            .truncationMode(.tail)
            // Never above the full size: the factor is at most 1.
            .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : min(1, Self.minimumSize / size))
            .accessibilityAddTraits(.isHeader)
    }
}

/// Where the content of a top-level screen starts: at the gutter, as the bar title does.
private let barTitleInset: CGFloat = Spacing.lg

/// Scaffold of a top-level destination (a tab). With `wordmark` the bar shows the Foilark wordmark instead of `title`;
/// screen readers still get `title` as the screen's label. Put scrolling content in a `PearlScrollView` so the bar tints
/// when content runs under it.
struct TopLevelScaffold<Actions: View, Content: View>: View {
    private let title: String
    private let wordmark: Bool
    private let pinnedBelow: Bool
    private let actions: Actions
    private let content: Content
    @State private var barState = PearlBarState()

    init(
        title: String,
        wordmark: Bool = false,
        pinnedBelow: Bool = false,
        @ViewBuilder actions: () -> Actions,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.wordmark = wordmark
        self.pinnedBelow = pinnedBelow
        self.actions = actions()
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            LumifoilTopAppBar(
                scrolled: barState.scrolled,
                pinnedBelow: pinnedBelow,
                hasNavigation: false,
                title: {
                    // Material starts a bar title 16 pt in; the screen's content starts at the gutter. The extra inset
                    // puts both on one left edge (#218).
                    Group {
                        if wordmark { LumifoilWordmark() } else { AppBarTitle(title) }
                    }
                    .padding(.leading, Spacing.gutter - barTitleInset)
                },
                navigation: { EmptyView() },
                actions: { actions }
            )
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Pearl.background.ignoresSafeArea())
        .environment(barState)
    }
}

extension TopLevelScaffold where Actions == EmptyView {
    init(title: String, wordmark: Bool = false, pinnedBelow: Bool = false, @ViewBuilder content: () -> Content) {
        self.init(title: title, wordmark: wordmark, pinnedBelow: pinnedBelow, actions: { EmptyView() }, content: content)
    }
}

/// Scaffold of a screen below a tab or a task (set, card, review): back arrow, title, optional actions and bottom bar.
struct DetailScaffold<Actions: View, BottomBar: View, Content: View>: View {
    private let title: String
    private let onBack: () -> Void
    private let backDescription: String
    private let pinnedBelow: Bool
    private let actions: Actions
    private let bottomBar: BottomBar
    private let content: Content
    @State private var barState = PearlBarState()

    init(
        title: String,
        onBack: @escaping () -> Void,
        backDescription: String = String(localized: "action_back"),
        pinnedBelow: Bool = false,
        @ViewBuilder actions: () -> Actions,
        @ViewBuilder bottomBar: () -> BottomBar,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.onBack = onBack
        self.backDescription = backDescription
        self.pinnedBelow = pinnedBelow
        self.actions = actions()
        self.bottomBar = bottomBar()
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            LumifoilTopAppBar(
                scrolled: barState.scrolled,
                pinnedBelow: pinnedBelow,
                hasNavigation: true,
                title: { AppBarTitle(title) },
                navigation: { BackButton(accessibilityLabel: backDescription, action: onBack) },
                actions: { actions }
            )
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            bottomBar
        }
        .background(Pearl.background.ignoresSafeArea())
        .environment(barState)
    }
}

extension DetailScaffold where Actions == EmptyView, BottomBar == EmptyView {
    init(
        title: String,
        onBack: @escaping () -> Void,
        backDescription: String = String(localized: "action_back"),
        pinnedBelow: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            title: title,
            onBack: onBack,
            backDescription: backDescription,
            pinnedBelow: pinnedBelow,
            actions: { EmptyView() },
            bottomBar: { EmptyView() },
            content: content
        )
    }
}
