// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Which photo bytes a memory entry was decoded from. Replacing a copy's photo bumps its version, so the old decoded
/// image is no longer found; `NSCache` drops it when it needs the space.
final class PhotoVersions: @unchecked Sendable {
    private let lock = NSLock()
    private var versions: [String: Int] = [:]

    func version(of copyUuid: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return versions[copyUuid] ?? 0
    }

    func bump(_ copyUuid: String) {
        lock.lock()
        defer { lock.unlock() }
        versions[copyUuid, default: 0] += 1
    }
}
