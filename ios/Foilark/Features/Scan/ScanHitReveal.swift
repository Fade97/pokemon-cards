// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

// Port of `ui/scan/HitReveal.kt`. The threshold rule itself is FoilarkCore's `HitReveal` (#168): a valuable scan gets a
// brief light halo around the card in the frame, its own haptic and its own hint line. Nothing of it waits on anything:
// the camera keeps deciding the next card, and the next decision simply replaces the reveal. With animations off the
// halo is left out; the haptic and the text stay.

extension LastScan.Added {
    /// Whether this hit is valuable for a user whose main market is `primary`: its own price there, in that market's own
    /// currency, at or above €20 / $20. Never the other market's price.
    func isValuable(_ primary: PriceSource) -> Bool {
        HitReveal.isValuable(marketQuote(primary), primary: primary)
    }
}

/// How a decision feels in the hand; each one has its own haptic, so the hand can tell them apart without looking.
enum HitFeel: Equatable, Sendable {
    /// Added; the plain confirm.
    case added
    /// Saved for review: a lighter tick (#161).
    case queued
    /// A wanted card found (#162); it keeps its own haptic even when it is valuable too.
    case wishlist
    /// A valuable hit (#168): two quick pulses.
    case valuable

    static func of(_ scan: LastScan, primary: PriceSource) -> HitFeel {
        switch scan {
        case .queued: .queued
        case let .added(added) where added.wishlistFound: .wishlist
        case let .added(added) where added.isValuable(primary): .valuable
        case .added: .added
        }
    }

    /// The haptic between two states of the tray, or nil for none. A new decision always gets its feel. A card nobody
    /// owned before is priced only after it was added; if that price makes it valuable while it is still the hit on
    /// screen (`hitOnScreen`), it gets the valuable haptic then, once. Undo, a changed finish and coming back to the
    /// screen don't buzz.
    static func between(_ before: ScanTray, _ after: ScanTray, primary: PriceSource, hitOnScreen: Bool) -> HitFeel? {
        if after.decisions > before.decisions { return after.latest.map { of($0, primary: primary) } }
        guard let was = before.latest?.asAdded, let now = after.latest?.asAdded else { return nil }
        let priceArrived = was.copyId == now.copyId && was.prices.isEmpty && !now.prices.isEmpty
        return priceArrived && hitOnScreen && of(.added(now), primary: primary) == .valuable ? .valuable : nil
    }

    /// Whether the frame shows the valuable halo: the camera still means this `hit` (it says "added") and the hit is
    /// valuable. `reducedMotion` leaves it out, since the halo is the one moving part of the reveal.
    static func showsValueHalo(_ hit: LastScan.Added?, hint: ScanHint, primary: PriceSource, reducedMotion: Bool) -> Bool {
        guard !reducedMotion, let hit, hint == .done else { return false }
        return hit.isValuable(primary)
    }
}

/// Timing of the reveal, as on Android.
enum ScanRevealTiming {
    /// The halo: in, a short hold, out, about 1.2 s.
    static let haloIn: Duration = .milliseconds(150)
    static let haloHold: Duration = .milliseconds(450)
    static let haloOut: Duration = .milliseconds(600)
    /// The halo at its brightest: clearly there on a dark table, still calm on a bright one.
    static let haloAlpha = 0.55
}
