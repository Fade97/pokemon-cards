// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// What the Scan screen says while no language is installed yet but the user chose some: right after the first-run
/// picker the packs are still downloading, or waiting for Wi-Fi (#137), and "no language is installed" would read as an
/// error. Port of `ui/scan/PackWait.kt`.
enum PackWait: Equatable, Sendable {
    /// `done` of `total` bytes; `total` is 0 before the first file starts.
    case downloading(done: Int64, total: Int64)
    case installing
    /// No sync is running: the download waits for a network (`wifiOnly`: an unmetered one).
    case waiting(wifiOnly: Bool)

    /// Nil when nothing is on its way (`pending` is empty) or the last sync failed for good: then the screen keeps its
    /// "choose languages" message, and the languages screen shows the failure. A sync that stopped on the network (its
    /// languages marked failed until the retry) is waiting again.
    static func of(pending: Set<String>, sync: PackSyncState, mobileData: Bool) -> PackWait? {
        if pending.isEmpty { return nil }
        if !sync.running { return sync.failed ? nil : .waiting(wifiOnly: !mobileData) }
        let progress = pending.sorted().compactMap { sync.progress[$0] }.filter {
            if case .failed = $0 { return false }
            return true
        }
        var done: Int64 = 0
        var total: Int64 = 0
        var downloads = 0
        for case let .downloading(d, t) in progress {
            done += d
            total += t
            downloads += 1
        }
        if downloads > 0 { return .downloading(done: done, total: total) }
        if !progress.isEmpty { return .installing }
        return .downloading(done: 0, total: 0)
    }
}
