// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Which photo bytes a memory entry was decoded from. Replacing a copy's photo bumps its version, so the old decoded
/// image is no longer found; `NSCache` drops it when it needs the space. Views showing the photo observe the version
/// (`observe`), so a replaced photo is loaded again although the view's source did not change (review d5a).
final class PhotoVersions: @unchecked Sendable {
    private let lock = NSLock()
    private var versions: [String: Int] = [:]
    private var observers: [UUID: (copyUuid: String, continuation: AsyncStream<Int>.Continuation)] = [:]

    func version(of copyUuid: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return versions[copyUuid] ?? 0
    }

    func bump(_ copyUuid: String) {
        lock.lock()
        let next = (versions[copyUuid] ?? 0) + 1
        versions[copyUuid] = next
        let targets = observers.values.filter { $0.copyUuid == copyUuid }.map(\.continuation)
        lock.unlock()
        for continuation in targets { continuation.yield(next) }
    }

    /// The version of one copy's photo now and after every change, until the consumer stops.
    func observe(_ copyUuid: String) -> AsyncStream<Int> {
        let (stream, continuation) = AsyncStream<Int>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        lock.lock()
        observers[id] = (copyUuid, continuation)
        let current = versions[copyUuid] ?? 0
        lock.unlock()
        continuation.yield(current)
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            self.lock.lock()
            self.observers[id] = nil
            self.lock.unlock()
        }
        return stream
    }
}
