// SPDX-License-Identifier: GPL-3.0-or-later
public enum FrameSignal<Payload> {
    case empty
    case unreadable
    case identified(key: String, related: Set<String>, similarity: Float, unsure: ScanReviewReason?, payload: Payload)
}

extension FrameSignal: Equatable where Payload: Equatable {}
extension FrameSignal: Sendable where Payload: Sendable {}

public enum ScanEvent<Payload> {
    case add(Payload)
    case review(Payload, reason: ScanReviewReason)

    public var payload: Payload {
        switch self {
        case let .add(payload), let .review(payload, _): payload
        }
    }
}

extension ScanEvent: Equatable where Payload: Equatable {}
extension ScanEvent: Sendable where Payload: Sendable {}

public struct DeciderConfig: Sendable {
    public let confirmFrames: Int
    public let reviewAfterMs: Int64
    public let minReviewFrames: Int
    public let leaveMs: Int64
    public let sameCardCooldownMs: Int64
    public let switchFrames: Int

    public init(
        confirmFrames: Int = 2, reviewAfterMs: Int64 = 2000, minReviewFrames: Int = 3,
        leaveMs: Int64 = 800, sameCardCooldownMs: Int64 = 2500, switchFrames: Int = 3
    ) {
        self.confirmFrames = confirmFrames
        self.reviewAfterMs = reviewAfterMs
        self.minReviewFrames = minReviewFrames
        self.leaveMs = leaveMs
        self.sameCardCooldownMs = sameCardCooldownMs
        self.switchFrames = switchFrames
    }
}

/// Receives frames serially, with monotonic millisecond timestamps from the caller.
public final class LiveScanDecider<Payload> {
    private struct Observation {
        let similarity: Float
        let payload: Payload
        let unsure: ScanReviewReason?
    }

    private struct Votes {
        var count = 0
        var latestFrame = 0
        var best: Observation
        var latestReason: ScanReviewReason?
    }

    private final class Track {
        let startedAt: Int64
        var count = 0
        var lastKey: String?
        var agreeingFrames = 0
        var related: Set<String> = []
        var votes: [String: Votes] = [:]

        init(startedAt: Int64) { self.startedAt = startedAt }

        func record(key: String, related: Set<String>, observation: Observation) {
            count += 1
            agreeingFrames = key == lastKey ? agreeingFrames + 1 : 1
            lastKey = key
            self.related.formUnion(related)
            self.related.insert(key)

            var vote = votes[key] ?? Votes(best: observation)
            vote.count += 1
            vote.latestFrame = count
            if vote.best.similarity < observation.similarity { vote.best = observation }
            if let reason = observation.unsure { vote.latestReason = reason }
            votes[key] = vote
        }
    }

    private struct Handled {
        let key: String
        var related: Set<String>
        var lastSeenAt: Int64
        var inView: Bool
    }

    private let config: DeciderConfig
    private var track: Track?
    private var handled: Handled?
    private var lastPresentAt: Int64?
    private var switchKey: String?
    private var switchCount = 0

    public init(config: DeciderConfig = DeciderConfig()) { self.config = config }

    public func isHandled(key: String) -> Bool { handled?.inView == true && handled?.key == key }

    public func reset() {
        track = nil
        handled = nil
        resetSwitch()
    }

    public func forget(key: String) {
        if handled?.key == key { handled = nil }
    }

    public func onFrame(now: Int64, signal: FrameSignal<Payload>) -> ScanEvent<Payload>? {
        switch signal {
        case .empty:
            return onEmpty(now: now)
        case .unreadable:
            lastPresentAt = now
            return reviewIfOverdue(now: now)
        case let .identified(key, related, similarity, unsure, payload):
            lastPresentAt = now
            return onIdentified(now: now, key: key, related: related,
                                observation: Observation(similarity: similarity, payload: payload, unsure: unsure))
        }
    }

    private func onEmpty(now: Int64) -> ScanEvent<Payload>? {
        if let lastPresentAt, now - lastPresentAt < config.leaveMs { return reviewIfOverdue(now: now) }
        handled?.inView = false
        resetSwitch()
        guard let current = track else { return nil }
        track = nil
        return current.count >= config.minReviewFrames ? commitReview(current, now: now, inView: false) : nil
    }

    private func onIdentified(
        now: Int64, key: String, related: Set<String>, observation: Observation
    ) -> ScanEvent<Payload>? {
        if let last = handled {
            if key == last.key || last.related.contains(key) {
                if last.inView || now - last.lastSeenAt < config.sameCardCooldownMs {
                    if key != last.key && observation.unsure == nil {
                        recordSwitch(key)
                    } else if key != switchKey {
                        resetSwitch()
                    }
                    if key != switchKey || switchCount < config.switchFrames {
                        handled?.inView = true
                        handled?.lastSeenAt = now
                        return nil
                    }
                    handled?.related.remove(key)
                    handled?.inView = false
                }
            } else if last.inView {
                recordSwitch(key)
                if switchCount < config.switchFrames { return nil }
                handled?.inView = false
            }
        }
        resetSwitch()

        let current = track ?? Track(startedAt: now)
        track = current
        current.record(key: key, related: related, observation: observation)
        if observation.unsure == nil && current.agreeingFrames >= config.confirmFrames {
            track = nil
            handled = Handled(key: key, related: current.related, lastSeenAt: now, inView: true)
            return .add(observation.payload)
        }
        return reviewIfOverdue(now: now)
    }

    private func reviewIfOverdue(now: Int64) -> ScanEvent<Payload>? {
        guard let current = track, now - current.startedAt >= config.reviewAfterMs,
              current.count >= config.minReviewFrames else { return nil }
        track = nil
        return commitReview(current, now: now, inView: true)
    }

    private func commitReview(_ track: Track, now: Int64, inView: Bool) -> ScanEvent<Payload>? {
        guard let (key, vote) = track.votes.max(by: {
            ($0.value.count, $0.value.latestFrame) < ($1.value.count, $1.value.latestFrame)
        }) else { return nil }
        handled = Handled(key: key, related: track.related, lastSeenAt: now, inView: inView)
        return .review(vote.best.payload, reason: vote.best.unsure ?? vote.latestReason ?? .similarCards)
    }

    private func recordSwitch(_ key: String) {
        switchCount = key == switchKey ? switchCount + 1 : 1
        switchKey = key
    }

    private func resetSwitch() {
        switchKey = nil
        switchCount = 0
    }
}
