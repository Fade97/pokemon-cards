// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import UserNotifications
import XCTest

@testable import Foilark

/// android `PriceAlertNotifications.post`: the copy, the card link and the card the notification names.
final class PriceAlertNotificationTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    /// A bundle without the app's strings, so the English fallback of the template is what is tested.
    private var emptyBundle: Bundle { Bundle(for: Self.self) }

    private func pikachu(_ language: String = "de") -> CardEntity {
        card("sv03.5-025", "sv03.5", "025", language).named("Pikachu")
    }

    private func hit(_ alert: PriceAlert, price: Int64, currency: String = "EUR") -> PriceAlertHit {
        PriceAlertHit(alert: alert, price: MarketPrice(amountMinor: price, currency: currency))
    }

    // MARK: Copy

    func testARiseSaysWhatItRoseToAndWhatTheAlertWas() {
        let content = PriceAlertNotificationContent.make(
            hit: hit(priceAlert("u-1", threshold: 1000), price: 1250), card: pikachu(), bundle: emptyBundle, locale: en
        )
        XCTAssertEqual(content.title, "025 Pikachu")
        XCTAssertEqual(content.body, "Rose to €12.50 (your alert: €10.00 or more)")
    }

    func testAFallSaysWhatItFellTo() {
        let alert = priceAlert("u-2", direction: .below, threshold: 500, source: .tcgplayer, currency: "USD")
        let content = PriceAlertNotificationContent.make(hit: hit(alert, price: 450, currency: "USD"), card: pikachu("en"), bundle: emptyBundle, locale: en)
        XCTAssertEqual(content.body, "Fell to $4.50 (your alert: $5.00 or less)")
    }

    func testAnAmountFollowsTheDevicesLocale() {
        let content = PriceAlertNotificationContent.make(
            hit: hit(priceAlert(threshold: 1000), price: 1250), card: pikachu(), bundle: emptyBundle, locale: Locale(identifier: "de_DE")
        )
        XCTAssertTrue(content.body.contains("12,50"), content.body)
        XCTAssertTrue(content.body.contains("10,00"), content.body)
    }

    func testACardTheCatalogLacksIsNamedByItsId() {
        let content = PriceAlertNotificationContent.make(hit: hit(priceAlert(), price: 1250), card: nil, bundle: emptyBundle, locale: en)
        XCTAssertEqual(content.title, "sv03.5-025")
    }

    func testTheTemplatesKeepAndroidsWording() {
        XCTAssertEqual(PriceAlertNotificationContent.template(.above, bundle: emptyBundle), "Rose to %1$@ (your alert: %2$@ or more)")
        XCTAssertEqual(PriceAlertNotificationContent.template(.below, bundle: emptyBundle), "Fell to %1$@ (your alert: %2$@ or less)")
    }

    func testTheAppsCatalogHasBothTemplatesWithTheirTwoAmounts() {
        // strings.xml's keys are in Localizable.xcstrings: with `%1$s` / `%2$s` as `%1$@` / `%2$@`.
        for key in ["alerts_notification_above", "alerts_notification_below"] {
            let text = Bundle.main.localizedString(forKey: key, value: "<missing>", table: nil)
            if text == "<missing>" { continue } // a test run without the app's resources
            XCTAssertTrue(text.contains("%1$@") && text.contains("%2$@"), "\(key): \(text)")
        }
    }

    // MARK: Identity and link

    func testOneNotificationPerAlertReplacesTheOlderOne() {
        let content = PriceAlertNotificationContent.make(hit: hit(priceAlert("u-77"), price: 1250), card: pikachu(), bundle: emptyBundle, locale: en)
        XCTAssertEqual(content.identifier, "u-77", "Android: notify(tag = alert uuid, id = 0)")
    }

    func testTheTapOpensTheCardOfTheAlertsPrint() {
        let content = PriceAlertNotificationContent.make(hit: hit(priceAlert(), price: 1250), card: pikachu(), bundle: emptyBundle, locale: en)
        XCTAssertEqual(content.url.absoluteString, "foilark://card/sv03.5-025/de")
        XCTAssertEqual(AppRoute(deepLink: content.url), .collectionsCard(cardId: "sv03.5-025", language: "de"))
    }

    func testCardIdsWithSpecialCharactersSurviveTheLink() {
        let alert = priceAlert(cardId: "swsh12.5-GG01")
        let content = PriceAlertNotificationContent.make(hit: hit(alert, price: 1250), card: nil, bundle: emptyBundle, locale: en)
        XCTAssertEqual(AppRoute(deepLink: content.url), .collectionsCard(cardId: "swsh12.5-GG01", language: "de"))
    }

    func testTheNotificationCarriesTheLinkForTheTapHandler() throws {
        let content = PriceAlertNotificationContent.make(hit: hit(priceAlert(), price: 1250), card: pikachu(), bundle: emptyBundle, locale: en)
        let system = UserNotificationAlertNotifier.unContent(content)

        XCTAssertEqual(system.title, content.title)
        XCTAssertEqual(system.body, content.body)
        XCTAssertEqual(system.threadIdentifier, "price_alerts")
        let url = PriceAlertNotificationDelegate.url(from: system.userInfo)
        XCTAssertEqual(url, content.url)
    }

    func testOnlyOurOwnLinksAreTakenFromANotification() {
        XCTAssertNil(PriceAlertNotificationDelegate.url(from: [:]))
        XCTAssertNil(PriceAlertNotificationDelegate.url(from: ["url": 42]))
        XCTAssertEqual(PriceAlertNotificationDelegate.url(from: ["url": "foilark://card/a-1/en"])?.absoluteString, "foilark://card/a-1/en")
    }

    // MARK: Which print

    func testTheNotificationNamesThePrintOfTheAlertsLanguageElseAnyPrint() {
        let prints = [pikachu("en"), pikachu("de"), card("sv03.5-006", "sv03.5", "006", "de")]
        XCTAssertEqual(PriceAlertNotificationContent.cardPrint(for: priceAlert(), in: prints)?.language, "de")
        let english = PriceAlert(
            uuid: "x", cardId: "sv03.5-025", cardLanguage: "ja", source: .cardmarket, variant: .normal, direction: .above,
            thresholdMinor: 100, currency: "EUR", createdAt: .epoch
        )
        XCTAssertEqual(PriceAlertNotificationContent.cardPrint(for: english, in: prints)?.id, "sv03.5-025", "no Japanese print: any print of the card")
        XCTAssertNil(PriceAlertNotificationContent.cardPrint(for: priceAlert(cardId: "base1-4"), in: prints))
    }
}
