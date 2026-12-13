// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The links Settings and the consent screen open (Android `SettingsScreen.kt`: `BuildConfig.PRIVACY_POLICY_URL`,
/// `IMPRINT_URL`, `SOURCE_CODE_URL`).
enum SettingsLinks {
    /// The page picks German or English from the browser's language.
    static let privacyPolicy = "https://foilark.app/privacy"
    /// The provider's imprint (§ 5 DDG, #226) on the app's website.
    static let imprint = "https://foilark.app/imprint"
    /// The app's source, which GPLv3 asks to offer (#130).
    static let sourceCode = "https://github.com/Fade97/pokemon-cards"
}

/// The Settings texts that are built, not just looked up.
enum SettingsLabels {
    /// "Saved 1 copy." / "Saved 12 copies." (`pluralStringResource(R.plurals.settings_exported, …)`).
    static func exported(_ copies: Int) -> String {
        String.localizedStringWithFormat(NSLocalizedString("settings_exported", comment: ""), copies)
    }

    /// "Imported: 3 added, 1 updated, 0 unchanged, 0 skipped (card not on this phone)." and, when the file had price
    /// alerts, a second line about them.
    static func imported(_ result: ImportResult) -> String {
        let copies = String(
            format: String(localized: "settings_imported"),
            result.copiesAdded, result.copiesUpdated, result.copiesUnchanged, result.copiesSkipped
        )
        guard result.hasAlerts else { return copies }
        let alerts = String(
            format: String(localized: "settings_imported_alerts"),
            result.alertsAdded, result.alertsUnchanged, result.alertsSkipped
        )
        return copies + "\n" + alerts
    }

    static func backupFailed(_ reason: String) -> String {
        String(format: String(localized: "settings_backup_failed"), reason)
    }

    static func refreshed(cards: Int) -> String {
        String(format: String(localized: "settings_price_refreshed"), cards)
    }

    static func version(_ info: AppInfo) -> String {
        String(format: String(localized: "settings_version"), info.version, info.build)
    }

    static var appName: String { String(localized: "app_name") }

    /// "Follows your region: Cardmarket, EUR".
    static func autoSubtitle(_ region: PriceSource) -> String {
        let market = region == .cardmarket ? String(localized: "settings_price_cardmarket") : String(localized: "settings_price_tcgplayer")
        return String(format: String(localized: "settings_price_auto_sub"), market)
    }

    /// The title and the line under it of one choice of the main price.
    static func priceOption(_ option: PriceSourcePreference, region: PriceSource) -> (title: String, subtitle: String) {
        switch option {
        case .auto:
            return (title: String(localized: "settings_price_auto"), subtitle: autoSubtitle(region))
        case .cardmarket:
            return (title: String(localized: "settings_price_cardmarket_name"), subtitle: String(localized: "settings_price_eur"))
        case .tcgplayer:
            return (title: String(localized: "settings_price_tcgplayer_name"), subtitle: String(localized: "settings_price_usd"))
        }
    }

    static func noBrowser(_ key: NoBrowser, _ url: String) -> String {
        String(format: key.text, url)
    }

    /// The "No browser to open …" sentences, one per link.
    enum NoBrowser {
        case privacyPolicy, imprint, sourceCode, feedback, feedbackEmail, license

        var text: String {
            switch self {
            case .privacyPolicy: String(localized: "settings_privacy_policy_no_browser")
            case .imprint: String(localized: "settings_imprint_no_browser")
            case .sourceCode: String(localized: "settings_source_code_no_browser")
            case .feedback: String(localized: "settings_feedback_no_browser")
            case .feedbackEmail: String(localized: "settings_feedback_email_no_app")
            case .license: String(localized: "settings_licenses_no_browser")
            }
        }
    }

    // MARK: Price alerts (`PriceAlertRow`)

    /// "Rises to €15.00" / "Falls to €8.00".
    static func alertRule(_ alert: PriceAlert) -> String {
        let amount = Money.format(alert.thresholdMinor, currency: alert.currency)
        switch alert.direction {
        case .above: return String(format: String(localized: "alerts_rule_above"), amount)
        case .below: return String(format: String(localized: "alerts_rule_below"), amount)
        }
    }

    /// The market, the printing and whether it already notified: "Cardmarket trend, all languages · Normal".
    static func alertDetails(_ alert: PriceAlert, locale: Locale = .current, timeZone: TimeZone = .current) -> [String] {
        let market = alert.source == .cardmarket ? String(localized: "price_label_cardmarket") : String(localized: "price_label_tcgplayer")
        let variant: String
        switch alert.variant {
        case .normal: variant = String(localized: "finish_normal")
        case .holo: variant = String(localized: "finish_holo")
        case .reverseHolo: variant = String(localized: "finish_reverse_holo")
        case .firstEdition: variant = String(localized: "edition_first")
        case .firstEditionHolo: variant = String(localized: "edition_first_holo")
        }
        var parts = [market, variant]
        if let triggered = alert.triggeredAt {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = timeZone
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            let date = formatter.string(from: Date(timeIntervalSince1970: Double(triggered.epochMilliseconds) / 1000))
            let format = alert.armed ? String(localized: "alerts_last_notified") : String(localized: "alerts_notified")
            parts.append(String(format: format, date))
        }
        return parts
    }
}
