// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

// What the Settings screen asks of the rest of the app. Android reaches `container.backup`, `container.prices`,
// `container.priceAlerts` and `container.contributions` directly; here each is a small protocol, so the view model and
// its tests never see GRDB or the network. The concrete types below sit on the FoilarkCore contracts.

// MARK: Backup

/// A backup written and waiting for the user to pick where it goes (`fileExporter`).
struct BackupExport: Sendable, Equatable {
    let type: BackupFileType
    let fileName: String
    let contents: Data
    /// Copies in the file, for "Saved 12 copies." (Android `copyDao.all().size`).
    let copies: Int
}

/// Free JSON and CSV backup (#13, ADR 0006): android `BackupRepository.export` / `import`.
protocol BackupService: Sendable {
    /// The whole collection as a JSON or CSV file, named for `date`.
    func export(_ type: BackupFileType, on date: Date) async throws -> BackupExport
    /// Reads a JSON or CSV backup (told apart by content) and merges it in. Throws `BackupFormatError` for a file that
    /// is not a backup, from a newer app, or damaged; nothing is changed then.
    func importBackup(_ contents: Data) async throws -> ImportResult
}

/// The file names of an export: `cardindex-backup-2026-12-13.json`, as Android writes them (`LocalDate.now()`).
enum BackupFileNames {
    static let prefix = "cardindex-backup"

    static func fileExtension(_ type: BackupFileType) -> String {
        switch type {
        case .json: "json"
        case .csv: "csv"
        }
    }

    /// `yyyy-MM-dd` in `calendar`'s time zone (Java `LocalDate.toString`).
    static func stamp(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func fileName(_ type: BackupFileType, on date: Date, calendar: Calendar = .current) -> String {
        "\(prefix)-\(stamp(date, calendar: calendar)).\(fileExtension(type))"
    }
}

/// `BackupService` over a `CollectionStore`: the snapshot, the planner and the transaction live in FoilarkCore and the
/// store; this only strings them together as `BackupRepository` does.
struct CollectionStoreBackupService: BackupService {
    let store: any CollectionStore
    var now: @Sendable () -> Instant = { Instant.now() }
    /// Runs after an import that added price alerts, so their daily check gets scheduled (`onAlertsImported`).
    var onAlertsImported: @Sendable () async -> Void = {}

    func export(_ type: BackupFileType, on date: Date) async throws -> BackupExport {
        let data = try await store.backupSnapshot()
        let text = BackupFile.export(data, type: type, exportedAt: now())
        return BackupExport(
            type: type,
            fileName: BackupFileNames.fileName(type, on: date),
            contents: Data(text.utf8),
            copies: data.copies.count
        )
    }

    func importBackup(_ contents: Data) async throws -> ImportResult {
        let text = try BackupFile.text(contents)
        let parsed = try BackupFile.parse(text, now: now())
        // Read, plan and write in one transaction (review d5a): an edit between reading the state and applying the plan
        // can't be overwritten by a plan made from older rows.
        let plan = try await store.importBackup(
            parsed.data, collectionNamesByCopy: parsed.collectionNamesByCopy, now: now()
        )
        if plan.schedulesAlertCheck { await onAlertsImported() }
        return plan.result
    }
}

/// Reads the file the user picked. A file over `BackupFile.maxImportBytes` is refused before it is read into memory
/// (#127).
enum BackupFileReader {
    static func read(_ url: URL, maxBytes: Int = BackupFile.maxImportBytes) throws -> Data {
        // Files outside the app's sandbox need the scope the picker granted; a plain URL answers false and still works.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes {
            throw BackupFormatError("File is larger than \(maxBytes / (1024 * 1024)) MB")
        }
        return try Data(contentsOf: url)
    }
}

// MARK: Prices

/// "Update prices now": fetches the prices of every owned card, ignoring the cache age.
protocol PriceRefresher: Sendable {
    func refreshAllOwned() async -> RefreshResult
}

struct PriceRepositoryRefresher: PriceRefresher {
    let prices: any PriceRepository
    let store: any CollectionStore

    func refreshAllOwned() async -> RefreshResult {
        var ids = Set<String>()
        for await copies in store.observeAllCopies() {
            ids = Set(copies.map { $0.card.id })
            break
        }
        return await prices.refresh(cardIds: ids, force: true)
    }
}

// MARK: Price alerts

/// A price alert in the Settings list, with the card it watches ("025 Pikachu").
struct AlertListItem: Equatable, Sendable {
    let alert: PriceAlert
    let title: String
}

/// The Pro alerts list of Settings (#76): every alert, oldest first, and delete.
protocol SettingsAlertsSource: Sendable {
    func observeAlerts() -> AsyncStream<[AlertListItem]>
    func deleteAlert(uuid: String) async throws
}

/// `SettingsAlertsSource` over the alert store and the catalog.
struct StoreAlertsSource: SettingsAlertsSource {
    let alerts: any PriceAlertStore
    let store: any CollectionStore

    func observeAlerts() -> AsyncStream<[AlertListItem]> {
        let (stream, continuation) = AsyncStream<[AlertListItem]>.makeStream()
        let alerts = alerts
        let store = store
        let task = Task {
            for await list in alerts.observeAll() {
                var items: [AlertListItem] = []
                var prints: [String: [CardEntity]] = [:]
                for alert in list {
                    if prints[alert.cardId] == nil {
                        var found: [CardEntity] = []
                        for await cards in store.observePrints(cardId: alert.cardId) {
                            found = cards
                            break
                        }
                        prints[alert.cardId] = found
                    }
                    let cards = prints[alert.cardId] ?? []
                    let card = cards.first { $0.language == alert.cardLanguage } ?? cards.first
                    items.append(AlertListItem(alert: alert, title: card.map { "\($0.localId) \($0.name)" } ?? alert.cardId))
                }
                continuation.yield(items)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    func deleteAlert(uuid: String) async throws {
        try await alerts.delete(uuid: uuid)
    }
}
