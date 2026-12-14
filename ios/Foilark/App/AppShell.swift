// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit

/// App shell, port of `CardIndexApp.kt`: the first-run language picker until it is answered, then the four top-level
/// destinations. Compact width (iPhone) gets Pearl's bottom bar, regular width (iPad) a sidebar; both show one
/// `NavigationStack` per tab from the shared `AppRouter`.
struct AppShell: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        Group {
            if container.startupError != nil {
                // The collection could not be read: say so rather than show it empty (review d5b).
                StartupErrorScreen { container.retryOpeningDatabase() }
            } else if container.isPickingLanguages {
                // First run (#39): pick the card languages before anything else.
                NavigationStack {
                    RouteView(route: .languagePicker)
                }
            } else if sizeClass == .regular {
                SplitShell()
            } else {
                TabShell()
            }
        }
        .background(Pearl.paper.ignoresSafeArea())
    }
}

/// iPhone: Pearl's full-width bottom bar (Android `AppNavigationBar`). The `TabView` keeps one stack per tab alive and
/// tells a tab when it is shown or left (Scan stops its camera); its own floating tab bar is hidden for Pearl's.
private struct TabShell: View {
    @Environment(AppRouter.self) private var router
    /// The keyboard covers the bar on Android; here the bar steps aside while it is up, so the screen keeps the room.
    @State private var keyboardShown = false

    var body: some View {
        @Bindable var router = router
        // The bar sits under the tabs, not over them: an inset on a tab's stack does not reach the screens pushed on
        // it, so their own bottom bars (the card's "Add a copy") ended up behind it.
        VStack(spacing: 0) {
            TabView(selection: $router.selectedTab) {
                ForEach(TopLevelDestination.allCases) { tab in
                    TabStack(tab: tab)
                        .tag(tab)
                }
            }
            if !keyboardShown {
                AppNavigationBar(selected: router.selectedTab) { router.navigateTopLevel($0) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardShown = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardShown = false
        }
    }
}

/// iPad: a sidebar with the same destinations, the selected tab's stack as the detail. Android has no tablet layout;
/// the sidebar is the iPad idiom, drawn with Pearl's icons, type and selection pill.
private struct SplitShell: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        NavigationSplitView {
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(TopLevelDestination.allCases) { tab in
                        AppSidebarRow(destination: tab, isSelected: router.selectedTab == tab) {
                            router.navigateTopLevel(tab)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
            }
            .background(Pearl.paper)
            .navigationTitle(Text("app_name"))
            .navigationBarTitleDisplayMode(.inline)
        } detail: {
            TabStack(tab: router.selectedTab)
                .id(router.selectedTab)
        }
    }
}

/// One tab: its root screen and the screens opened from it. Back is the stack's own back button and swipe.
struct TabStack: View {
    let tab: TopLevelDestination
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router[path: tab]) {
            RouteView(route: tab.root)
                .toolbar(.hidden, for: .tabBar)
                .toolbar {
                    if tab.showsScanShortcut {
                        ToolbarItem(placement: .topBarTrailing) {
                            ScanShortcut { router.navigateTopLevel(.scan) }
                        }
                    }
                }
                .navigationDestination(for: AppRoute.self) { route in
                    RouteView(route: route)
                        .toolbar(.hidden, for: .tabBar)
                }
        }
    }
}
