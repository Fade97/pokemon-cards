// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import UserNotifications
import os

/// What the alert check needs from the notification system: android `PriceAlertNotifications` (`permitted`, `post`)
/// and the permission request the card screen makes after the user's first alert.
protocol AlertNotifying: Sendable {
    /// Whether notifications can show: authorized, provisional or ephemeral. Without it a check would disarm alerts
    /// that nobody saw, so the worker keeps them armed until the user allows notifications again.
    func permitted() async -> Bool

    /// Asks for the permission when the system hasn't asked yet; true when notifications are allowed afterwards. Called
    /// when the user creates their first alert and not before (Android 13+ asks at the same moment).
    func requestPermissionIfNeeded() async -> Bool

    /// One notification per fired alert; a new one for the same alert replaces the old.
    func post(_ hits: [PriceAlertHit]) async

    /// `post` that reports which alerts' notifications the system accepted (by alert uuid), so only those leave the
    /// outbox. One refused notification doesn't stop the others.
    func deliver(_ hits: [PriceAlertHit]) async -> Set<String>
}

extension AlertNotifying {
    /// For notifiers that can't tell: everything posted counts as delivered.
    func deliver(_ hits: [PriceAlertHit]) async -> Set<String> {
        await post(hits)
        return Set(hits.map(\.alert.uuid))
    }
}

/// The text and the link of one alert notification (android `PriceAlertNotifications.post`).
struct PriceAlertNotificationContent: Sendable, Hashable {
    /// `userInfo` key of the card deep link.
    static let urlKey = "url"
    /// Groups the notifications like Android's "Price alerts" channel.
    static let threadIdentifier = "price_alerts"

    var identifier: String
    var title: String
    var body: String
    var url: URL

    /// - Parameter card: the alert's print, else any print of the card; nil when the catalog doesn't have it (the title
    ///   is then the card id).
    static func make(hit: PriceAlertHit, card: CardEntity?, bundle: Bundle = .main, locale: Locale = .current) -> PriceAlertNotificationContent {
        let alert = hit.alert
        let name = card.map { "\($0.localId) \($0.name)" } ?? alert.cardId
        let price = Money.format(hit.price.amountMinor, currency: hit.price.currency, locale: locale)
        let threshold = Money.format(alert.thresholdMinor, currency: alert.currency, locale: locale)
        return PriceAlertNotificationContent(
            identifier: alert.uuid, title: name,
            body: String(format: template(alert.direction, bundle: bundle), price, threshold),
            url: AppRoute.cardDeepLink(cardId: alert.cardId, language: alert.cardLanguage)
        )
    }

    /// The print the notification names: the alert's own language, else any print of the card.
    static func cardPrint(for alert: PriceAlert, in prints: [CardEntity]) -> CardEntity? {
        let ofCard = prints.filter { $0.id == alert.cardId }
        return ofCard.first { $0.language == alert.cardLanguage } ?? ofCard.first
    }

    /// `alerts_notification_above` / `alerts_notification_below` of strings.xml: "Rose to %1$s (your alert: %2$s or
    /// more)". The English text is also the fallback when the catalog has no entry.
    static func template(_ direction: AlertDirection, bundle: Bundle = .main) -> String {
        let key = direction == .above ? "alerts_notification_above" : "alerts_notification_below"
        let fallback = direction == .above ? "Rose to %1$@ (your alert: %2$@ or more)" : "Fell to %1$@ (your alert: %2$@ or less)"
        let text = bundle.localizedString(forKey: key, value: fallback, table: nil)
        return text == key ? fallback : text
    }
}

/// `UNUserNotificationCenter`: local notifications only, no push and no remote registration.
struct UserNotificationAlertNotifier: AlertNotifying {
    private let database: AppDatabase
    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "PriceAlerts")

    init(database: AppDatabase) { self.database = database }

    func permitted() async -> Bool {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        default: return false
        }
    }

    func requestPermissionIfNeeded() async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return await permitted() }
        do {
            return try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            Self.log.error("Notification permission request failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    func post(_ hits: [PriceAlertHit]) async { _ = await deliver(hits) }

    func deliver(_ hits: [PriceAlertHit]) async -> Set<String> {
        guard !hits.isEmpty, await permitted() else { return [] }
        let ids = Array(Set(hits.map(\.alert.cardId)))
        let prints = (try? await database.read { try CatalogDao($0).cardsByIds(ids) }) ?? []
        let center = UNUserNotificationCenter.current()
        var delivered = Set<String>()
        for hit in hits {
            let alert = hit.alert
            let card = PriceAlertNotificationContent.cardPrint(for: alert, in: prints)
            let content = PriceAlertNotificationContent.make(hit: hit, card: card)
            let request = UNNotificationRequest(identifier: content.identifier, content: Self.unContent(content), trigger: nil)
            do {
                // The id is the alert's uuid, so a retried delivery replaces instead of duplicating.
                try await center.add(request)
                delivered.insert(alert.uuid)
            } catch {
                // Stays in the outbox for the next run; the others still go out.
                Self.log.error("Could not post an alert notification: \(String(describing: error), privacy: .public)")
            }
        }
        return delivered
    }

    static func unContent(_ content: PriceAlertNotificationContent) -> UNMutableNotificationContent {
        let out = UNMutableNotificationContent()
        out.title = content.title
        out.body = content.body
        out.sound = .default
        out.threadIdentifier = PriceAlertNotificationContent.threadIdentifier
        out.userInfo = [PriceAlertNotificationContent.urlKey: content.url.absoluteString]
        return out
    }
}

/// Opens the card of a tapped alert notification (`foilark://card/{cardId}/{language}`) and shows notifications that
/// arrive while the app is open. `UNUserNotificationCenter` holds its delegate weakly: whoever installs it keeps it.
final class PriceAlertNotificationDelegate: NSObject, @preconcurrency UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let openURL: @Sendable (URL) -> Void

    /// - Parameter openURL: routes the link, e.g. `AppRouter.handle(url:)` on the main actor.
    init(openURL: @escaping @Sendable (URL) -> Void) { self.openURL = openURL }

    /// The link a notification carries, nil for one that isn't ours.
    static func url(from userInfo: [AnyHashable: Any]) -> URL? {
        (userInfo[PriceAlertNotificationContent.urlKey] as? String).flatMap(URL.init(string:))
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier, let url = Self.url(from: response.notification.request.content.userInfo) {
            openURL(url)
        }
        completionHandler()
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
