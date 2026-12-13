// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

@main
struct FoilarkApp: App {
    @State private var container = AppBootstrap.live()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            AppShell()
                .environment(container)
                .environment(container.router)
                .environment(container.settings)
                .tint(Pearl.seaGlass)
                // `foilark://card/{cardId}/{language}` (price alerts, #76). The scheme still has to be registered in
                // the target's Info.plist (`CFBundleURLTypes`, project.yml) for the system to route it here.
                .onOpenURL { container.router.handle(url: $0) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { container.appDidBecomeActive() }
                }
        }
    }
}
