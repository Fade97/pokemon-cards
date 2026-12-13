// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

// Port of `data/scan/FirstGoal.kt`, kept with the Scan feature that shows it. The session receipt
// (`data/scan/SessionReceipt.kt`) is `Platform/Repositories/SessionReceipt.swift`.

/// The first-run goal (#174): "Scan your first 10 cards, then see what they're worth". An empty app explains less than
/// it motivates; a small, reachable number gives the first session a point, and its end shows the reward.
///
/// The goal counts every copy in the collection (quantity included), not only this session's, so a first session cut
/// short continues where it stopped. Someone who already owns `target` cards when the Scan screen opens never sees it.
enum FirstGoal {
    static let target = 10

    enum State: Equatable, Sendable {
        /// `cards` of `target` so far.
        case progress(cards: Int)
        /// Reached on this screen: what the collection is worth now, in the user's main market.
        case reached(value: CollectionValue)
    }

    /// What the Scan screen shows, given the collection's size when the screen opened (`cardsAtStart`) and now
    /// (`cardsNow`); nil when the goal was already behind the user. Once reached it stays reached for the screen, even
    /// if Undo takes a card back, so the reward doesn't flicker away.
    static func state(cardsAtStart: Int, cardsNow: Int, reachedHere: Bool, value: CollectionValue) -> State? {
        if cardsAtStart >= target { return nil }
        if reachedHere || cardsNow >= target { return .reached(value: value) }
        return .progress(cards: cardsNow)
    }
}
