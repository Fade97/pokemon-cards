// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import os

/// The alert notifications waiting for `UNUserNotificationCenter` (FoilarkCore `PendingAlertNotificationStore`), in a
/// small JSON file next to the database. iOS only (review d5a): Android posts and forgets. A file and not a table, so
/// the database stays Room's schema; the check writes it before it disarms the alert, so the order alone is safe.
final class FilePendingAlertNotifications: PendingAlertNotificationStore, @unchecked Sendable {
    static let fileName = "price_alert_outbox.json"

    private let url: URL
    private let lock = NSLock()
    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "PriceAlerts")

    init(url: URL) { self.url = url }

    /// The file in Application Support, beside `cardindex.db`.
    static func makeDefault() -> FilePendingAlertNotifications {
        let dir = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return FilePendingAlertNotifications(url: dir.appendingPathComponent(fileName))
    }

    func pending() async throws -> [PriceAlertHit] { try lock.withLock { try read() } }

    func add(_ hits: [PriceAlertHit]) async throws {
        guard !hits.isEmpty else { return }
        try lock.withLock {
            let current = try read()
            let fresh = Set(hits.map(\.alert.uuid))
            try write(current.filter { !fresh.contains($0.alert.uuid) } + hits)
        }
    }

    func remove(uuids: Set<String>) async throws {
        guard !uuids.isEmpty else { return }
        try lock.withLock {
            let current = try read()
            let left = current.filter { !uuids.contains($0.alert.uuid) }
            if left.count != current.count { try write(left) }
        }
    }

    // MARK: File

    private struct Stored: Codable {
        var alert: PriceAlertEntity
        var priceMinor: Int64
        var priceCurrency: String
    }

    private func read() throws -> [PriceAlertHit] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        do {
            return try JSONDecoder().decode([Stored].self, from: data).map {
                PriceAlertHit(alert: PriceAlert($0.alert), price: MarketPrice(amountMinor: $0.priceMinor, currency: $0.priceCurrency))
            }
        } catch {
            // A damaged file must not block the next checks; what it held is lost, as on Android.
            Self.log.error("Dropping an unreadable alert outbox: \(String(describing: error), privacy: .public)")
            return []
        }
    }

    private func write(_ hits: [PriceAlertHit]) throws {
        if hits.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let stored = hits.map { Stored(alert: $0.alert.entity, priceMinor: $0.price.amountMinor, priceCurrency: $0.price.currency) }
        try JSONEncoder().encode(stored).write(to: url, options: [.atomic])
    }
}
