// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import FoilarkCore

/// The pure parts of android `data/collections/CollectionRepositoryTest.kt` and `data/scan/ScanTargetTest.kt`. The
/// Kotlin tests go through Room; the storage half is Wave B's (`CollectionStore`), the rules are tested here.
final class CollectionRulesTests: XCTestCase {
    private var set151: CardSetEntity { fxCatalogSets[0] }
    private var setJP: CardSetEntity { fxCatalogSets[1] }

    private func item(_ cardId: String, _ language: String, quantity: Int = 1) -> CopyWithCard {
        let card = fxCatalogCards.first { $0.id == cardId && $0.language == language }!
        return CopyWithCard(copy: fxCopy(cardId, language, quantity: quantity), card: card, set: card.setId == "SV2a" ? setJP : set151)
    }

    func testSaveCopyStampsCreatedAndUpdatedAtAndEditsBumpOnlyUpdatedAt() {
        let created = fxCopy("sv03.5-006", "de").forSave(now: fxClockStart)
        XCTAssertEqual(created.createdAt, fxClockStart)
        XCTAssertEqual(created.updatedAt, fxClockStart)

        var stored = created
        stored.id = 7
        stored.quantity = 3
        let edited = stored.forSave(now: fxClockStart.plus(seconds: 60))
        XCTAssertEqual(edited.quantity, 3)
        XCTAssertEqual(edited.createdAt, created.createdAt)
        XCTAssertEqual(edited.updatedAt, fxClockStart.plus(seconds: 60))
        XCTAssertEqual(edited.uuid, created.uuid)
    }

    func testSaveCopyKeepsACopyEitherRawOrGraded() {
        var copy = fxCopy("sv03.5-006", "en")
        copy.grader = .psa
        copy.grade = " 9 "
        copy.condition = .lightlyPlayed
        copy.quantity = 0
        let graded = copy.normalized()
        XCTAssertNil(graded.condition)
        XCTAssertEqual(graded.grade, "9")
        XCTAssertEqual(graded.quantity, 1)

        var back = graded
        back.grader = nil
        back.condition = .nearMint
        let raw = back.normalized()
        XCTAssertNil(raw.grade)
        XCTAssertEqual(raw.condition, .nearMint)

        var currencyOnly = fxCopy("sv03.5-006")
        currencyOnly.purchaseCurrency = "EUR"
        XCTAssertNil(currencyOnly.normalized().purchaseCurrency)
    }

    func testNewCollectionsAreTrimmedAndABlankDescriptionIsNone() {
        let wishlist = CollectionEntity.newCustom(name: " Wishlist ", description: "  ", now: fxClockStart)
        XCTAssertEqual(wishlist.name, "Wishlist")
        XCTAssertNil(wishlist.description)
        XCTAssertEqual(wishlist.kind, .custom)
        XCTAssertTrue(wishlist.isDeletable)
        let renamed = wishlist.updated(name: "Binder ", description: " Doubles ", coverCopyUuid: "c", now: fxClockStart.plus(seconds: 5))
        XCTAssertEqual([renamed.name, renamed.description, renamed.coverCopyUuid], ["Binder", "Doubles", "c"])
        XCTAssertEqual(renamed.updatedAt, fxClockStart.plus(seconds: 5))
        XCTAssertFalse(CollectionEntity(name: "All", kind: .all, updatedAt: .epoch).isDeletable)
    }

    func testSetCompletionWithoutFilterCoversEveryOwnedLanguageJpSetsSeparate() {
        let copies = [item("sv03.5-006", "en"), item("sv03.5-006", "de"), item("sv03.5-025", "de"), item("SV2a-006", "ja")]
        let all = CollectionRules.setCompletion(copies, languages: nil)
        XCTAssertEqual(all.map(\.setId), ["sv03.5", "SV2a"])
        XCTAssertEqual(all.map(\.ownedNumbers), [2, 1])
        XCTAssertEqual(all.first?.printedTotal, 165)

        let english = CollectionRules.setCompletion(copies, languages: ["en"])
        XCTAssertEqual(english.map(\.setId), ["sv03.5"])
        XCTAssertEqual(english.map(\.ownedNumbers), [1])
        XCTAssertEqual(CollectionRules.ownedLanguages(copies.map(\.copy)), ["de", "en", "ja"])
        XCTAssertEqual(all.first?.copies, 3)
    }

    func testSetDetailShowsEverySlotAndCountsOwnedNumbersInTheFilter() {
        let copies = [item("sv03.5-006", "de"), item("sv03.5-180", "en")] // 180 is a secret rare above the printed total
        let cards = fxCatalogCards.filter { $0.setId == "sv03.5" }
        let all = SetDetail(set: set151, catalogCards: cards, copies: copies, languages: nil)
        XCTAssertEqual(all.slots.count, 166)
        XCTAssertEqual(all.ownedNumbers, 2)
        XCTAssertEqual(all.languages, ["de", "en"])
        XCTAssertEqual(all.slots.last?.localId, "180")
        XCTAssertEqual(SetDetail(set: set151, catalogCards: cards, copies: copies, languages: ["en"]).ownedNumbers, 1)
    }

    func testCardDetailPicksTheRequestedPrintAndFallsBack() {
        let prints = fxCatalogCards.filter { $0.id == "sv03.5-006" }
        let copies = [item("sv03.5-006", "de"), item("sv03.5-006", "en", quantity: 2)]
        XCTAssertEqual(CollectionRules.cardDetailPrint(language: "de", prints: prints, copies: copies)?.language, "de")
        // A language the catalog lacks falls back to a print it has.
        XCTAssertEqual(CollectionRules.cardDetailPrint(language: "fr", prints: prints, copies: copies)?.language, "en")
        XCTAssertEqual(CollectionRules.cardDetailPrint(language: "de", prints: [], copies: copies)?.language, "de")
        XCTAssertNil(CollectionRules.cardDetailPrint(language: "en", prints: [], copies: []))
    }

    func testNewestFirstOrdersByCreatedAtThenRowId() {
        var a = fxCopy("a", createdAt: fxClockStart)
        a.id = 1
        var b = fxCopy("b", createdAt: fxClockStart)
        b.id = 2
        let c = fxCopy("c", createdAt: fxClockStart.plus(seconds: 1))
        XCTAssertEqual([a, b, c].sorted(by: CollectionRules.newestFirst).map(\.cardId), ["c", "b", "a"])
    }

    /// #134: a wanted card is no copy, so it counts nowhere; a copy of that print later marks it found.
    func testWishlistCountsOnlyStillWantedPrintsAndFindsAnAddedCopy() {
        let pika = CardKey(id: "sv03.5-025", language: "de")
        let charmander = CardKey(id: "sv03.5-006", language: "en")
        var wanted: [WantedCardEntity] = []
        for (i, print) in [pika, pika, charmander].enumerated() where WishlistRules.shouldInsert(print, into: wanted) {
            wanted.append(WantedCardEntity(id: Int64(i + 1), cardId: print.id, cardLanguage: print.language, createdAt: fxClockStart.plus(seconds: Int64(i))))
        }
        XCTAssertEqual(wanted.count, 2) // once per print
        XCTAssertEqual(WishlistRules.openCount(wanted, ownedPrints: []), 2)
        XCTAssertTrue(CollectionRules.setCompletion([], languages: nil).isEmpty)

        let owned: Set<CardKey> = [charmander]
        XCTAssertEqual(WishlistRules.openCount(wanted, ownedPrints: owned), 1)
        XCTAssertTrue(WishlistRules.isOpenWish(pika, wanted: wanted, ownedPrints: owned))
        XCTAssertFalse(WishlistRules.isOpenWish(charmander, wanted: wanted, ownedPrints: owned))
        XCTAssertFalse(WishlistRules.isOpenWish(CardKey(id: "sv03.5-025", language: "en"), wanted: wanted, ownedPrints: owned))

        let rows = wanted.map { w in
            WantedWithCard(wanted: w, card: fxCatalogCards.first { $0.key == w.cardKey }!, set: set151, owned: owned.contains(w.cardKey) ? 1 : 0)
        }
        let list = WishlistRules.ordered(rows)
        // Still wanted first, then found; the newer Charmander entry is found and goes last.
        XCTAssertEqual(list.map(\.card.id), ["sv03.5-025", "sv03.5-006"])
        XCTAssertEqual(list.map(\.found), [false, true])
    }

    func testWishlistOrderIsNewestFirstWithinEachPart() {
        let rows = (1...3).map { i in
            WantedWithCard(
                wanted: WantedCardEntity(id: Int64(i), cardId: "c-\(i)", cardLanguage: "en", createdAt: fxClockStart.plus(seconds: Int64(i == 3 ? 1 : i))),
                card: fxCard("c-\(i)", "s", "\(i)", "en"), set: set151, owned: 0
            )
        }
        XCTAssertEqual(WishlistRules.ordered(rows).map(\.card.id), ["c-2", "c-3", "c-1"])
    }

    /// Scanning into a chosen collection (#139): a deleted target or one that isn't custom means All Cards only.
    func testScanTargetResolvesOnlyExistingCustomCollections() {
        let binder = CollectionEntity(id: 1, name: "Binder", kind: .custom, updatedAt: .epoch)
        let setCollection = CollectionEntity(id: 2, name: "151", kind: .set, setId: "sv03.5", updatedAt: .epoch)
        let byUuid = [binder.uuid: binder, setCollection.uuid: setCollection]
        XCTAssertEqual(ScanTarget.resolve(binder.uuid) { byUuid[$0] }, binder)
        XCTAssertNil(ScanTarget.resolve(setCollection.uuid) { byUuid[$0] })
        XCTAssertNil(ScanTarget.resolve("gone") { byUuid[$0] })
        XCTAssertNil(ScanTarget.resolve(nil) { byUuid[$0] })

        XCTAssertEqual(ScanTarget.settingFor(binder), binder.uuid)
        XCTAssertNil(ScanTarget.settingFor(setCollection))
        XCTAssertNil(ScanTarget.settingFor(nil))
        XCTAssertTrue(ScanTarget.shouldClear(uuid: "gone", resolved: nil))
        XCTAssertFalse(ScanTarget.shouldClear(uuid: nil, resolved: nil))
        XCTAssertFalse(ScanTarget.shouldClear(uuid: binder.uuid, resolved: binder))
    }

    func testAStaleClearDoesNotDropANewerChoice() {
        let settings = FxMemorySettings()
        settings.set(SettingsKeys.scanTargetCollection, "trade")
        settings.clearScanTarget(uuid: "binder") // a stale clear must not drop a newer choice
        XCTAssertEqual(settings.value(SettingsKeys.scanTargetCollection), "trade")
        settings.clearScanTarget(uuid: "trade")
        XCTAssertNil(settings.value(SettingsKeys.scanTargetCollection))
    }
}

/// An in-memory `SettingsStore`, also checking that the contract is implementable as declared.
final class FxMemorySettings: SettingsStore, @unchecked Sendable {
    private var values: [String: Any] = [:]
    private let lock = NSLock()

    func value<V>(_ key: SettingsKey<V>) -> V {
        lock.lock()
        defer { lock.unlock() }
        return values[key.name] as? V ?? key.defaultValue
    }

    func set<V>(_ key: SettingsKey<V>, _ value: V) {
        lock.lock()
        values[key.name] = value
        lock.unlock()
    }

    func reset<V>(_ key: SettingsKey<V>) {
        lock.lock()
        values[key.name] = nil
        lock.unlock()
    }

    func observe<V>(_ key: SettingsKey<V>) -> AsyncStream<V> {
        let current = value(key)
        return AsyncStream { continuation in
            continuation.yield(current)
            continuation.finish()
        }
    }
}
