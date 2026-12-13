// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Observation

/// The card picked in Review's "Find the card" (#129), handed back to the Review screen (Android: `PICKED_CARD` in the
/// review entry's saved state).
struct PickedCard: Hashable, Sendable {
    let itemId: Int64
    let cardId: String
    let language: String
}

/// Navigation state of the app: the selected tab and one back stack per tab. Port of the `NavHostController` use in
/// `CardIndexApp.kt`: a tab left keeps its stack, the tab opened shows its own; `navigateTopLevel(_:fresh:)` is
/// `NavHostController.navigateTopLevel`. Phone (`TabView`) and iPad (`NavigationSplitView`) share this state, so a
/// size-class change keeps every stack.
@MainActor
@Observable
final class AppRouter {
    /// Scan is the start destination, as on Android.
    var selectedTab: TopLevelDestination = .scan

    /// The screens pushed on each tab above its root, oldest first.
    private(set) var paths: [TopLevelDestination: [AppRoute]] = [:]

    /// Set by the Review picker, consumed (and cleared) by the Review screen.
    var pickedCard: PickedCard? = nil

    init(selectedTab: TopLevelDestination = .scan) {
        self.selectedTab = selectedTab
    }

    /// The back stack of [tab] above its root; bindable for `NavigationStack(path:)`.
    subscript(path tab: TopLevelDestination) -> [AppRoute] {
        get { paths[tab] ?? [] }
        set { paths[tab] = newValue }
    }

    /// The iPad sidebar's selection: always one tab; picking one switches like the tab bar does.
    var sidebarSelection: TopLevelDestination? {
        get { selectedTab }
        set { if let newValue { navigateTopLevel(newValue) } }
    }

    /// The screen on top of the selected tab.
    var currentRoute: AppRoute { self[path: selectedTab].last ?? selectedTab.root }

    /// Opens [route] on top of the selected tab (`navController.navigate(route)`).
    func navigate(_ route: AppRoute) {
        self[path: selectedTab].append(route)
    }

    /// Switches to [route]'s own tab and opens it there; a tab root just switches. Used across tabs, e.g. Scan
    /// opening a set in Collections.
    func open(_ route: AppRoute) {
        navigateTopLevel(route.tab)
        if !route.isTabRoot { self[path: route.tab].append(route) }
    }

    /// Switches to a tab as the tab bar does: the tab left keeps its state, the tab opened shows its own. With [fresh]
    /// the opened tab starts at its first screen instead, for shortcuts that promise that screen (#249).
    func navigateTopLevel(_ destination: TopLevelDestination, fresh: Bool = false) {
        if fresh { paths[destination] = [] }
        selectedTab = destination
    }

    /// Back: the screen below on the selected tab. False on a tab root, where there is nothing to go back to.
    @discardableResult
    func popBack() -> Bool {
        guard !self[path: selectedTab].isEmpty else { return false }
        self[path: selectedTab].removeLast()
        return true
    }

    /// Review's picker hands its card back and closes, like the Android picker setting `PICKED_CARD` and popping.
    func returnPickedCard(_ card: PickedCard) {
        pickedCard = card
        popBack()
    }

    /// Opens a deep link. The card of a price alert opens in Collections above its home, the back stack a
    /// `navDeepLink` builds on Android. Returns false for a URL that is not one of the app's links.
    @discardableResult
    func handle(url: URL) -> Bool {
        guard let route = AppRoute(deepLink: url) else { return false }
        paths[route.tab] = route.isTabRoot ? [] : [route]
        selectedTab = route.tab
        return true
    }
}
