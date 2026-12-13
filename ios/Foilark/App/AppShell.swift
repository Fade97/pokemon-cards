// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// App shell, port of `CardIndexApp.kt`: the first-run language picker until it is answered, then the four top-level
/// destinations. Compact width (iPhone) gets a tab bar, regular width (iPad) a sidebar; both show one
/// `NavigationStack` per tab from the shared `AppRouter`.
struct AppShell: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        Group {
            if container.isPickingLanguages {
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

/// iPhone: the tab bar (Android `AppNavigationBar`).
private struct TabShell: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.selectedTab) {
            ForEach(TopLevelDestination.allCases) { tab in
                TabStack(tab: tab)
                    .tabItem { Label(LocalizedStringKey(tab.labelKey), systemImage: tab.systemImage) }
                    .tag(tab)
                    .accessibilityIdentifier("tab.\(tab.route)")
            }
        }
    }
}

/// iPad: a sidebar with the same destinations, the selected tab's stack as the detail.
private struct SplitShell: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var router = router
        NavigationSplitView {
            List(TopLevelDestination.allCases, selection: $router.sidebarSelection) { tab in
                Label(LocalizedStringKey(tab.labelKey), systemImage: tab.systemImage)
                    .tag(tab)
                    .accessibilityIdentifier("sidebar.\(tab.route)")
            }
            .navigationTitle(Text("app_name"))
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
                .toolbar {
                    if tab.showsScanShortcut {
                        ToolbarItem(placement: .topBarTrailing) {
                            ScanShortcut { router.navigateTopLevel(.scan) }
                        }
                    }
                }
                .navigationDestination(for: AppRoute.self) { route in
                    RouteView(route: route)
                }
        }
    }
}
