// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import os

extension PackManager {
    /// The pack service as the app runs it: files in Application Support (excluded from the backup), the production API
    /// (Android `AppContainer.packs`).
    static func live(
        preferences: PackPreferences,
        defaults: UserDefaults = .standard,
        importer: (any PackCatalogImporting)? = nil,
        root: URL? = nil
    ) throws -> PackManager {
        let store = PackStore(root: try root ?? PackStore.defaultRoot())
        let setting = PackMobileDataSetting(defaults: defaults)
        let http = PackHttp(downloadDir: store.downloadDir, allowsMobileData: { setting.isOn })
        return PackManager(store: store, prefs: preferences, http: http, importer: importer)
    }
}

extension AppContainer {
    /// The container the app runs with: the real packs service, its background scheduling, and the first-run gate
    /// reading what is installed. Registers the background refresh, so call it while the app launches.
    static func live(defaults: UserDefaults = .standard, importer: (any PackCatalogImporting)? = nil) -> AppContainer {
        let settings = AppSettingsStore(defaults: defaults)
        let preferences = PackPreferences(defaults: defaults)
        let manager: PackManager
        do {
            manager = try PackManager.live(preferences: preferences, defaults: defaults, importer: importer)
        } catch {
            Logger(subsystem: "de.fabianduerkop.foilark", category: "Packs")
                .error("the pack store could not be opened: \(String(describing: error), privacy: .public)")
            return AppContainer(defaults: defaults, settings: settings, packPreferences: preferences)
        }
        let container = AppContainer(
            defaults: defaults, packs: manager, settings: settings, packPreferences: preferences
        )
        let coordinator = PackSyncCoordinator(manager: manager, preferences: preferences, defaults: defaults)
        container.packSync = coordinator
        coordinator.registerBackgroundRefresh()
        coordinator.start()
        return container
    }
}
