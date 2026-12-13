// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The user's main market (android `AppSettings.primarySource`): the `price_source` setting, where AUTO follows the
/// region (`PriceRegion`, DESIGN.md: EU locales → Cardmarket EUR, US → TCGplayer USD).
enum MainPriceSource {
    /// The market of `preference` in the device's region. AUTO takes `Locale.current.region` (the region set in
    /// Settings → General → Language & Region): US, Canada and the US territories get TCGplayer, everyone else
    /// Cardmarket, also a locale without a region (`PriceRegion`). `PriceSourcePreference` is the settings store's;
    /// FoilarkCore has an enum of the same name and cases, which the app's own declaration shadows.
    static func resolve(_ preference: PriceSourcePreference, regionCode: String? = Locale.current.region?.identifier) -> PriceSource {
        switch preference {
        case .auto: return PriceRegion.defaultSource(regionCode: regionCode)
        case .cardmarket: return .cardmarket
        case .tcgplayer: return .tcgplayer
        }
    }

    /// The market now.
    @MainActor
    static func current(settings: AppSettingsStore, regionCode: String? = Locale.current.region?.identifier) -> PriceSource {
        resolve(settings.priceSource, regionCode: regionCode)
    }

    /// The market now, then after every change of the setting.
    @MainActor
    static func observe(settings: AppSettingsStore, regionCode: String? = Locale.current.region?.identifier) -> AsyncStream<PriceSource> {
        ObservedValue.stream { resolve(settings.priceSource, regionCode: regionCode) }
    }
}
