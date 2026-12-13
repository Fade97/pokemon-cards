// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/*
 * The objects behind the container's `prices` and `contributions` slots. The screens cast a slot to the contract they
 * need (`prices as? any PriceRepository` / `PriceHistoryRepository` / `PriceAlertStore`,
 * `contributions as? any ContributionRecords`), so each slot holds one object that is all of them and hands every call to the repository that owns it.
 */

/// Prices, price history, alerts and Pro (Android `AppContainer.prices`, `priceHistory`, `priceAlerts`,
/// `entitlements`). As `PriceRepository` it is the cached current prices, as `PriceHistoryRepository` the Pro history
/// cache, and as `PriceAlertStore` the alerts, where a write also keeps the daily check's schedule in line
/// (`PriceAlertRepository.syncSchedule`).
final class PricesHub: PricesService, PriceRepository, PriceHistoryRepository, PriceAlertStore, Sendable {
    let prices: GRDBPriceRepository
    let history: GRDBPriceHistoryRepository
    let alerts: PriceAlerts
    let entitlements: any Entitlements
    private let alertStore: any PriceAlertStore

    init(
        prices: GRDBPriceRepository, history: GRDBPriceHistoryRepository, alerts: PriceAlerts, alertStore: any PriceAlertStore,
        entitlements: any Entitlements
    ) {
        self.prices = prices
        self.history = history
        self.alerts = alerts
        self.alertStore = alertStore
        self.entitlements = entitlements
    }

    // MARK: PriceRepository

    func observeAll() -> AsyncStream<[String: [CachedPriceEntity]]> { prices.observeAll() }
    func observe(cardId: String) -> AsyncStream<[CachedPriceEntity]> { prices.observe(cardId: cardId) }
    func cached(cardId: String) async throws -> [CachedPriceEntity] { try await prices.cached(cardId: cardId) }
    func refresh(cardIds: Set<String>, force: Bool) async -> RefreshResult { await prices.refresh(cardIds: cardIds, force: force) }

    // MARK: PriceHistoryRepository

    func today() -> LocalDate { history.today() }
    func observeCard(cardId: String, from: LocalDate) -> AsyncStream<[PriceHistoryEntity]> { history.observeCard(cardId: cardId, from: from) }
    func observeAll(from: LocalDate) -> AsyncStream<[String: [PriceHistoryEntity]]> { history.observeAll(from: from) }
    func refresh(cardIds: Set<String>, from: LocalDate) async -> HistoryRefresh { await history.refresh(cardIds: cardIds, from: from) }

    // MARK: PriceAlertStore

    func observeAll() -> AsyncStream<[PriceAlert]> { alertStore.observeAll() }
    func all() async throws -> [PriceAlert] { try await alertStore.all() }
    func count() async throws -> Int { try await alertStore.count() }

    func save(_ alert: PriceAlert) async throws {
        try await alertStore.save(alert)
        try await alerts.repository.syncSchedule()
    }

    func update(_ alerts: [PriceAlert]) async throws { try await alertStore.update(alerts) }

    func delete(uuid: String) async throws { try await alerts.repository.delete(uuid: uuid) }
}

/// Scan contributions (Android `AppContainer.contributions`): the queue (`ContributionRepository`) and the same queue
/// as the contribution screens' `ContributionRecords` and Review's `ReviewContributions`.
final class ContributionService: ContributionsService, ContributionRecords, ReviewContributions, Sendable {
    let repository: ContributionRepository

    init(repository: ContributionRepository) { self.repository = repository }

    func observe() -> AsyncStream<[ContributionEntry]> {
        let items = repository.observe()
        return AsyncStream { continuation in
            let task = Task {
                for await list in items { continuation.yield(list.map(Self.entry)) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func withdraw(id: Int64) async throws { try await repository.withdraw(id: id) }
    func withdrawAll() async throws { try await repository.withdrawAll() }
    func dropQueued() async throws { try await repository.dropQueued() }

    // MARK: ReviewContributions (Review's confirm, undo and "Not a card")

    var collectsNotCards: Bool { repository.collectsNotCards }

    func contribute(cardId: String, language: String, crop: Data, predicted: CardKey?) async throws -> Int64? {
        try await repository.contribute(cardId: cardId, language: language, crop: crop, predicted: predicted)
    }

    func contributeNotCard(crop: Data, predicted: CardKey?) async throws -> Int64? {
        try await repository.contributeNotCard(crop: crop, predicted: predicted)
    }

    static func entry(_ item: ContributionQueueItem) -> ContributionEntry {
        let record = item.contribution
        return ContributionEntry(
            id: record.id,
            kind: ContributionKind(rawValue: record.kind) ?? .card,
            cardId: record.cardId,
            language: record.language,
            cardName: item.cardName,
            localId: item.localId,
            createdAt: record.createdAt.date,
            uploaded: record.uploadedAt != nil,
            withdrawRequested: record.withdrawRequested
        )
    }
}
