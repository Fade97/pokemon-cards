// SPDX-License-Identifier: GPL-3.0-or-later
import CryptoKit
import Foundation

/// The disk cache of TCGdex card images: what Coil's `DiskCache` does on Android (`CardIndexApplication.newImageLoader`,
/// `cacheDir/card_images`, 250 MB). The bytes stay as the CDN sent them (WebP), so a collection browsed once stays
/// visible offline whatever the CDN's cache headers say (ADR 0009).
///
/// Least recently used goes first: a read counts as use and moves the file's modification date, which is also how the
/// order survives a restart. The index is read from the directory once; the directory lives in `Caches/`, so iOS may
/// empty it any time, which a read that finds its file gone treats as a plain miss.
actor DiskImageCache {
    /// Coil's setting in `CardIndexApplication`: a full EN set at low quality is ~5 MB, 250 MB holds dozens of sets.
    static let defaultMaxBytes = 250 * 1024 * 1024
    private static let fileExtension = "img"

    private struct Entry {
        var size: Int
        var lastUsed: Date
    }

    let directory: URL
    let maxBytes: Int
    private let clock: @Sendable () -> Date
    private var index: [String: Entry]?
    private var total = 0

    init(directory: URL, maxBytes: Int = DiskImageCache.defaultMaxBytes, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.maxBytes = maxBytes
        self.clock = clock
    }

    /// `Caches/card_images`.
    static func defaultDirectory(fileManager: FileManager = .default) -> URL {
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fileManager.temporaryDirectory
        return caches.appendingPathComponent("card_images", isDirectory: true)
    }

    /// The cached bytes of `key` (the image URL), or nil. A hit makes the entry the most recently used.
    func data(forKey key: String) -> Data? {
        loadIndexIfNeeded()
        let name = Self.fileName(for: key)
        guard index?[name] != nil else { return nil }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else {
            // The system emptied the cache directory (or the file is unreadable): forget the entry.
            forget(name)
            return nil
        }
        let now = clock()
        index?[name]?.lastUsed = now
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: directory.appendingPathComponent(name).path)
        return data
    }

    func contains(key: String) -> Bool {
        loadIndexIfNeeded()
        return index?[Self.fileName(for: key)] != nil
    }

    /// Stores `data` under `key` and evicts the least recently used entries until the cache is within its limit.
    /// An entry larger than the whole cache is not stored (Coil does the same).
    func store(_ data: Data, forKey key: String) {
        loadIndexIfNeeded()
        guard data.count <= maxBytes else { return }
        let name = Self.fileName(for: key)
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        } catch {
            return // A full disk or a missing directory only costs the next download.
        }
        let now = clock()
        try? fileManager.setAttributes([.modificationDate: now], ofItemAtPath: directory.appendingPathComponent(name).path)
        if let old = index?[name] { total -= old.size }
        index?[name] = Entry(size: data.count, lastUsed: now)
        total += data.count
        trim(keeping: name)
    }

    func remove(key: String) {
        loadIndexIfNeeded()
        let name = Self.fileName(for: key)
        guard index?[name] != nil else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        forget(name)
    }

    func removeAll() {
        loadIndexIfNeeded()
        let names = index.map { Array($0.keys) } ?? []
        for name in names { try? FileManager.default.removeItem(at: directory.appendingPathComponent(name)) }
        index = [:]
        total = 0
    }

    /// Bytes on disk, for tests and a future "clear image cache" row.
    var sizeInBytes: Int {
        loadIndexIfNeeded()
        return total
    }

    var entryCount: Int {
        loadIndexIfNeeded()
        return index?.count ?? 0
    }

    // MARK: Internals

    private func forget(_ name: String) {
        if let entry = index?.removeValue(forKey: name) { total -= entry.size }
    }

    /// Evicts oldest first until the cache fits. `keeping` (the entry just written) goes last, so a write never
    /// evicts itself while older entries remain.
    private func trim(keeping: String) {
        guard total > maxBytes, let entries = index else { return }
        let order = entries
            .filter { $0.key != keeping }
            .sorted { ($0.value.lastUsed, $0.key) < ($1.value.lastUsed, $1.key) }
        for (name, _) in order where total > maxBytes {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            forget(name)
        }
    }

    private func loadIndexIfNeeded() {
        guard index == nil else { return }
        var found: [String: Entry] = [:]
        var sum = 0
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        for url in urls where url.pathExtension == Self.fileExtension {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let size = values.fileSize else { continue }
            found[url.lastPathComponent] = Entry(size: size, lastUsed: values.contentModificationDate ?? .distantPast)
            sum += size
        }
        index = found
        total = sum
        trim(keeping: "")
    }

    /// `<sha256 of the key>.img`: one flat directory, safe file names whatever the URL looks like.
    static func fileName(for key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8))
        return digest.map { String(format: "%02x", $0) }.joined() + "." + fileExtension
    }
}
