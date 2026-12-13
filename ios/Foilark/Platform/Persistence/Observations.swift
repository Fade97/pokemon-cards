// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

/*
 * Every Room `Flow` query of the DAOs as a stream, under its Kotlin name: the current value first, then one after every
 * commit that touches its tables (`AppDatabase.observe`, a GRDB `ValueObservation`). Stores and features use these
 * or compose their own `observe { db in … }` over several DAOs (one consistent snapshot per value).
 */
extension AppDatabase {
    // MARK: CatalogDao

    func observePrices(cardId: String) -> AsyncStream<[CachedPriceEntity]> {
        observe { try CatalogDao($0).prices(cardId) }
    }

    func observeAllPrices() -> AsyncStream<[CachedPriceEntity]> {
        observe { try CatalogDao($0).allPrices() }
    }

    func observeSet(_ setId: String) -> AsyncStream<CardSetEntity?> {
        observe { try CatalogDao($0).set(setId) }
    }

    func observeCardsInSet(_ setId: String) -> AsyncStream<[CardEntity]> {
        observe { try CatalogDao($0).cardsInSet(setId) }
    }

    func observeCardPrints(_ cardId: String) -> AsyncStream<[CardEntity]> {
        observe { try CatalogDao($0).cardPrints(cardId) }
    }

    /// Kotlin `CardSearch.observe` over `searchByName` / `searchByNameOrNumber` / `searchByNameAndNumber`. The set-name
    /// check (#220) is read once, as Kotlin does, then the chosen query is observed.
    func observeSearch(_ terms: SearchTerms, languages: [String], limit: Int = CatalogSearch.pageSize, query: String? = nil)
        -> AsyncStream<SearchPage>
    {
        let writer = self.writer
        return AsyncStream { continuation in
            let task = Task {
                let resolved = (try? await writer.read { try CatalogSearch.resolve(terms, languages: languages, query: query, in: $0) }) ?? terms
                for await page in self.observe({ try CatalogSearch.page(resolved, languages: languages, limit: limit, in: $0) }) {
                    continuation.yield(page)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// `observeSearch` that hands a failing read (the set-name check or a page) to the consumer (review d5a).
    func observeSearchThrowing(_ terms: SearchTerms, languages: [String], limit: Int = CatalogSearch.pageSize, query: String? = nil)
        -> AsyncThrowingStream<SearchPage, Error>
    {
        let writer = self.writer
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let resolved = try await writer.read { try CatalogSearch.resolve(terms, languages: languages, query: query, in: $0) }
                    let pages = self.observeThrowing { try CatalogSearch.page(resolved, languages: languages, limit: limit, in: $0) }
                    for try await page in pages { continuation.yield(page) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: CopyDao

    func observeCardCount() -> AsyncStream<Int> {
        observe { try CopyDao($0).cardCount() }
    }

    func observeAllCopies() -> AsyncStream<[CopyWithCard]> {
        observe { try CopyDao($0).allCopies() }
    }

    func observeSetCompletion(languages: [String]) -> AsyncStream<[SetCompletion]> {
        observe { try CopyDao($0).setCompletion(languages) }
    }

    func observeOwnedLanguages() -> AsyncStream<[String]> {
        observe { try CopyDao($0).ownedLanguages() }
    }

    func observeCopiesOfCard(_ cardId: String) -> AsyncStream<[CopyWithCard]> {
        observe { try CopyDao($0).copiesOfCard(cardId) }
    }

    func observeCopiesInSet(_ setId: String) -> AsyncStream<[CopyWithCard]> {
        observe { try CopyDao($0).copiesInSet(setId) }
    }

    // MARK: CollectionDao

    func observeCollection(id: Int64) -> AsyncStream<CollectionEntity?> {
        observe { try CollectionDao($0).collection(id) }
    }

    func observeCollection(uuid: String) -> AsyncStream<CollectionEntity?> {
        observe { try CollectionDao($0).collection(uuid: uuid) }
    }

    func observeCollectionIdsOf(copyId: Int64) -> AsyncStream<[Int64]> {
        observe { try CollectionDao($0).collectionIdsOf(copyId) }
    }

    func observeMemberships() -> AsyncStream<[CopyMembership]> {
        observe { try CollectionDao($0).memberships() }
    }

    func observeCustomCollections() -> AsyncStream<[CollectionSummary]> {
        observe { try CollectionDao($0).customCollections() }
    }

    func observeAllMemberships() -> AsyncStream<[CollectionCopyCrossRef]> {
        observe { try CollectionDao($0).allMemberships() }
    }

    func observeCopiesInCollection(_ collectionId: Int64) -> AsyncStream<[CopyWithCard]> {
        observe { try CollectionDao($0).copiesInCollection(collectionId) }
    }

    // MARK: ScanSessionDao

    func observeSession(_ sessionId: String) -> AsyncStream<[CopyWithCard]> {
        observe { try ScanSessionDao($0).session(sessionId) }
    }

    // MARK: ReviewDao

    func observeReviewItems() -> AsyncStream<[ReviewItemEntity]> {
        observe { try ReviewDao($0).items() }
    }

    func observeReviewCount() -> AsyncStream<Int> {
        observe { try ReviewDao($0).count() }
    }

    func observeReviewCandidates() -> AsyncStream<[ReviewCandidateWithCard]> {
        observe { try ReviewDao($0).candidatesWithCards() }
    }

    // MARK: WishlistDao

    func observeIsWanted(cardId: String, language: String) -> AsyncStream<Bool> {
        observe { try WishlistDao($0).isWanted(cardId: cardId, language: language) }
    }

    func observeWishlist() -> AsyncStream<[WantedWithCard]> {
        observe { try WishlistDao($0).wishlist() }
    }

    func observeWishlistOpenCount() -> AsyncStream<Int> {
        observe { try WishlistDao($0).openCount() }
    }

    // MARK: PriceAlertDao

    func observeAllAlerts() -> AsyncStream<[PriceAlertEntity]> {
        observe { try PriceAlertDao($0).all() }
    }

    // MARK: PriceHistoryDao

    func observePriceHistory(cardId: String, fromMonth: String) -> AsyncStream<[PriceHistoryEntity]> {
        observe { try PriceHistoryDao($0).history(cardId: cardId, fromMonth: fromMonth) }
    }

    func observeAllPriceHistory(fromMonth: String) -> AsyncStream<[PriceHistoryEntity]> {
        observe { try PriceHistoryDao($0).allHistory(fromMonth: fromMonth) }
    }

    // MARK: ContributionDao

    func observeContributions() -> AsyncStream<[ContributionItem]> {
        observe { try ContributionDao($0).all() }
    }
}
