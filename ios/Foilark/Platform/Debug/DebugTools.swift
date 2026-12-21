// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB
import UIKit

/// Debug helpers, port of android `debug/DebugTools.kt` (debug source set): sample collection data with real TCGdex
/// ids and CDN images, and sample review items. The Settings and Collections "Add sample data" rows and the review
/// screen's "Add sample scans" offer them in debug builds only; demo mode (`-FoilarkDemo`) builds on them.
enum DebugTools {
    #if DEBUG
    static let available = true
    #else
    static let available = false
    #endif

    private struct Sample {
        let localId: String
        let en: String
        let de: String?
        let type: EnergyType
    }

    private static let set151 = [
        Sample(localId: "001", en: "Bulbasaur", de: "Bisasam", type: .grass),
        Sample(localId: "002", en: "Ivysaur", de: "Bisaknosp", type: .grass),
        Sample(localId: "003", en: "Venusaur ex", de: "Bisaflor-ex", type: .grass),
        Sample(localId: "004", en: "Charmander", de: "Glumanda", type: .fire),
        Sample(localId: "005", en: "Charmeleon", de: "Glutexo", type: .fire),
        Sample(localId: "006", en: "Charizard ex", de: "Glurak-ex", type: .fire),
        Sample(localId: "007", en: "Squirtle", de: "Schiggy", type: .water),
        Sample(localId: "008", en: "Wartortle", de: "Schillok", type: .water),
        Sample(localId: "009", en: "Blastoise ex", de: "Turtok-ex", type: .water),
        Sample(localId: "025", en: "Pikachu", de: "Pikachu", type: .lightning),
        Sample(localId: "151", en: "Mew ex", de: "Mew-ex", type: .psychic),
    ]

    static let sampleSets = [
        CardSetEntity(id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international),
        CardSetEntity(id: "sv08", name: "Surging Sparks", series: "Scarlet & Violet", language: "en", printedTotal: 191, region: .international),
        CardSetEntity(id: "SV2a", name: "ポケモンカード151", series: "SV", language: "ja", printedTotal: 165, region: .jp),
    ]

    static var sampleCards: [CardEntity] {
        set151.flatMap { sample in
            [card("sv03.5", sample.localId, sample.en, "en", sample.type)]
                + (sample.de.map { [card("sv03.5", sample.localId, $0, "de", sample.type)] } ?? [])
        } + [
            card("sv08", "057", "Pikachu ex", "en", .lightning),
            card("sv08", "057", "Pikachu-ex", "de", .lightning),
            // JP cards often have no TCGdex image; these show the number placeholder.
            CardEntity(id: "SV2a-006", setId: "SV2a", localId: "006", name: "リザードンex", language: "ja", energyType: .fire),
            CardEntity(id: "SV2a-025", setId: "SV2a", localId: "025", name: "ピカチュウ", language: "ja", energyType: .lightning),
        ]
    }

    /// The sample collection: copies in three sets and three languages, every finish, a graded slab, purchase prices,
    /// a "Trade binder" with two of them, and cached prices. With `pricesAt` nil the prices are dated long ago, so a
    /// reachable price API replaces them on the next refresh (Android); demo mode passes today, so nothing is fetched.
    @discardableResult
    static func addSampleData(database: AppDatabase, pricesAt: Instant? = nil, now: Instant = .now()) async throws -> SampleIds {
        try await database.write { db in
            let catalog = CatalogDao(db)
            try catalog.upsertSets(sampleSets)
            try catalog.upsertCards(sampleCards)
            let copies = CopyDao(db)
            var t = now.minus(seconds: 3600)
            func own(
                _ cardId: String, _ language: String, quantity: Int = 1, finish: Finish = .normal,
                condition: Condition? = .nearMint, grader: Grader? = nil, grade: String? = nil, paidCents: Int64? = nil,
                boughtOn: LocalDate? = nil
            ) throws -> Int64 {
                t = t.plus(seconds: 60)
                return try copies.insert(OwnedCopyEntity(
                    cardId: cardId, cardLanguage: language, quantity: quantity, finish: finish, edition: .unlimited,
                    condition: grader != nil ? nil : condition, grader: grader, grade: grade, purchasePriceCents: paidCents,
                    purchaseCurrency: paidCents.map { _ in "EUR" }, purchaseDate: boughtOn, createdAt: t
                ))
            }
            _ = try own("sv03.5-001", "de", finish: .reverseHolo)
            _ = try own("sv03.5-003", "en", finish: .holo, condition: .lightlyPlayed)
            _ = try own("sv03.5-004", "de", quantity: 3)
            let charizard = try own("sv03.5-006", "de", finish: .holo, paidCents: 3200, boughtOn: LocalDate(year: 2026, month: 3, day: 12))
            _ = try own("sv03.5-006", "en", finish: .holo, grader: .psa, grade: "9", paidCents: 8500)
            _ = try own("sv03.5-009", "en", finish: .holo)
            let pikachu = try own("sv03.5-025", "en", finish: .reverseHolo)
            _ = try own("sv03.5-151", "en", finish: .holo, paidCents: 1500)
            _ = try own("sv08-057", "en", finish: .holo, condition: .moderatelyPlayed)
            _ = try own("SV2a-025", "ja")

            // Adding the sample twice reuses its binder, so the list never shows two with the same name.
            let collections = CollectionDao(db)
            let binder = try collections.allCustom().first { $0.name == "Trade binder" }?.id
                ?? collections.insert(CollectionEntity(name: "Trade binder", kind: .custom, updatedAt: now))
            try collections.addCopy(CollectionCopyCrossRef(collectionId: binder, copyId: charizard))
            try collections.addCopy(CollectionCopyCrossRef(collectionId: binder, copyId: pikachu))

            let dated = pricesAt ?? Instant.parse("2026-01-01T00:00:00Z")!
            // Fetched now when dated recently, so the price refresh leaves them alone.
            let fetched = pricesAt == nil ? dated : now
            func price(_ cardId: String, _ source: PriceSource, _ variant: PriceVariant, _ cents: Int64) -> CachedPriceEntity {
                CachedPriceEntity(
                    cardId: cardId, source: source, variant: variant, currency: source == .cardmarket ? "EUR" : "USD",
                    trend: cents, low: nil, avg: nil, priceDate: dated, fetchedAt: fetched
                )
            }
            try catalog.upsertPrices([
                price("sv03.5-001", .cardmarket, .reverseHolo, 35),
                price("sv03.5-003", .cardmarket, .normal, 420),
                price("sv03.5-004", .cardmarket, .normal, 25),
                price("sv03.5-006", .cardmarket, .normal, 3890),
                price("sv03.5-006", .tcgplayer, .holo, 4410),
                price("sv03.5-009", .cardmarket, .normal, 590),
                price("sv03.5-025", .cardmarket, .reverseHolo, 110),
                price("sv03.5-151", .cardmarket, .normal, 1760),
                price("sv08-057", .cardmarket, .normal, 590),
            ])
            return SampleIds(binder: binder, charizardCopy: charizard, pikachuCopy: pikachu)
        }
    }

    /// Row ids of the sample, for demo mode and tests.
    struct SampleIds: Sendable, Equatable {
        var binder: Int64
        var charizardCopy: Int64
        var pikachuCopy: Int64
    }

    /// Three unsure scans in the review queue, one per reason the queue shows, so the review screen can be checked
    /// without a camera. The crops are plain placeholder pictures, not photos.
    static func addSampleReviewItems(queue: ReviewQueueRepository) async throws {
        func ref(_ localId: String, _ lang: String, _ name: String) -> RefCard {
            RefCard(
                key: "\(lang)/sv03.5-\(localId)", cardId: "sv03.5-\(localId)", lang: lang, setId: "sv03.5", setName: "151",
                localId: localId, official: 165, name: name, imageUrl: "https://assets.tcgdex.net/\(lang)/sv/sv03.5/\(localId)"
            )
        }
        let crop = await placeholderCrop()
        try await queue.enqueue(
            cropJpeg: crop,
            candidates: [Match(index: 0, card: ref("006", "de", "Glurak-ex"), similarity: 0.74),
                         Match(index: 1, card: ref("006", "en", "Charizard ex"), similarity: 0.73)],
            reading: NumberReading(number: "006", total: "165"), reason: .similarCards, checkVariant: false
        )
        try await queue.enqueue(
            cropJpeg: crop,
            candidates: [Match(index: 0, card: ref("025", "en", "Pikachu"), similarity: 0.61),
                         Match(index: 1, card: ref("004", "en", "Charmander"), similarity: 0.52),
                         Match(index: 2, card: ref("007", "en", "Squirtle"), similarity: 0.49)],
            reading: nil, reason: .numberNotRead, checkVariant: false
        )
        try await queue.enqueue(
            cropJpeg: crop,
            candidates: [Match(index: 0, card: ref("151", "en", "Mew ex"), similarity: 0.69)],
            reading: NumberReading(number: "151", total: "165"), reason: .checkVariant, checkVariant: true
        )
    }

    /// A grey card-shaped JPEG with a lighter frame.
    @MainActor
    static func placeholderCrop() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 252, height: 352), format: format).image { context in
            UIColor(red: 0x8A / 255, green: 0x96 / 255, blue: 0x9B / 255, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 252, height: 352))
            UIColor(red: 0xC9 / 255, green: 0xD2 / 255, blue: 0xD6 / 255, alpha: 1).setFill()
            context.fill(CGRect(x: 18, y: 40, width: 216, height: 150))
        }
        return image.jpegData(compressionQuality: 0.85) ?? Data()
    }

    private static func card(_ setId: String, _ localId: String, _ name: String, _ language: String, _ type: EnergyType) -> CardEntity {
        CardEntity(
            id: "\(setId)-\(localId)", setId: setId, localId: localId, name: name, language: language, energyType: type,
            imageUrl: "https://assets.tcgdex.net/\(language)/sv/\(setId)/\(localId)"
        )
    }
}

// MARK: Review's "Add sample scans"

extension ReviewQueueRepository {
    func addSampleItems() async throws {
        guard DebugTools.available else { return }
        try await DebugTools.addSampleReviewItems(queue: self)
    }
}

extension CollectionRepository {
    func addSampleItems() async throws { try await review?.addSampleItems() }
}

// MARK: The debug rows' actions

extension AppContainer {
    /// "Add sample data" (Settings → Debug, the empty Collections home); nil in release builds and without a database.
    var addSampleDataAction: (() -> Void)? {
        guard DebugTools.available, let database else { return nil }
        return { Task { try? await DebugTools.addSampleData(database: database) } }
    }

    /// "Check price alerts now" (Settings → Debug; Android `PriceAlertWorker.runNow`); nil in release builds.
    var checkAlertsAction: (() -> Void)? {
        guard DebugTools.available, let alerts = priceAlerts else { return nil }
        return { Task { _ = await alerts.runNow() } }
    }
}
