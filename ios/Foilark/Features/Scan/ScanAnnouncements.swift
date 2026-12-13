// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// What VoiceOver says while scanning, without taking its focus off the camera controls. Android marks the camera
/// reading and the latest-scan row as polite live regions (`ScanScreen.kt`); SwiftUI has no live regions, so each
/// change of the tray is posted as an announcement instead: a card added, saved for review, a wanted or valuable card
/// found (said in words, so the reveal never depends on the halo or the haptic, #168), undo, a failed save.
enum ScanAnnouncements {
    /// The text for the step from `before` to `after`, or nil when nothing needs saying (the same tray, a changed finish).
    static func text(_ before: ScanTray, _ after: ScanTray, primary: PriceSource) -> String? {
        if after.decisions > before.decisions, let latest = after.latest {
            return decision(latest, primary: primary)
        }
        if let failed = after.failed, failed != before.failed {
            return ScanLabels.string("scan_save_failed", ScanLabels.cardTitle(failed))
        }
        if let removed = after.removed, removed != before.removed {
            return ScanLabels.string("scan_removed", ScanLabels.cardTitle(removed))
        }
        return nil
    }

    /// "Worth €20 or more. Added. 006/165 Charizard ex": the camera's line for this decision, then which card it was.
    static func decision(_ scan: LastScan, primary: PriceSource) -> String {
        let line: String
        switch HitFeel.of(scan, primary: primary) {
        case .queued: line = ScanLabels.string("scan_hint_queued")
        case .wishlist:
            line = (scan.asAdded?.isValuable(primary) == true)
                ? ScanLabels.string("scan_hint_wishlist_valuable", ScanLabels.revealThreshold(primary))
                : ScanLabels.string("scan_hint_wishlist")
        case .valuable: line = ScanLabels.string("scan_hint_valuable", ScanLabels.revealThreshold(primary))
        case .added: line = ScanLabels.string("scan_hint_added")
        }
        return "\(line) \(ScanLabels.cardTitle(scan.card))"
    }

    @MainActor
    static func post(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
