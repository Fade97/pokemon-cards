// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The user's own photos of their copies, one JPEG per copy named by the copy's uuid in app-private storage (Android
/// `ScanImageStore`). They stand in for the CDN image (ADR 0009), e.g. for JP cards TCGdex has no image of. Keyed by
/// uuid rather than a DB column so the scan flow can store a photo without a schema change. The photos are in no
/// backup: neither the JSON/CSV export nor the iCloud/iTunes backup include them (the directory is excluded).
actor ScanImageStore {
    let directory: URL
    private var uuids: Set<String>?
    private var observers: [UUID: AsyncStream<Set<String>>.Continuation] = [:]

    init(directory: URL) {
        self.directory = directory
    }

    /// `Application Support/scans`: not `Caches`, the system must not empty it.
    static func defaultDirectory(fileManager: FileManager = .default) -> URL {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fileManager.temporaryDirectory
        return support.appendingPathComponent("scans", isDirectory: true)
    }

    nonisolated func fileURL(copyUuid: String) -> URL {
        directory.appendingPathComponent("\(copyUuid).jpg")
    }

    /// Uuids of the copies that have a photo, then every change; lets lists pick images without touching the disk per
    /// row (`copiesWithPhoto`). The first value is the directory's content at subscription time.
    nonisolated func copiesWithPhoto() -> AsyncStream<Set<String>> {
        AsyncStream { continuation in
            let id = UUID()
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                Task { await self.unsubscribe(id) }
            }
            Task { await self.subscribe(id, continuation) }
        }
    }

    func uuidsWithPhoto() -> Set<String> { loaded() }

    func data(copyUuid: String) -> Data? {
        guard loaded().contains(copyUuid) else { return nil }
        return try? Data(contentsOf: fileURL(copyUuid: copyUuid))
    }

    /// Stores `jpeg` as the photo of `copyUuid`, replacing an older one. Written to a temp file first, so a reader
    /// never sees half a photo.
    func save(copyUuid: String, jpeg: Data) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        excludeFromBackup()
        // `.atomic` writes a temp file next to the target and renames it over: Android's `.jpg.tmp` + `renameTo`.
        try jpeg.write(to: fileURL(copyUuid: copyUuid), options: .atomic)
        publish(loaded().union([copyUuid]))
    }

    func delete(copyUuid: String) throws {
        let target = fileURL(copyUuid: copyUuid)
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        publish(loaded().subtracting([copyUuid]))
    }

    // MARK: Internals

    private func loaded() -> Set<String> {
        if let uuids { return uuids }
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let found = Set(urls.filter { $0.pathExtension == "jpg" }.map { $0.deletingPathExtension().lastPathComponent })
        uuids = found
        return found
    }

    private func publish(_ value: Set<String>) {
        uuids = value
        for continuation in observers.values { continuation.yield(value) }
    }

    private func subscribe(_ id: UUID, _ continuation: AsyncStream<Set<String>>.Continuation) {
        observers[id] = continuation
        continuation.yield(loaded())
    }

    private func unsubscribe(_ id: UUID) { observers[id] = nil }

    private func excludeFromBackup() {
        #if canImport(Darwin)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        #endif
    }
}
