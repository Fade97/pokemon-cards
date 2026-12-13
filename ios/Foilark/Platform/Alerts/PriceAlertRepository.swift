// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

enum PriceAlertError: Error, Hashable {
    /// `PriceAlertRepository.create` needs a threshold above zero (Kotlin `require`).
    case thresholdNotPositive
}

/// What the screens do with alerts: list, create, delete. Keeps the daily check scheduled exactly while alerts exist;
/// `schedule` and `unschedule` are the background-task calls, passed in so this class stays free of the system.
/// Port of android `PriceAlertRepository`.
final class PriceAlertRepository: Sendable {
    private let store: any PriceAlertStore
    private let schedule: @Sendable () async -> Void
    private let unschedule: @Sendable () async -> Void
    private let onFirstAlert: @Sendable () async -> Void
    private let clock: @Sendable () -> Instant
    private let newUuid: @Sendable () -> String

    /// - Parameter onFirstAlert: runs after the user's first alert is saved: the moment to ask for the notification
    ///   permission, and not before.
    init(
        store: any PriceAlertStore,
        schedule: @escaping @Sendable () async -> Void,
        unschedule: @escaping @Sendable () async -> Void,
        onFirstAlert: @escaping @Sendable () async -> Void = {},
        clock: @escaping @Sendable () -> Instant = { Instant.now() },
        newUuid: @escaping @Sendable () -> String = { newUUID() }
    ) {
        self.store = store
        self.schedule = schedule
        self.unschedule = unschedule
        self.onFirstAlert = onFirstAlert
        self.clock = clock
        self.newUuid = newUuid
    }

    func observeAll() -> AsyncStream<[PriceAlert]> { store.observeAll() }

    func observeCard(cardId: String) -> AsyncStream<[PriceAlert]> {
        let store = store
        return AsyncStream { continuation in
            let task = Task {
                for await alerts in store.observeAll() { continuation.yield(alerts.filter { $0.cardId == cardId }) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Adds an armed alert; true when it is the user's first one (the moment `onFirstAlert` asked for notifications).
    @discardableResult
    func create(
        cardId: String, cardLanguage: String, source: PriceSource, variant: PriceVariant, direction: AlertDirection,
        thresholdMinor: Int64, currency: String
    ) async throws -> Bool {
        guard let alert = PriceAlert.new(
            cardId: cardId, cardLanguage: cardLanguage, source: source, variant: variant, direction: direction,
            thresholdMinor: thresholdMinor, currency: currency, now: clock(), uuid: newUuid()
        ) else { throw PriceAlertError.thresholdNotPositive }
        let first = try await store.count() == 0
        try await store.save(alert)
        await schedule()
        if first { await onFirstAlert() }
        return first
    }

    func delete(uuid: String) async throws {
        try await store.delete(uuid: uuid)
        if try await store.count() == 0 { await unschedule() }
    }

    /// Whether an alert may still fire: after a restore, the reason to ask for the notification permission.
    func hasArmedAlerts() async throws -> Bool { try await store.all().contains { $0.armed } }

    /// On app start: the check runs while alerts exist (also after a restore or an app update).
    func syncSchedule() async throws {
        if try await store.count() > 0 { await schedule() } else { await unschedule() }
    }
}

/// Current prices through the free price API (`POST /v1/prices`, batched by `GRDBPriceRepository`): android
/// `CachedCurrentPrices`. Forced, because the app may have cached a card's price in the evening, before the night's
/// import.
struct CachedCurrentPrices: Sendable {
    let prices: any PriceRepository
    let database: AppDatabase

    /// nil when the prices could not be fetched (offline, backend down): the check changes nothing then.
    func fetch(cardIds: Set<String>) async -> [PriceKey: MarketPrice]? {
        if case .failed = await prices.refresh(cardIds: cardIds, force: true) { return nil }
        guard let rows = try? await database.read({ try CatalogDao($0).allPrices() }) else { return nil }
        return MarketPrice.of(rows, cardIds: cardIds)
    }
}
