// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Observation

// Slots for the services Wave B provides. Each feature agent grows its protocol (or swaps in a concrete type) and
// assigns its implementation in `AppContainer.init`; until then a slot is nil and the screens show their stub.

/// Collections, copies, wishlist (Android `data/collections`, `data/db`).
protocol CollectionsService: AnyObject {}
/// Prices, price history and alerts (Android `data/prices`, `data/alerts`).
protocol PricesService: AnyObject {}
/// Language packs (Android `data/packs`).
protocol PacksService: AnyObject {
    /// At least one language pack is on the device (Android `packs.installed.value.isEmpty == false`).
    var hasInstalledPacks: Bool { get }
}
/// Card recognition (Android `recognition/`).
protocol RecognitionService: AnyObject {}
/// Card images and the user's own photos (Android `data/images`).
protocol ImagesService: AnyObject {}
/// Scan contributions (Android `data/contributions`).
protocol ContributionsService: AnyObject {}

/// The app's dependencies, created once in `FoilarkApp` and handed down with `.environment`. Port of the Android
/// `AppContainer` reached through `LocalContext.current.appContainer`.
@MainActor
@Observable
final class AppContainer {
    let settings: AppSettingsStore
    let packPreferences: PackPreferences
    let router: AppRouter

    var collections: (any CollectionsService)? = nil
    var prices: (any PricesService)? = nil
    var packs: (any PacksService)? = nil
    var recognition: (any RecognitionService)? = nil
    var images: (any ImagesService)? = nil
    var contributions: (any ContributionsService)? = nil

    /// The first-run language picker shows instead of the tabs (#39). Decided once at start, as Android's
    /// `rememberSaveable` does: answered once, Settings changes the languages later.
    private(set) var isPickingLanguages: Bool

    init(
        defaults: UserDefaults = .standard,
        router: AppRouter? = nil,
        packs: (any PacksService)? = nil
    ) {
        let settings = AppSettingsStore(defaults: defaults)
        let packPreferences = PackPreferences(defaults: defaults)
        self.settings = settings
        self.packPreferences = packPreferences
        self.router = router ?? AppRouter()
        self.packs = packs
        isPickingLanguages = FirstRunGate.needsLanguagePicker(
            pickerDone: packPreferences.pickerDone,
            wanted: packPreferences.wanted,
            anyPackInstalled: packs?.hasInstalledPacks ?? settings.languagePackInstalledStub
        )
    }

    /// The picker was answered, with a choice or "Not now" (`LanguagesViewModel`: `packs.pickerDone = true`).
    func finishLanguagePicker() {
        packPreferences.pickerDone = true
        isPickingLanguages = false
    }
}

/// When the app opens the language picker before anything else (`CardIndexApp.kt`, #39).
enum FirstRunGate {
    /// Android: `!packs.pickerDone && packs.wanted.isEmpty() && packs.installed.value.isEmpty`.
    static func needsLanguagePicker(pickerDone: Bool, wanted: Set<String>, anyPackInstalled: Bool) -> Bool {
        !pickerDone && wanted.isEmpty && !anyPackInstalled
    }
}
