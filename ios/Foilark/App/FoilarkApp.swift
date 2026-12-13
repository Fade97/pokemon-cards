// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

@main
struct FoilarkApp: App {
    /// `-FoilarkDemo` (screenshots, UI tests): sample data in memory, no network, a still camera.
    @State private var container = DemoMode.isRequested ? DemoMode.makeContainer() : AppBootstrap.live()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            AppShell()
                // The app-wide presenters: the copy sheet, the full-screen card viewer and the set share sheet.
                .copySheetHost()
                .cardViewerHost()
                .setShareHost()
                .environment(container)
                .environment(container.router)
                .environment(container.settings)
                // Every `CachedCardImage` decodes through the container's loader, whose photo versions the image
                // service bumps; the shared fallback is for previews only (review d5a).
                .environment(\.cardImageLoader, container.imageLoader ?? .shared)
                .tint(Pearl.seaGlass)
                // `-FoilarkAppearance dark|light` (UI flow screenshots); otherwise the app follows the system, as on
                // Android ("settings_theme_follows").
                .preferredColorScheme(LaunchAppearance.requested)
                // `foilark://card/{cardId}/{language}` (price alerts, #76), registered in project.yml.
                .onOpenURL { container.router.handle(url: $0) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { container.appDidBecomeActive() }
                }
        }
    }
}

/// The appearance a launch argument asks for: `-FoilarkAppearance dark` or `light`; nil follows the system.
enum LaunchAppearance {
    static var requested: ColorScheme? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-FoilarkAppearance"), index + 1 < arguments.count else { return nil }
        switch arguments[index + 1].lowercased() {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }
}
